import 'dart:convert';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'file_store.dart';

/// 基于浏览器 localStorage 的存储（Web 平台）。
///
/// 取舍说明：
/// - 文本按原样保存；二进制以 base64 保存（localStorage 只支持字符串）。
/// - 单个键上限约 5MB，超出会抛异常，调用方需要处理。
/// - 目录是「前缀」概念，没有真实目录，列表通过遍历键实现。
class WebFileStore extends FileStore {
  WebFileStore(this.prefix);

  /// 所有键的统一前缀，例如 `soulforge/`。
  final String prefix;

  web.Storage get _storage => web.window.localStorage;

  @override
  String get label => '浏览器本地存储（localStorage: $prefix）';

  @override
  bool get isRealFileSystem => false;

  String _key(String path) {
    var p = path;
    if (p.startsWith('/')) p = p.substring(1);
    return '$prefix$p';
  }

  @override
  Future<void> ensureDir(String dirPath) async {
    // localStorage 没有目录，占位以让空目录可被列举
    final key = _key('$dirPath/.keep');
    if (_storage.getItem(key) == null) _storage.setItem(key, '');
  }

  @override
  Future<bool> exists(String path) async {
    if (_storage.getItem(_key(path)) != null) return true;
    // 也把「有子键」视为存在（目录）
    final dirPrefix = '${_key(path)}/';
    for (var i = 0; i < _storage.length; i++) {
      final k = _storage.key(i);
      if (k != null && k.startsWith(dirPrefix)) return true;
    }
    return false;
  }

  @override
  Future<String?> readString(String path) async => _storage.getItem(_key(path));

  @override
  Future<Uint8List?> readBytes(String path) async {
    final raw = _storage.getItem(_key(path));
    if (raw == null) return null;
    try {
      return base64Decode(raw);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeString(String path, String content, {bool atomic = true}) async {
    // localStorage 的 setItem 本身是原子的，atomic 参数仅保持接口一致
    _storage.setItem(_key(path), content);
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    _storage.setItem(_key(path), base64Encode(bytes));
  }

  @override
  Future<void> delete(String path) async {
    final key = _key(path);
    _storage.removeItem(key);
    final dirPrefix = '$key/';
    final toRemove = <String>[];
    for (var i = 0; i < _storage.length; i++) {
      final k = _storage.key(i);
      if (k != null && k.startsWith(dirPrefix)) toRemove.add(k);
    }
    for (final k in toRemove) {
      _storage.removeItem(k);
    }
  }

  @override
  Future<List<String>> listFileNames(String dirPath) async {
    final dirPrefix = '${_key(dirPath)}/';
    final result = <String>{};
    for (var i = 0; i < _storage.length; i++) {
      final k = _storage.key(i);
      if (k == null || !k.startsWith(dirPrefix)) continue;
      final rest = k.substring(dirPrefix.length);
      if (rest.isEmpty || rest.contains('/')) continue;
      if (rest == '.keep') continue;
      result.add(rest);
    }
    final list = result.toList()..sort();
    return list;
  }

  @override
  Future<List<String>> listDirNames(String dirPath) async {
    final dirPrefix = '${_key(dirPath)}/';
    final result = <String>{};
    for (var i = 0; i < _storage.length; i++) {
      final k = _storage.key(i);
      if (k == null || !k.startsWith(dirPrefix)) continue;
      final rest = k.substring(dirPrefix.length);
      final slash = rest.indexOf('/');
      if (slash <= 0) continue;
      result.add(rest.substring(0, slash));
    }
    final list = result.toList()..sort();
    return list;
  }
}
