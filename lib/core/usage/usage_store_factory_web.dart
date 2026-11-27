import '../io/app_paths.dart';
import 'usage_store.dart';
import 'usage_store_idb_web.dart';
import 'usage_store_json.dart';

/// Web：优先 IndexedDB，失败退回 JSON（localStorage）。
Future<UsageStore> openUsageStore(AppPaths paths) async {
  try {
    final store = IdbUsageStore(paths);
    await store.init();
    return store;
  } catch (_) {
    final fallback = JsonUsageStore(paths);
    await fallback.init();
    return fallback;
  }
}
