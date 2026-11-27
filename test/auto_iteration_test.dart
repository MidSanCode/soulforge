import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/iteration/iteration_scheduler.dart';

void main() {
  group('autoIterationDayKey', () {
    test('按本地日期生成 yyyy-MM-dd', () {
      expect(autoIterationDayKey(DateTime(2026, 1, 5)), '2026-01-05');
      expect(autoIterationDayKey(DateTime(2026, 11, 26, 23, 59)), '2026-11-26');
    });
  });

  group('AutoIterationQuota', () {
    test('同一天消耗会累加', () {
      var quota = const AutoIterationQuota(dayKey: '2026-11-26', count: 2);
      quota = quota.consumed('2026-11-26');
      expect(quota.count, 3);
      expect(quota.dayKey, '2026-11-26');
    });

    test('跨天后自动归零', () {
      const quota = AutoIterationQuota(dayKey: '2026-11-25', count: 9);
      final next = quota.consumed('2026-11-26');
      expect(next.count, 1);
      expect(next.dayKey, '2026-11-26');
    });

    test('rollOver 在跨天时归零，不跨天时保持', () {
      const quota = AutoIterationQuota(dayKey: '2026-11-26', count: 4);
      expect(quota.rollOver('2026-11-26').count, 4);
      expect(quota.rollOver('2026-11-27').count, 0);
    });

    test('空日期视为全新计数', () {
      const quota = AutoIterationQuota();
      expect(quota.rollOver('2026-11-26').count, 0);
    });

    test('JSON 往返', () {
      const quota = AutoIterationQuota(dayKey: '2026-11-26', count: 3);
      final restored = AutoIterationQuota.fromJson(quota.toJson());
      expect(restored.dayKey, '2026-11-26');
      expect(restored.count, 3);
    });
  });

  group('decideAutoIteration', () {
    AutoIterationDecision decide({
      bool enabled = true,
      int everyTurns = 10,
      int turnsSinceLast = 10,
      int maxPerDay = 5,
      int usedToday = 0,
      bool busy = false,
    }) =>
        decideAutoIteration(
          enabled: enabled,
          everyTurns: everyTurns,
          turnsSinceLast: turnsSinceLast,
          maxPerDay: maxPerDay,
          usedToday: usedToday,
          busy: busy,
        );

    test('未启用时跳过', () {
      final d = decide(enabled: false);
      expect(d.shouldRun, isFalse);
      expect(d.skipReason, AutoIterationSkipReason.disabled);
    });

    test('正在生成时跳过', () {
      final d = decide(busy: true);
      expect(d.shouldRun, isFalse);
      expect(d.skipReason, AutoIterationSkipReason.busy);
    });

    test('轮数不足时跳过', () {
      final d = decide(everyTurns: 10, turnsSinceLast: 9);
      expect(d.shouldRun, isFalse);
      expect(d.skipReason, AutoIterationSkipReason.notEnoughTurns);
    });

    test('刚好达到轮数就触发', () {
      final d = decide(everyTurns: 10, turnsSinceLast: 10);
      expect(d.shouldRun, isTrue);
      expect(d.skipReason, isNull);
    });

    test('达到每日上限时跳过', () {
      final d = decide(maxPerDay: 5, usedToday: 5);
      expect(d.shouldRun, isFalse);
      expect(d.skipReason, AutoIterationSkipReason.dailyLimit);
    });

    test('每日上限为 0 表示不限次数', () {
      final d = decide(maxPerDay: 0, usedToday: 999);
      expect(d.shouldRun, isTrue);
    });

    test('everyTurns 小于 1 时按 1 处理', () {
      expect(decide(everyTurns: 0, turnsSinceLast: 1).shouldRun, isTrue);
      expect(decide(everyTurns: -3, turnsSinceLast: 0).shouldRun, isFalse);
    });

    test('判定顺序：先看开关，再看忙碌', () {
      // 关掉开关时，即便忙也不该报「正在生成」
      final d = decide(enabled: false, busy: true);
      expect(d.skipReason, AutoIterationSkipReason.disabled);
    });

    test('有可读的说明文本', () {
      expect(decide(enabled: false).label, '自动迭代未启用');
      expect(decide().label, '触发自动迭代');
    });
  });
}
