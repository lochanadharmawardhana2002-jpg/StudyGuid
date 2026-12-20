import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

import '../data/local_file_store.dart';
import '../data/study_repository.dart';

typedef BackupProgressCallback = void Function(double progress, String message);

class CloudBackupInfo {
  const CloudBackupInfo({required this.id, required this.createdAt});

  final String id;
  final DateTime createdAt;
}

class CloudBackupService {
  CloudBackupService({
    FirebaseFirestore? firestore,
    FirebaseStorage? storage,
    LocalFileStore fileStore = const LocalFileStore(),
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _storageOverride = storage,
       _fileStore = fileStore;

  static const maxAttachmentMiB = 20;
  static const _attachmentBudget = maxAttachmentMiB * 1024 * 1024;
  static const _maxFirestoreDocumentBytes = 950 * 1024;
  final FirebaseFirestore _firestore;
  final FirebaseStorage? _storageOverride;
  FirebaseStorage get _storage => _storageOverride ?? FirebaseStorage.instance;
  final LocalFileStore _fileStore;

  Future<DateTime?> getLastBackupAt(String uid) async {
    final user = await _firestore.collection('users').doc(uid).get();
    final value = user.data()?['lastBackupAt'];
    if (value is Timestamp) return value.toDate();
    return null;
  }

  Future<List<CloudBackupInfo>> listBackups(String uid) async {
    final result = await _firestore
        .collection('users')
        .doc(uid)
        .collection('backups')
        .orderBy('createdAt', descending: true)
        .get();
    return result.docs
        .where((document) => document.data()['status'] == 'complete')
        .map((document) {
          final createdAt = document.data()['createdAt'];
          if (createdAt is! Timestamp) {
            throw FormatException(
              'Backup ${document.id} has no valid creation timestamp.',
            );
          }
          return CloudBackupInfo(
            id: document.id,
            createdAt: createdAt.toDate(),
          );
        })
        .toList();
  }

  Future<DateTime> createBackup({
    required String uid,
    required Map<String, List<Map<String, dynamic>>> snapshot,
    required BackupProgressCallback onProgress,
  }) async {
    final now = DateTime.now().toUtc();
    final backup = _firestore
        .collection('users')
        .doc(uid)
        .collection('backups')
        .doc();
    final records = _copySnapshot(snapshot);
    final media = _collectMedia(records);
    var remaining = _attachmentBudget;
    for (final item in media) {
      final file = File(item.localPath);
      if (!await file.exists()) {
        throw FileSystemException(
          'A local attachment is missing; the backup was not completed.',
          item.localPath,
        );
      }
      item.sizeBytes = await file.length();
      remaining -= item.sizeBytes;
      if (remaining < 0) {
        throw StateError(
          'Attachments exceed $maxAttachmentMiB MiB in total. '
          'No backup was uploaded. Your files are still on this device.',
        );
      }
    }
    // Reuse the record chunk format so the entire backup uses Firestore.
    for (final item in media) {
      onProgress(0, 'Preparing ${item.fileName}…');
      final bytes = await File(item.localPath).readAsBytes();
      if (bytes.length != item.sizeBytes) {
        throw StateError(
          'A file changed while preparing the backup. Try again.',
        );
      }
      item.destination['cloudFile'] = {
        'dataBase64': base64Encode(bytes),
        'fileName': item.fileName,
        'sizeBytes': item.sizeBytes,
      };
      if (item.kind == 'materials') {
        item.destination['filePath'] = '';
      } else {
        item.destination['localPath'] = '';
      }
    }
    final documents = _buildBackupDocuments(records);
    final recordCount = records.values.fold<int>(
      0,
      (recordTotal, items) => recordTotal + items.length,
    );
    final totalSteps = documents.length + 2;
    var completedSteps = 0;
    void report(String message) {
      onProgress(completedSteps / totalSteps, message);
    }

    await backup.set({
      'createdAt': Timestamp.fromDate(now),
      'status': 'uploading',
      'recordCount': recordCount,
      'mediaCount': media.length,
      'documentCount': documents.length,
    });
    completedSteps++;

    try {
      for (final document in documents) {
        await backup
            .collection(document.collection)
            .doc(document.id)
            .set(document.data);
        completedSteps++;
        report('Saving backup data…');
      }

      final completedAt = DateTime.now().toUtc();
      final completionBatch = _firestore.batch()
        ..update(backup, {
          'status': 'complete',
          'completedAt': Timestamp.fromDate(completedAt),
        })
        ..set(_firestore.collection('users').doc(uid), {
          'lastBackupAt': Timestamp.fromDate(completedAt),
        }, SetOptions(merge: true));
      await completionBatch.commit();
      completedSteps++;
      onProgress(1, 'Backup complete.');
      return completedAt;
    } catch (error, stackTrace) {
      try {
        await backup.update({'status': 'failed'});
      } catch (statusError, statusStackTrace) {
        debugPrint(
          'Could not mark backup ${backup.id} as failed: $statusError\n'
          '$statusStackTrace',
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<Map<String, List<Map<String, dynamic>>>> restoreBackup({
    required String uid,
    required String backupId,
    required BackupProgressCallback onProgress,
  }) async {
    final backup = _firestore
        .collection('users')
        .doc(uid)
        .collection('backups')
        .doc(backupId);
    const server = GetOptions(source: Source.server);
    final metadata = await backup.get(server);
    if (!metadata.exists || metadata.data()?['status'] != 'complete') {
      throw StateError('This cloud backup is missing or incomplete.');
    }

    final result = await backup.collection('records').get(server);
    final chunks = await backup.collection('chunks').get(server);
    final manifest = metadata.data()!;
    if (manifest['recordCount'] != result.docs.length ||
        manifest['documentCount'] != result.docs.length + chunks.docs.length) {
      throw const FormatException('Incomplete backup. Local data was kept.');
    }
    final chunksByRecordKey =
        <String, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
    for (final chunk in chunks.docs) {
      final key = chunk.data()['recordKey'];
      if (key is! String) {
        throw FormatException('Backup chunk ${chunk.id} has no record key.');
      }
      chunksByRecordKey.putIfAbsent(key, () => []).add(chunk);
    }
    final snapshot = <String, List<Map<String, dynamic>>>{
      for (final kind in StudyRepository.kinds) kind: <Map<String, dynamic>>[],
    };
    for (final document in result.docs) {
      final value = document.data();
      final kind = value['kind'];
      if (kind is! String || !snapshot.containsKey(kind)) {
        throw FormatException('Backup record ${document.id} is invalid.');
      }
      Map<String, dynamic> record;
      if (value['chunked'] == true) {
        final key = value['recordKey'];
        final count = value['chunkCount'];
        if (key is! String ||
            key != document.id ||
            count is! int ||
            count < 1) {
          throw FormatException('Backup record ${document.id} is invalid.');
        }
        final parts = chunksByRecordKey.remove(key) ?? [];
        parts.sort(
          (a, b) =>
              (a.data()['index'] as int).compareTo(b.data()['index'] as int),
        );
        if (parts.length != count) {
          throw FormatException('Backup record ${document.id} is incomplete.');
        }
        final payload = StringBuffer();
        for (final (index, part) in parts.indexed) {
          final value = part.data()['payload'];
          if (value is! String || part.data()['index'] != index) {
            throw FormatException('Backup chunk ${part.id} is invalid.');
          }
          payload.write(value);
        }
        final decoded = jsonDecode(payload.toString());
        if (decoded is! Map) {
          throw FormatException('Backup record ${document.id} is invalid.');
        }
        record = Map<String, dynamic>.from(decoded);
      } else {
        final data = value['data'];
        if (data is! Map) {
          throw FormatException('Backup record ${document.id} is invalid.');
        }
        record = Map<String, dynamic>.from(data);
      }
      if (record['id']?.toString() != value['recordId']?.toString()) {
        throw FormatException(
          'Backup record ${document.id} has a mismatched ID.',
        );
      }
      snapshot[kind]!.add(record);
    }
    if (chunksByRecordKey.isNotEmpty) {
      throw const FormatException(
        'The backup contains unreferenced data chunks.',
      );
    }

    final media = _collectRestoreMedia(snapshot);
    if (manifest['mediaCount'] != media.length) {
      throw const FormatException(
        'Missing attachment metadata. Local data was kept.',
      );
    }
    final totalSteps = media.length + result.docs.length + chunks.docs.length;
    var completedSteps = 0;
    for (final item in media) {
      final encoded = item.metadata['dataBase64'];
      final storagePath = item.metadata['storagePath'];
      if (encoded is! String &&
          (storagePath is! String ||
              !storagePath.startsWith('users/$uid/files/$backupId/'))) {
        throw FormatException(
          'Backup media for ${item.fileName} has an invalid storage path.',
        );
      }
      final destination = item.kind == 'materials'
          ? await _fileStore.createMaterialDestination(item.fileName)
          : await _fileStore.createImageDestination(item.fileName);
      if (encoded is String) {
        final bytes = base64Decode(encoded);
        if (bytes.length != item.metadata['sizeBytes']) {
          throw const FormatException('Incomplete file in Firestore backup.');
        }
        await destination.writeAsBytes(bytes, flush: true);
      } else {
        // Only legacy backups with a bucket reference need Cloud Storage.
        await _storage.ref(storagePath as String).writeToFile(destination);
      }
      onProgress(
        (completedSteps + 1) / totalSteps,
        'Restoring ${item.fileName}…',
      );
      if (await destination.length() != item.metadata['sizeBytes']) {
        throw const FormatException('An attachment download is incomplete.');
      }
      if (item.kind == 'materials') {
        item.record['filePath'] = destination.path;
        item.record.remove('cloudFile');
      } else {
        item.record['localPath'] = destination.path;
        item.record.remove('cloudFile');
      }
      completedSteps++;
    }

    for (final kind in StudyRepository.kinds) {
      for (var index = 0; index < snapshot[kind]!.length; index++) {
        completedSteps++;
        onProgress(
          totalSteps == 0 ? 1 : completedSteps / totalSteps,
          'Preparing $kind…',
        );
      }
    }
    for (var index = 0; index < chunks.docs.length; index++) {
      completedSteps++;
      onProgress(
        totalSteps == 0 ? 1 : completedSteps / totalSteps,
        'Preparing backup data…',
      );
    }
    return snapshot;
  }

  Map<String, List<Map<String, dynamic>>> _copySnapshot(
    Map<String, List<Map<String, dynamic>>> source,
  ) {
    final copied = <String, List<Map<String, dynamic>>>{};
    for (final kind in StudyRepository.kinds) {
      final records = source[kind];
      if (records == null) {
        throw FormatException('Cannot back up without "$kind" records.');
      }
      copied[kind] = records
          .map((record) => Map<String, dynamic>.from(record))
          .toList();
    }
    return copied;
  }

  List<_BackupDocument> _buildBackupDocuments(
    Map<String, List<Map<String, dynamic>>> records,
  ) {
    final documents = <_BackupDocument>[];
    for (final entry in records.entries) {
      for (final record in entry.value) {
        final recordId = record['id']?.toString() ?? '';
        if (recordId.isEmpty) {
          throw FormatException('A "${entry.key}" record has no ID.');
        }
        final recordKey = '${entry.key}_${Uri.encodeComponent(recordId)}';
        final data = {'kind': entry.key, 'recordId': recordId, 'data': record};
        if (utf8.encode(jsonEncode(data)).length <=
            _maxFirestoreDocumentBytes) {
          documents.add(
            _BackupDocument(collection: 'records', id: recordKey, data: data),
          );
          continue;
        }

        final parts = _splitPayload(jsonEncode(record));
        documents.add(
          _BackupDocument(
            collection: 'records',
            id: recordKey,
            data: {
              'kind': entry.key,
              'recordId': recordId,
              'recordKey': recordKey,
              'chunked': true,
              'chunkCount': parts.length,
            },
          ),
        );
        for (var index = 0; index < parts.length; index++) {
          documents.add(
            _BackupDocument(
              collection: 'chunks',
              id: '${recordKey}__${index.toString().padLeft(6, '0')}',
              data: {
                'recordKey': recordKey,
                'index': index,
                'payload': parts[index],
              },
            ),
          );
        }
      }
    }
    return documents;
  }

  List<String> _splitPayload(String payload) {
    const maxChunkBytes = 400 * 1024;
    final chunks = <String>[];
    // Slice UTF-8 at code point boundaries without allocating per character.
    final bytes = utf8.encode(payload);
    var start = 0;
    while (start < bytes.length) {
      var end = (start + maxChunkBytes).clamp(0, bytes.length);
      while (end < bytes.length && (bytes[end] & 0xc0) == 0x80) {
        end--;
      }
      // The decoder strips a leading BOM, even when it is part of note text.
      final leadingBom =
          end - start >= 3 &&
          bytes[start] == 0xef &&
          bytes[start + 1] == 0xbb &&
          bytes[start + 2] == 0xbf;
      final text = utf8.decode(bytes.sublist(start, end));
      chunks.add(leadingBom ? '\uFEFF$text' : text);
      start = end;
    }
    return chunks;
  }

  List<_MediaUpload> _collectMedia(
    Map<String, List<Map<String, dynamic>>> records,
  ) {
    final items = <_MediaUpload>[];
    for (final record in records['materials']!) {
      final localPath = record['filePath']?.toString() ?? '';
      if (localPath.isEmpty) continue;
      final fileName = record['fileName']?.toString().trim().isNotEmpty == true
          ? record['fileName'].toString()
          : path.basename(localPath);
      items.add(
        _MediaUpload(
          kind: 'materials',
          destination: record,
          localPath: localPath,
          fileName: fileName,
        ),
      );
    }

    for (final note in records['notes']!) {
      final images = note['images'];
      if (images is! List) continue;
      final normalizedImages = <Map<String, dynamic>>[];
      for (var index = 0; index < images.length; index++) {
        final rawImage = images[index];
        if (rawImage is! Map) {
          throw const FormatException('A note image entry is invalid.');
        }
        final image = Map<String, dynamic>.from(rawImage);
        normalizedImages.add(image);
        final localPath = image['localPath']?.toString() ?? '';
        if (localPath.isEmpty) continue;
        final fileName = image['fileName']?.toString().trim().isNotEmpty == true
            ? image['fileName'].toString()
            : path.basename(localPath);
        items.add(
          _MediaUpload(
            kind: 'notes',
            destination: image,
            localPath: localPath,
            fileName: fileName,
          ),
        );
      }
      note['images'] = normalizedImages;
    }
    return items;
  }

  List<_MediaRestore> _collectRestoreMedia(
    Map<String, List<Map<String, dynamic>>> snapshot,
  ) {
    final items = <_MediaRestore>[];
    for (final record in snapshot['materials']!) {
      final metadata = record['cloudFile'];
      if (metadata is Map) {
        items.add(
          _MediaRestore(
            kind: 'materials',
            record: record,
            metadata: Map<String, dynamic>.from(metadata),
            fileName: metadata['fileName']?.toString() ?? 'attachment',
          ),
        );
      }
    }
    for (final note in snapshot['notes']!) {
      final images = note['images'];
      if (images is! List) continue;
      final normalizedImages = <Map<String, dynamic>>[];
      for (final rawImage in images) {
        if (rawImage is! Map) {
          throw const FormatException('A note image entry is invalid.');
        }
        final image = Map<String, dynamic>.from(rawImage);
        normalizedImages.add(image);
        final metadata = image['cloudFile'];
        if (metadata is Map) {
          items.add(
            _MediaRestore(
              kind: 'notes',
              record: image,
              metadata: Map<String, dynamic>.from(metadata),
              fileName: metadata['fileName']?.toString() ?? 'study_image.png',
            ),
          );
        }
      }
      note['images'] = normalizedImages;
    }
    return items;
  }
}

class _MediaUpload {
  _MediaUpload({
    required this.kind,
    required this.destination,
    required this.localPath,
    required this.fileName,
  });

  final String kind;
  final Map<String, dynamic> destination;
  final String localPath;
  final String fileName;
  int sizeBytes = 0;
}

class _BackupDocument {
  const _BackupDocument({
    required this.collection,
    required this.id,
    required this.data,
  });

  final String collection;
  final String id;
  final Map<String, dynamic> data;
}

class _MediaRestore {
  const _MediaRestore({
    required this.kind,
    required this.record,
    required this.metadata,
    required this.fileName,
  });

  final String kind;
  final Map<String, dynamic> record;
  final Map<String, dynamic> metadata;
  final String fileName;
}
