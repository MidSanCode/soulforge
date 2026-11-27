import '../io/app_paths.dart';
import 'usage_models.dart';
import 'usage_store_factory_io.dart'
    if (dart.library.js_interop) 'usage_store_factory_web.dart' as impl;

/// 用量统计的持久化接口。
///
/// 和聊天存储分开是因为两者的写入模式完全不同：聊天是「大块、低频」，
/// 用量是「小条、每次请求一条」。但桌面端它们共用同一个 `.db` 文件
/// （不同的表），Web 端共用同一个 IndexedDB（不同的 objectStore）。
abstract class UsageStore {
  String get label;

  Future<void> init();

  /// 记一条用量。
  Future<void> record(UsageRecord record);

  /// 汇总。[day] / [month] / [model] 为空表示不限制该维度。
  Future<UsageTotals> totals({String? day, String? month, String? model});

  /// 最近 [days] 天的每日汇总（用于趋势图），按日期升序。
  Future<List<UsageDaily>> dailySeries({int days = 30});

  /// 按模型汇总，按消耗倒序。
  Future<List<UsageByModel>> byModel({String? day, String? month});

  /// 最近的原始记录，用于明细列表。
  Future<List<UsageRecord>> recent({int limit = 200});

  Future<void> clear();

  Future<void> close();
}

/// 当前平台的用量存储。
class UsageStoreFactory {
  UsageStoreFactory._();

  static Future<UsageStore> open(AppPaths paths) => impl.openUsageStore(paths);
}
