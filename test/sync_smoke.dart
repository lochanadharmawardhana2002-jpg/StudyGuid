import 'dart:io';
import 'package:studygrid/data/study_repository.dart';

// Uses a private SQLite database and an ephemeral local HTTP server.
Future<List<String>> checkOfflineSync() async {
  final dir = await Directory.systemTemp.createTemp('studygrid-sync-');
  final repo = StudyRepository();
  await repo.initialize(directory: dir);
  final listener = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final calls = <String>[];
  final evidence = <String>[];
  final base = 'http://127.0.0.1:${listener.port}/api';
  bool available = false;
  listener.listen((req) async {
    await req.drain<void>();
    if (!available) {
      req.response.statusCode = 503;
    } else {
      calls.add('${req.method} ${req.uri.path}');
      req.response.write('[]');
    }
    await req.response.close();
  });
  try {
    const item = {'id': 'qa1', 'name': 'Biology'};
    await repo.save('courses', item, isNew: true);
    await repo.save('courses', {...item, 'name': 'Science'}, isNew: false);
    await repo.delete('courses', 'qa1');
    try {
      await repo.synchronize(base);
      throw StateError('Offline endpoint unexpectedly accepted writes');
    } catch (error) {
      if (!error.toString().contains('503')) rethrow;
    }
    if (await repo.pendingChanges() != 3) throw StateError('Lost queued edits');
    evidence.add('HTTP 503   •   3 edits retained');
    available = true;
    await repo.synchronize(base);
    if (await repo.pendingChanges() != 0) throw StateError('Queue not drained');
    final gets = [for (final k in StudyRepository.kinds) 'GET /api/$k'];
    final expected = [
      'POST /api/courses',
      'PUT /api/courses/qa1',
      'DELETE /api/courses/qa1',
      ...gets,
      ...gets,
    ];
    await repo.synchronize('$base/');
    if (calls.join('|') != expected.join('|')) {
      throw StateError('Wrong paths: $calls');
    }
    evidence.addAll(calls.take(4));
    evidence.add('Retry   •   5 reads, 0 repeat writes');
    evidence.add('Queue   •   ${await repo.pendingChanges()} edits left');
    return evidence;
  } finally {
    await listener.close(force: true);
    await repo.close();
    await dir.delete(recursive: true);
  }
}
