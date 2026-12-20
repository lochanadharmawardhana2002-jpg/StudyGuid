import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studygrid/data/study_repository.dart';
import 'package:studygrid/services/auth_service.dart';
import 'package:studygrid/services/cloud_backup_service.dart';
import 'sync_smoke.dart';

final _results = ValueNotifier<List<String>>([]);

void record(String text) {
  debugPrint('StudyGridSmoke $text');
  _results.value = [..._results.value, text];
}

// Android emulator entry point. Uses only a named demo project and synthetic data.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        appBar: AppBar(title: const Text('StudyGrid  /  Test runner')),
        body: ValueListenableBuilder<List<String>>(
          valueListenable: _results,
          builder: (context, lines, _) => ListView(
            padding: const EdgeInsets.all(18),
            children: [
              const Text('ANDROID   •   ISOLATED TEST DATA'),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(line, style: const TextStyle(fontSize: 15)),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  try {
    final oldBase = Uri.parse('https://example.com/api');
    final oldPath = oldBase
        .resolve('${oldBase.path.endsWith('/') ? '' : '/'}courses')
        .path;
    record('Previous URL expression   $oldPath');
    record(
      'Current URL   ${StudyRepository.syncEndpoint(oldBase.toString(), "courses").path}',
    );
    for (final line in await checkOfflineSync()) {
      record(line);
    }
    await smoke().timeout(const Duration(seconds: 90));
    record('PASS');
  } catch (error, trace) {
    debugPrint('StudyGridSmoke FAIL $error $trace');
  }
}

Future<void> smoke() async {
  final app = await Firebase.initializeApp(
    name: 'localTest',
    options: const FirebaseOptions(
      apiKey: 'demo-key',
      appId: '1:1234567890:android:1234567890',
      messagingSenderId: '1234567890',
      projectId: 'demo-studygrid',
    ),
  );
  final auth = FirebaseAuth.instanceFor(app: app);
  final db = FirebaseFirestore.instanceFor(app: app);
  await auth.useAuthEmulator('10.0.2.2', 19099);
  db.useFirestoreEmulator('10.0.2.2', 18080);
  final account = AuthService(firebaseAuth: auth);
  final service = CloudBackupService(firestore: db);
  final email = 'test${DateTime.now().microsecondsSinceEpoch}@example.test';
  const password = 'emulator-test-only';
  await account.signUp(email, password);
  final uid = account.currentUser!.uid;
  await account.signOut();
  await account.signIn(email, password);
  if (account.currentUser?.uid != uid) throw StateError('Sign in failed');
  record('Firebase emulator   •   signed in again');
  final dir = await Directory.systemTemp.createTemp('sg-test');
  final sample = 'sample' * 140000;
  final file = await File('${dir.path}/example.txt').writeAsString(sample);
  const png =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=';
  final image = await File(
    '${dir.path}/test.png',
  ).writeAsBytes(base64Decode(png));
  final snapshot = {
    for (final kind in StudyRepository.kinds) kind: <Map<String, dynamic>>[],
  };
  snapshot['courses']!.add({'id': '1', 'title': 'Biology'});
  final content = 'study📖' * 125000;
  snapshot['notes']!.add({
    'id': '2',
    'content': content,
    'images': [
      {'id': '4', 'localPath': image.path, 'fileName': 'test.png'},
    ],
  });
  snapshot['materials']!.add({
    'id': '3',
    'filePath': file.path,
    'fileName': 'example.txt',
  });
  Future<void>? interruption;
  Future<void> interrupt() async {
    await db.disableNetwork();
    try {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      final pending = await db
          .collection('users')
          .doc(uid)
          .collection('backups')
          .get(const GetOptions(source: Source.cache));
      if (pending.docs.single.data()['status'] != 'uploading') {
        throw StateError('Backup was not pending during network loss');
      }
      record('Network paused   •   upload incomplete');
    } finally {
      await db.enableNetwork();
    }
  }

  void progress(double value, String message) {
    if (message.startsWith('Saving backup data')) {
      interruption ??= interrupt();
    }
    debugPrint('StudyGridSmoke $message');
  }

  final oversized = File('${dir.path}/oversized.bin');
  final handle = await oversized.open(mode: FileMode.write);
  await handle.truncate(CloudBackupService.maxAttachmentMiB * 1024 * 1024);
  await handle.close();
  snapshot['materials']!.add({'id': '5', 'filePath': oversized.path});
  try {
    await service.createBackup(
      uid: uid,
      snapshot: snapshot,
      onProgress: progress,
    );
    throw StateError('Oversized backup was accepted');
  } on StateError catch (error) {
    if (!error.message.contains('Attachments exceed')) rethrow;
  }
  snapshot['materials']!.removeLast();
  await oversized.delete();
  record('Attachment limit   •   oversized set rejected');
  await service.createBackup(
    uid: uid,
    snapshot: snapshot,
    onProgress: progress,
  );
  if (interruption == null) throw StateError('No interruption exercised');
  await interruption;
  final backups = await service.listBackups(uid);
  if (backups.length != 1) throw StateError('Expected one completed backup');
  record('Reconnected   •   1 completed snapshot');
  if (await service.getLastBackupAt(uid) == null) {
    throw StateError('Missing timestamp');
  }
  final restored = await service.restoreBackup(
    uid: uid,
    backupId: backups.single.id,
    onProgress: progress,
  );
  final copy = File(restored['materials']!.single['filePath'] as String);
  final restoredImage = File(
    restored['notes']!.single['images'][0]['localPath'] as String,
  );
  if (restored['courses']!.single['title'] != 'Biology' ||
      restored['notes']!.single['content'] != content ||
      base64Encode(await restoredImage.readAsBytes()) != png ||
      await copy.readAsString() != sample) {
    throw StateError('Backup mismatch');
  }
  await copy.delete();
  record('Restored   •   note, course, file and PNG');
  await restoredImage.delete();
  await image.delete();
  await file.delete();
  await dir.delete();
  await account.signOut();
}
