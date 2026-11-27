import 'dart:convert';

import '../io/app_paths.dart';
import 'usage_models.dart';
import 'usage_store.dart';

/// 基于 JSON 文件的用量统计（兜底实现）。
///
/// 只在数据库完全不可用时使用。为了不让文件无限膨胀，只保留最近
/// [maxRecords] 条；更早的数据在真实存储里是完整保留的。
class JsonUsageStore extends UsageStore {
  JsonUsageStore(this.paths);

  final AppPaths paths;

  static const int maxRecords = 5000;

  List<UsageRecord> _records = <UsageRecord>[];
  bool _loaded = false;

  @override
  String get label => 'JSON 文件（usage.json · 兼容模式）';

  @override
  Future<void> init() async {
    await _ensureLoaded();
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final raw = await JsonStore.readString(paths.usageFile);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _records = decoded
              .whereType<Map>()
              .map((e) => UsageRecord.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        }
      } catch (_) {
        _records = <UsageRecord>[];
      }
    }
    _loaded = true;
  }

  Future<void> _flush() async {
    if (_records.length > maxRecords) {
      _records = _records.sublist(_records.length - maxRecords);
    }
    await JsonStore.writeString(
      paths.usageFile,
      jsonEncode(_records.map((r) => r.toJson()).toList()),
    );
  }

  @override
  Future<void> record(UsageRecord record) async {
    await _ensureLoaded();
    _records.add(record);
    await _flush();
  }

  List<UsageRecord> _filtered({String? day, String? month, String? model}) {
    return _records.where((r) {
      if (day != null && day.isNotEmpty && r.day != day) return false;
      if (month != null && month.isNotEmpty && r.month != month) return false;
      if (model != null && model.isNotEmpty && r.model != model) return false;
      return true;
    }).toList();
  }

  @override
  Future<UsageTotals> totals({String? day, String? month, String? model}) async {
    await _ensureLoaded();
    final list = _filtered(day: day, month: month, model: model);
    var prompt = 0, completion = 0, total = 0, cost = 0;
    for (final r in list) {
      prompt += r.promptTokens;
      completion += r.completionTokens;
      total += r.totalTokens;
      cost += r.costMicros;
    }
    return UsageTotals(
      requests: list.length,
      promptTokens: prompt,
      completionTokens: completion,
      totalTokens: total,
      costMicros: cost,
    );
  }

  @override
  Future<List<UsageDaily>> dailySeries({int days = 30}) async {
    await _ensureLoaded();
    final since = UsageClock.dayKey(DateTime.now().subtract(Duration(days: days)));
    final buckets = <String, UsageDaily>{};
    for (final r in _records) {
      if (r.day.compareTo(since) < 0) continue;
      final prev = buckets[r.day];
      buckets[r.day] = UsageDaily(
        day: r.day,
        totalTokens: (prev?.totalTokens ?? 0) + r.totalTokens,
        costMicros: (prev?.costMicros ?? 0) + r.costMicros,
        requests: (prev?.requests ?? 0) + 1,
      );
    }
    final keys = buckets.keys.toList()..sort();
    return keys.map((k) => buckets[k]!).toList();
  }

  @override
  Future<List<UsageByModel>> byModel({String? day, String? month}) async {
    await _ensureLoaded();
    final list = _filtered(day: day, month: month);
    final buckets = <String, UsageByModel>{};
    for (final r in list) {
      final prev = buckets[r.model];
      buckets[r.model] = UsageByModel(
        model: r.model,
        totalTokens: (prev?.totalTokens ?? 0) + r.totalTokens,
        costMicros: (prev?.costMicros ?? 0) + r.costMicros,
        requests: (prev?.requests ?? 0) + 1,
      );
    }
    final result = buckets.values.toList()
      ..sort((a, b) => b.totalTokens.compareTo(a.totalTokens));
    return result;
  }

  @override
  Future<List<UsageRecord>> recent({int limit = 200}) async {
    await _ensureLoaded();
    final sorted = List<UsageRecord>.from(_records)
      ..sort((a, b) => b.ts.compareTo(a.ts));
    return sorted.take(limit).toList();
  }

  @override
  Future<void> clear() async {
    _records = <UsageRecord>[];
    _loaded = true;
    await _flush();
  }

  @override
  Future<void> close() async {}
}
