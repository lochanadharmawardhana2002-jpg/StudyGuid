import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'local_file_store.dart';
import '../domain/study_models.dart';

class StudyRepository {
  static const kinds = ['courses', 'subjects', 'notes', 'materials', 'events'];
  late Database _database;

  Future<void> initialize({Directory? directory}) async {
    directory ??= await getApplicationDocumentsDirectory();
    _database = await openDatabase(
      path.join(directory.path, 'studygrid.db'),
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE records (
            kind TEXT NOT NULL,
            id TEXT NOT NULL,
            payload TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (kind, id)
          )
        ''');
        await db.execute('''
          CREATE TABLE outbox (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            method TEXT NOT NULL,
            kind TEXT NOT NULL,
            record_id TEXT NOT NULL,
            payload TEXT
          )
        ''');
      },
    );
  }

  Future<void> close() => _database.close();

  Future<List<Map<String, dynamic>>> readAll(String kind) async {
    final rows = await _database.query(
      'records',
      where: 'kind = ? AND deleted = 0',
      whereArgs: [kind],
      orderBy: 'updated_at DESC',
    );
    return rows.map((row) {
      final json = Map<String, dynamic>.from(
        jsonDecode(row['payload']! as String) as Map,
      );
      return StudyEntity.fromJson(kind, json).toJson();
    }).toList();
  }

  Future<Map<String, List<Map<String, dynamic>>>> exportSnapshot() async {
    final snapshot = <String, List<Map<String, dynamic>>>{};
    for (final kind in kinds) {
      snapshot[kind] = await readAll(kind);
    }
    return snapshot;
  }

  Future<void> replaceWithSnapshot(
    Map<String, List<Map<String, dynamic>>> snapshot,
  ) async {
    for (final kind in kinds) {
      final records = snapshot[kind];
      if (records == null) {
        throw FormatException('The backup is missing the "$kind" records.');
      }
      for (final record in records) {
        StudyEntity.fromJson(kind, record);
      }
    }

    await _database.transaction((txn) async {
      await txn.delete('records');
      await txn.delete('outbox');
      for (final kind in kinds) {
        for (final record in snapshot[kind]!) {
          final normalized = StudyEntity.fromJson(kind, record).toJson();
          final id = normalized['id']?.toString() ?? '';
          if (id.isEmpty) {
            throw FormatException('A "$kind" backup record has no ID.');
          }
          await txn.insert('records', {
            'kind': kind,
            'id': id,
            'payload': jsonEncode(normalized),
            'updated_at': normalized['updatedAt']?.toString() ?? '',
            'deleted': 0,
          });
        }
      }
    });
  }

  Future<Map<String, dynamic>> save(
    String kind,
    Map<String, dynamic> values, {
    required bool isNew,
  }) async {
    final id =
        values['id']?.toString() ??
        DateTime.now().microsecondsSinceEpoch.toString();
    final data = StudyEntity.fromJson(kind, {
      ...values,
      'id': id,
      'updatedAt': DateTime.now().toIso8601String(),
    }).toJson();
    final payload = jsonEncode(data);
    await _database.transaction((txn) async {
      await txn.insert('records', {
        'kind': kind,
        'id': id,
        'payload': payload,
        'updated_at': data['updatedAt'],
        'deleted': 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('outbox', {
        'method': isNew ? 'POST' : 'PUT',
        'kind': kind,
        'record_id': id,
        'payload': payload,
      });
    });
    return data;
  }

  Future<void> delete(String kind, String id) async {
    await _database.transaction((txn) async {
      await txn.update(
        'records',
        {'deleted': 1, 'updated_at': DateTime.now().toIso8601String()},
        where: 'kind = ? AND id = ?',
        whereArgs: [kind, id],
      );
      await txn.insert('outbox', {
        'method': 'DELETE',
        'kind': kind,
        'record_id': id,
      });
    });
  }

  Future<int> pendingChanges() async {
    final result = await _database.rawQuery(
      'SELECT COUNT(*) AS count FROM outbox',
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  static Uri syncEndpoint(String baseUrl, String kind, [String? id]) {
    final base = Uri.tryParse(baseUrl.trim());
    if (base == null ||
        base.host.isEmpty ||
        (base.scheme != 'http' && base.scheme != 'https')) {
      throw const FormatException('Enter a valid http:// or https:// API URL.');
    }
    final segments = base.pathSegments.toList();
    while (segments.isNotEmpty && segments.last.isEmpty) {
      segments.removeLast();
    }
    if (id == '.' || id == '..' || id == '') {
      throw const FormatException('Invalid record ID.');
    }
    return base.replace(pathSegments: [...segments, kind, if (id != null) id]);
  }

  Future<void> synchronize(String baseUrl) async {
    final changes = await _database.query('outbox', orderBy: 'id ASC');
    for (final change in changes) {
      final kind = change['kind']! as String;
      final id = change['record_id']! as String;
      final method = change['method']! as String;
      final uri = syncEndpoint(baseUrl, kind, method == 'POST' ? null : id);
      final headers = {'Content-Type': 'application/json'};
      final body = await _prepareSyncPayload(
        kind,
        change['payload'] as String?,
      );
      final response = switch (method) {
        'POST' =>
          await http
              .post(uri, headers: headers, body: body)
              .timeout(const Duration(seconds: 20)),
        'PUT' =>
          await http
              .put(uri, headers: headers, body: body)
              .timeout(const Duration(seconds: 20)),
        'DELETE' =>
          await http
              .delete(uri, headers: headers)
              .timeout(const Duration(seconds: 20)),
        _ => throw StateError('Unsupported queued method: $method'),
      };
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw http.ClientException(
          '$method $uri failed (${response.statusCode}): ${response.body}',
          uri,
        );
      }
      await _database.delete(
        'outbox',
        where: 'id = ?',
        whereArgs: [change['id']],
      );
    }

    for (final kind in kinds) {
      final uri = syncEndpoint(baseUrl, kind);
      final response = await http.get(uri).timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw http.ClientException(
          'GET $uri failed (${response.statusCode}): ${response.body}',
          uri,
        );
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! List) {
        throw FormatException('GET $uri must return a JSON array.');
      }
      await _database.transaction((txn) async {
        for (final item in decoded) {
          if (item is! Map) {
            throw FormatException('GET $uri returned a non-object record.');
          }
          var data = Map<String, dynamic>.from(item);
          final id = data['id']?.toString();
          if (id == null || id.isEmpty) continue;
          final existing = await txn.query(
            'records',
            columns: ['id', 'payload', 'updated_at', 'deleted'],
            where: 'kind = ? AND id = ?',
            whereArgs: [kind, id],
          );
          if (existing.isEmpty) {
            if (kind == 'notes') {
              data = await _materializeSyncedNoteImages(data);
            }
            final updatedAt =
                data['updatedAt']?.toString() ??
                DateTime.now().toIso8601String();
            data['updatedAt'] = updatedAt;
            await txn.insert('records', {
              'kind': kind,
              'id': id,
              'payload': jsonEncode(data),
              'updated_at': updatedAt,
              'deleted': 0,
            });
          } else {
            final pending = await txn.query(
              'outbox',
              columns: ['id'],
              where: 'kind = ? AND record_id = ?',
              whereArgs: [kind, id],
              limit: 1,
            );
            final remoteTime = DateTime.tryParse(
              data['updatedAt']?.toString() ?? '',
            );
            final localTime = DateTime.tryParse(
              existing.first['updated_at'] as String,
            );
            if (existing.first['deleted'] == 0 &&
                pending.isEmpty &&
                remoteTime != null &&
                (localTime == null || remoteTime.isAfter(localTime))) {
              if (kind == 'notes') {
                data = await _materializeSyncedNoteImages(data);
              }
              await txn.update(
                'records',
                {
                  'payload': jsonEncode(data),
                  'updated_at': remoteTime.toIso8601String(),
                  'deleted': 0,
                },
                where: 'kind = ? AND id = ?',
                whereArgs: [kind, id],
              );
            }
          }
        }
      });
    }
  }

  Future<String?> _prepareSyncPayload(String kind, String? payload) async {
    if (kind != 'notes' || payload == null) return payload;
    final note = Map<String, dynamic>.from(jsonDecode(payload) as Map);
    final images = note['images'];
    if (images is List) {
      for (var index = 0; index < images.length; index++) {
        final item = images[index];
        if (item is! Map) {
          throw const FormatException('Note image entries must be objects.');
        }
        final image = Map<String, dynamic>.from(item);
        final localPath = image['localPath']?.toString();
        if (localPath == null || localPath.isEmpty) {
          throw const FormatException('A note image has no local file path.');
        }
        final file = File(localPath);
        if (!await file.exists()) {
          throw FileSystemException('A note image file is missing.', localPath);
        }
        if (await file.length() > LocalFileStore.maxImageBytes) {
          throw const FormatException(
            'Note image exceeds the 20 MB sync limit.',
          );
        }
        image['dataBase64'] = base64Encode(await file.readAsBytes());
        image.remove('localPath');
        images[index] = image;
      }
    }
    return jsonEncode(note);
  }

  Future<Map<String, dynamic>> _materializeSyncedNoteImages(
    Map<String, dynamic> note,
  ) async {
    final images = note['images'];
    if (images is! List) return note;
    final materialized = <Map<String, dynamic>>[];
    const fileStore = LocalFileStore();
    for (final item in images) {
      if (item is! Map) {
        throw const FormatException(
          'Synced note image entries must be objects.',
        );
      }
      final image = Map<String, dynamic>.from(item);
      final encoded = image.remove('dataBase64');
      if (encoded is String && encoded.isNotEmpty) {
        if (encoded.length >
            ((LocalFileStore.maxImageBytes + 2) ~/ 3) * 4 + 4) {
          throw const FormatException(
            'Synced note image exceeds the 20 MB limit.',
          );
        }
        final file = await fileStore.saveSyncedImage(
          base64Decode(encoded),
          image['fileName']?.toString() ?? 'study_image.png',
        );
        image['localPath'] = file.path;
      } else {
        final localPath = image['localPath']?.toString();
        if (localPath == null || !await File(localPath).exists()) {
          throw const FormatException(
            'The server must return note image data to restore it offline.',
          );
        }
      }
      materialized.add(image);
    }
    note['images'] = materialized;
    return note;
  }
}
