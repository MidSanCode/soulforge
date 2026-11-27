import '../io/app_paths.dart';
import 'usage_store.dart';
import 'usage_store_json.dart';
import 'usage_store_sqlite.dart';

/// 桌面 / 移动端：优先 SQLite，失败退回 JSON。
Future<UsageStore> openUsageStore(AppPaths paths) async {
  try {
    final store = SqliteUsageStore(paths);
    await store.init();
    return store;
  } catch (_) {
    final fallback = JsonUsageStore(paths);
    await fallback.init();
    return fallback;
  }
}
