import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../io/app_paths.dart';
import '../io/idb_database_web.dart';
import 'usage_models.dart';
import 'usage_store.dart';

/// 基于 IndexedDB 的用量统计（Web）。
///
/// 聚合在 Dart 侧做：用量条目的字段少、单条很小，几千到几万条读进内存
/// 聚合一次只要几十毫秒，比在 IndexedDB 上手工写游标聚合简单可靠得多。
/// 如果哪天真的到了十万条级别，再把 dailySeries 换成按 `by_day` 索引分段查。
class IdbUsageStore extends UsageStore {
  IdbUsageStore(this.paths);

  final AppPaths paths;

  @override
  String get label => 'IndexedDB（${IdbDatabase.name} · usage）';

  @override
  Future<void> init() async {
    await IdbDatabase.open();
  }

  Future<List<UsageRecord>> _all() async {
    final db = await IdbDatabase.open();
    final tx = db.transaction(IdbDatabase.usageStore.toJS, 'readonly');
    final request = tx.objectStore(IdbDatabase.usageStore).getAll();
    final result = await _request(request);
    final raw = result.dartify();
    if (raw is! List) return <UsageRecord>[];
    return raw.whereType<Map>().map((e) {
      final map = Map<String, dynamic>.from(e);
      return UsageRecord.fromJson(map);
    }).toList();
  }

  @override
  Future<void> record(UsageRecord record) async {
    final db = await IdbDatabase.open();
    final tx = db.transaction(IdbDatabase.usageStore.toJS, 'readwrite');
    tx.objectStore(IdbDatabase.usageStore).add(record.toJson().jsify()!);
    await _transactionDone(tx);
  }

  List<UsageRecord> _filtered(List<UsageRecord> all, {String? day, String? month, String? model}) {
    return all.where((r) {
      if (day != null && day.isNotEmpty && r.day != day) return false;
      if (month != null && month.isNotEmpty && r.month != month) return false;
      if (model != null && model.isNotEmpty && r.model != model) return false;
      return true;
    }).toList();
  }

  @override
  Future<UsageTotals> totals({String? day, String? month, String? model}) async {
    final list = _filtered(await _all(), day: day, month: month, model: model);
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
    final all = await _all();
    final since = UsageClock.dayKey(DateTime.now().subtract(Duration(days: days)));
    final buckets = <String, UsageDaily>{};
    for (final r in all) {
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
    final list = _filtered(await _all(), day: day, month: month);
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
    final all = await _all();
    all.sort((a, b) => b.ts.compareTo(a.ts));
    return all.take(limit).toList();
  }

  @override
  Future<void> clear() async {
    final db = await IdbDatabase.open();
    final tx = db.transaction(IdbDatabase.usageStore.toJS, 'readwrite');
    tx.objectStore(IdbDatabase.usageStore).clear();
    await _transactionDone(tx);
  }

  @override
  Future<void> close() async {}

  Future<JSAny?> _request(web.IDBRequest request) {
    final completer = Completer<JSAny?>();
    request.onsuccess = ((web.Event e) {
      if (!completer.isCompleted) completer.complete(request.result);
    }).toJS;
    request.onerror = ((web.Event e) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError('IndexedDB 操作失败：${request.error?.message ?? 'unknown'}'),
        );
      }
    }).toJS;
    return completer.future;
  }

  Future<void> _transactionDone(web.IDBTransaction tx) {
    final completer = Completer<void>();
    tx.oncomplete = ((web.Event e) {
      if (!completer.isCompleted) completer.complete();
    }).toJS;
    tx.onerror = ((web.Event e) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('IndexedDB 事务失败'));
      }
    }).toJS;
    tx.onabort = ((web.Event e) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('IndexedDB 事务被中止'));
      }
    }).toJS;
    return completer.future;
  }
}
