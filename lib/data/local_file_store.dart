import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

class LocalFileStore {
  const LocalFileStore();

  static const maxImageBytes = 20 * 1024 * 1024;
  static const _imageExtensions = {
    '.jpg',
    '.jpeg',
    '.png',
    '.gif',
    '.webp',
    '.bmp',
  };

  Future<File> copyIntoLibrary(String sourcePath, String fileName) async {
    final destination = await createMaterialDestination(fileName);
    return File(sourcePath).copy(destination.path);
  }

  // Never follow paths supplied by a remote record outside this app's library.
  Future<void> removeMaterialCopy(
    String filePath,
    Iterable<String> remainingPaths, {
    Directory? documents,
  }) async {
    if (filePath.isEmpty || !path.isAbsolute(filePath)) return;
    final root = documents ?? await getApplicationDocumentsDirectory();
    final library = path.join(root.path, 'materials');
    if (!path.equals(path.dirname(filePath), library) ||
        !RegExp(r'^\d{16,}_').hasMatch(path.basename(filePath)) ||
        remainingPaths.any((other) => path.equals(filePath, other))) {
      return;
    }
    if (await FileSystemEntity.type(library, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(filePath, followLinks: false) !=
            FileSystemEntityType.file) {
      return;
    }
    await File(filePath).delete();
  }

  Future<File> createMaterialDestination(String fileName) async {
    final documents = await getApplicationDocumentsDirectory();
    final materials = Directory(path.join(documents.path, 'materials'));
    await materials.create(recursive: true);
    final safeName = path.basename(fileName);
    final destination = File(path.join(
      materials.path,
      '${DateTime.now().microsecondsSinceEpoch}_$safeName',
    ));
    return destination;
  }

  Future<File> copyImageIntoLibrary(String sourcePath, String fileName) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException(
        'The selected image is no longer available.',
        sourcePath,
      );
    }
    final size = await source.length();
    if (size > maxImageBytes) {
      throw const FormatException('Choose an image smaller than 20 MB.');
    }
    final extension = _imageExtension(fileName);
    final images = await _imageDirectory();
    final safeName = _safeImageName(fileName, extension);
    final destination = path.join(
      images.path,
      '${DateTime.now().microsecondsSinceEpoch}_$safeName',
    );
    return source.copy(destination);
  }

  Future<File> saveSyncedImage(Uint8List bytes, String fileName) async {
    if (bytes.length > maxImageBytes) {
      throw const FormatException('Synced image exceeds the 20 MB limit.');
    }
    final destination = await createImageDestination(fileName);
    return destination.writeAsBytes(bytes, flush: true);
  }

  Future<File> createImageDestination(String fileName) async {
    final extension = _imageExtension(fileName);
    final images = await _imageDirectory();
    final safeName = _safeImageName(fileName, extension);
    return File(
      path.join(
        images.path,
        '${DateTime.now().microsecondsSinceEpoch}_$safeName',
      ),
    );
  }

  Future<Directory> _imageDirectory() async {
    final documents = await getApplicationDocumentsDirectory();
    final images = Directory(path.join(documents.path, 'note_images'));
    await images.create(recursive: true);
    return images;
  }

  String _imageExtension(String fileName) {
    final extension = path.extension(fileName).toLowerCase();
    if (!_imageExtensions.contains(extension)) {
      throw const FormatException('Choose a JPG, PNG, GIF, WEBP or BMP image.');
    }
    return extension;
  }

  String _safeImageName(String fileName, String extension) {
    final name = path
        .basenameWithoutExtension(fileName)
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return '${name.isEmpty ? 'study_image' : name}$extension';
  }
}
