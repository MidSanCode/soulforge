import 'dart:io';
import 'dart:typed_data';

import 'file_store.dart';

/// 基于真实文件系统的存储（Windows / macOS / Linux / Android / iOS）。
class IoFileStore extends FileStore {
  IoFileStore(this.rootPath);

  /// 根目录绝对路径。
  final String rootPath;

  @override
  String get label => rootPath;

  @override
  bool get isRealFileSystem => true;

  @override
  String join(String a, String b) {
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    if (a.endsWith('/') || a.endsWith(Platform.pathSeparator)) return '$a$b';
    return '$a/$b';
  }

  @override
  String fileName(String path) => path.split(RegExp(r'[\\/]')).last;

  @override
  String dirName(String path) {
    final idx = path.lastIndexOf('/');
    final alt = path.lastIndexOf('\\');
    final cut = idx > alt ? idx : alt;
    return cut <= 0 ? path : path.substring(0, cut);
  }

  @override
  Future<void> ensureDir(String dirPath) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) await dir.create(recursive: true);
  }

  @override
  Future<bool> exists(String path) async {
    final type = await FileSystemEntity.type(path);
    return type != FileSystemEntityType.notFound;
  }

  @override
  Future<String?> readString(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List?> readBytes(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeString(String path, String content, {bool atomic = true}) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    if (!atomic) {
      await file.writeAsString(content, flush: true);
      return;
    }
    final tmp = File('$path.tmp');
    await tmp.writeAsString(content, flush: true);
    if (await file.exists()) await file.delete();
    await tmp.rename(path);
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  @override
  Future<void> delete(String path) async {
    final type = await FileSystemEntity.type(path);
    if (type == FileSystemEntityType.notFound) return;
    if (type == FileSystemEntityType.directory) {
      await Directory(path).delete(recursive: true);
    } else {
      await File(path).delete();
    }
  }

  @override
  Future<List<String>> listFileNames(String dirPath) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) return <String>[];
    final result = <String>[];
    await for (final entity in dir.list()) {
      if (entity is File) result.add(fileName(entity.path));
    }
    result.sort();
    return result;
  }

  @override
  Future<List<String>> listDirNames(String dirPath) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) return <String>[];
    final result = <String>[];
    await for (final entity in dir.list()) {
      if (entity is Directory) result.add(fileName(entity.path));
    }
    result.sort();
    return result;
  }
}
