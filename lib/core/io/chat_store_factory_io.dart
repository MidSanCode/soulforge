import 'app_paths.dart';
import 'chat_store.dart';
import 'chat_store_json.dart';
import 'chat_store_sqlite.dart';

/// 上一次打开存储时的降级原因（null 表示数据库可用）。
String? lastFallbackReason;

/// 桌面 / 移动端：优先 SQLite，失败退回 JSON 文件。
///
/// 为什么会失败：SQLite 走的是系统动态库（Windows 上是 winsqlite3.dll，
/// Win10 1703 起才有）。老系统或精简版系统上可能加载不到，这时不能让用户
/// 打不开聊天记录——直接退回 JSON。
Future<ChatStore> openChatStore(AppPaths paths) async {
  try {
    final store = SqliteChatStore(paths);
    await store.init();
    lastFallbackReason = null;
    return store;
  } catch (error) {
    lastFallbackReason = 'SQLite 不可用（$error），已退回 JSON 文件存储';
    final fallback = JsonChatStore(paths);
    await fallback.init();
    return fallback;
  }
}
