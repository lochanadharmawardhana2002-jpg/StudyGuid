import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studygrid/data/local_file_store.dart';

void main() {
  test('P05 remove only the last reference to an app-owned copy', () async {
    final root = await Directory.systemTemp.createTemp('studygrid-cleanup-');
    addTearDown(() => root.delete(recursive: true));
    final dir = await Directory('${root.path}/materials').create();
    const store = LocalFileStore();
    const name = '1797718655101639_Worksheet.pdf';
    final source = await File('${root.path}/$name').writeAsString('source');
    final copy = await source.copy('${dir.path}/$name');
    final other = await source.copy('${dir.path}/worksheet.pdf');
    await store.removeMaterialCopy(source.path, [], documents: root);
    await store.removeMaterialCopy(other.path, [], documents: root);
    await store.removeMaterialCopy(copy.path, [copy.path], documents: root);
    expect(await copy.exists(), isTrue);
    await store.removeMaterialCopy(copy.path, [], documents: root);
    expect(await copy.exists(), isFalse);
    expect(await source.readAsString(), 'source');
    expect(await other.readAsString(), 'source');
  });
}
