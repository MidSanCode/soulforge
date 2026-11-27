import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'sqlite_schema.dart';

/// 按文件路径共享的 SQLite 连接。
///
/// 聊天库和用量库是同一个 `.db` 文件里的不同表。如果各自 `openDatabase`，
/// sqflite 的 singleInstance 会返回同一个句柄，但任意一方 `close()` 都会把
/// 另一方正在用的连接关掉。所以统一从这里取连接，谁也不负责关闭
/// （进程退出时由系统回收）。
class SoulForgeDatabase {
  const SoulForgeDatabase._();

  static final Map<String, Future<Database>> _connections = <String, Future<Database>>{};
  static bool _ffiReady = false;

  /// 取（或首次打开）指定路径的数据库。
  static Future<Database> forPath(String path) async {
    final existing = _connections[path];
    if (existing != null) return existing;

    final opening = _open(path);
    _connections[path] = opening;
    try {
      return await opening;
    } catch (error) {
      // 打不开就别把失败的 Future 缓存下来，否则以后永远失败。
      _connections.remove(path);
      rethrow;
    }
  }

  static Future<Database> _open(String path) async {
    if (!_ffiReady) {
      sqfliteFfiInit();
      _ffiReady = true;
    }
    final db = await openSoulForgeDatabase(path);
    await ensureSchema(db);
    return db;
  }

  /// 关闭并忘记某个路径的连接（测试清理用）。
  static Future<void> closePath(String path) async {
    final existing = _connections.remove(path);
    if (existing == null) return;
    try {
      final db = await existing;
      await db.close();
    } catch (_) {
      // 打开都失败了就没什么可关的
    }
  }

  /// 关闭全部连接。
  static Future<void> closeAll() async {
    final paths = _connections.keys.toList();
    for (final path in paths) {
      await closePath(path);
    }
  }
}
