import 'app_paths.dart';
import 'chat_store.dart';
import 'chat_store_idb_web.dart';
import 'chat_store_json.dart';

/// 上一次打开存储时的降级原因（null 表示数据库可用）。
String? lastFallbackReason;

/// Web：优先 IndexedDB，失败退回 localStorage（JSON 文件）。
///
/// 会失败的情况：隐私模式、浏览器禁用了站点数据、或者用户手工清过配额。
Future<ChatStore> openChatStore(AppPaths paths) async {
  try {
    final store = IdbChatStore(paths);
    await store.init();
    lastFallbackReason = null;
    return store;
  } catch (error) {
    lastFallbackReason = 'IndexedDB 不可用（$error），已退回 localStorage';
    final fallback = JsonChatStore(paths);
    await fallback.init();
    return fallback;
  }
}
