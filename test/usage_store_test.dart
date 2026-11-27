import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/io/app_paths.dart';
import 'package:soulforge/core/io/sqlite_database.dart';
import 'package:soulforge/core/usage/usage_models.dart';
import 'package:soulforge/core/usage/usage_store_sqlite.dart';

UsageRecord record({
  required int ts,
  String model = 'gpt-4o',
  int prompt = 100,
  int completion = 50,
  int cost = 0,
  String kind = UsageKind.chat,
}) {
  final time = DateTime.fromMillisecondsSinceEpoch(ts);
  return UsageRecord(
    ts: ts,
    day: UsageClock.dayKey(time),
    month: UsageClock.monthKey(time),
    provider: 'openai',
    model: model,
    promptTokens: prompt,
    completionTokens: completion,
    totalTokens: prompt + completion,
    costMicros: cost,
    durationMs: 1200,
    kind: kind,
  );
}

void main() {
  late Directory temp;
  late AppPaths paths;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('soulforge_usage_');
    paths = await AppPaths.override(temp.path);
  });

  tearDown(() async {
    await SoulForgeDatabase.closePath(paths.databaseFile);
    try {
      if (temp.existsSync()) await temp.delete(recursive: true);
    } catch (_) {}
  });

  group('SQLite 用量统计', () {
    test('记录后能汇总 token 与请求数', () async {
      final store = SqliteUsageStore(paths);
      await store.init();

      final now = DateTime.now().millisecondsSinceEpoch;
      await store.record(record(ts: now, prompt: 100, completion: 50));
      await store.record(record(ts: now + 1000, prompt: 200, completion: 100));

      final today = UsageClock.dayKey(DateTime.now());
      final totals = await store.totals(day: today);

      expect(totals.requests, 2);
      expect(totals.promptTokens, 300);
      expect(totals.completionTokens, 150);
      expect(totals.totalTokens, 450);

      await store.close();
    });

    test('按模型汇总，消耗多的排前面', () async {
      final store = SqliteUsageStore(paths);
      await store.init();

      final now = DateTime.now().millisecondsSinceEpoch;
      await store.record(record(ts: now, model: 'cheap', prompt: 10, completion: 10));
      await store.record(record(ts: now, model: 'expensive', prompt: 1000, completion: 1000));
      await store.record(record(ts: now, model: 'expensive', prompt: 500, completion: 500));

      final byModel = await store.byModel(day: UsageClock.dayKey(DateTime.now()));
      expect(byModel.first.model, 'expensive');
      expect(byModel.first.totalTokens, 3000);
      expect(byModel.first.requests, 2);
      expect(byModel.last.model, 'cheap');

      await store.close();
    });

    test('分模型查询只返回该模型', () async {
      final store = SqliteUsageStore(paths);
      await store.init();

      final now = DateTime.now().millisecondsSinceEpoch;
      await store.record(record(ts: now, model: 'a', prompt: 10, completion: 0));
      await store.record(record(ts: now, model: 'b', prompt: 20, completion: 0));

      final totals = await store.totals(
        day: UsageClock.dayKey(DateTime.now()),
        model: 'b',
      );
      expect(totals.totalTokens, 20);
      expect(totals.requests, 1);

      await store.close();
    });

    test('费用按微美元累加', () async {
      final store = SqliteUsageStore(paths);
      await store.init();

      final now = DateTime.now().millisecondsSinceEpoch;
      await store.record(record(ts: now, cost: 1500));
      await store.record(record(ts: now, cost: 2500));

      final totals = await store.totals(day: UsageClock.dayKey(DateTime.now()));
      expect(totals.costMicros, 4000);
      expect(totals.costUsd, closeTo(0.004, 1e-9));

      await store.close();
    });

    test('每日趋势按日期升序', () async {
      final store = SqliteUsageStore(paths);
      await store.init();

      final today = DateTime.now();
      final yesterday = today.subtract(const Duration(days: 1));
      await store.record(record(ts: today.millisecondsSinceEpoch, prompt: 100, completion: 0));
      await store.record(record(ts: yesterday.millisecondsSinceEpoch, prompt: 50, completion: 0));

      final series = await store.dailySeries(days: 7);
      expect(series.length, 2);
      expect(series.first.day.compareTo(series.last.day), lessThan(0));
      expect(series.last.totalTokens, 100);

      await store.close();
    });

    test('recent 按时间倒序', () async {
      final store = SqliteUsageStore(paths);
      await store.init();

      final now = DateTime.now().millisecondsSinceEpoch;
      await store.record(record(ts: now - 10000, model: 'old'));
      await store.record(record(ts: now, model: 'new'));

      final list = await store.recent(limit: 10);
      expect(list.first.model, 'new');
      expect(list.length, 2);

      await store.close();
    });

    test('清空后汇总归零', () async {
      final store = SqliteUsageStore(paths);
      await store.init();

      await store.record(record(ts: DateTime.now().millisecondsSinceEpoch));
      await store.clear();

      final totals = await store.totals();
      expect(totals.requests, 0);
      expect(totals.totalTokens, 0);

      await store.close();
    });

    test('跨月记录能被月维度筛出来', () async {
      final store = SqliteUsageStore(paths);
      await store.init();

      final now = DateTime.now();
      final lastMonth = DateTime(now.year, now.month - 1, 15);
      await store.record(record(ts: now.millisecondsSinceEpoch, prompt: 100, completion: 0));
      await store.record(record(ts: lastMonth.millisecondsSinceEpoch, prompt: 70, completion: 0));

      final thisMonth = await store.totals(month: UsageClock.monthKey(now));
      expect(thisMonth.totalTokens, 100);

      final prevMonth = await store.totals(month: UsageClock.monthKey(lastMonth));
      expect(prevMonth.totalTokens, 70);

      await store.close();
    });
  });

  group('用量模型', () {
    test('日期键使用本地时区', () {
      final time = DateTime(2026, 3, 5, 23, 59);
      expect(UsageClock.dayKey(time), '2026-03-05');
      expect(UsageClock.monthKey(time), '2026-03');
    });

    test('月份补零', () {
      expect(UsageClock.monthKey(DateTime(2026, 1, 1)), '2026-01');
      expect(UsageClock.dayKey(DateTime(2026, 1, 9)), '2026-01-09');
    });

    test('UsageKind 覆盖四种调用类型', () {
      expect(UsageKind.all.length, 4);
      expect(UsageKind.label(UsageKind.iteration), '自迭代');
      expect(UsageKind.label(UsageKind.image), '生图');
    });
  });
}
