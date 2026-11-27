import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/usage/quota.dart';

QuotaPolicy policy({
  bool enabled = true,
  String period = QuotaPeriod.daily,
  int globalLimit = 0,
  Map<String, int> modelLimits = const <String, int>{},
  double warnRatio = 0.8,
}) {
  return QuotaPolicy(
    enabled: enabled,
    period: period,
    globalLimitTokens: globalLimit,
    modelLimits: modelLimits,
    warnRatio: warnRatio,
  );
}

void main() {
  group('额度判定', () {
    test('未启用时一律放行', () {
      final decision = evaluateQuota(
        policy: policy(enabled: false, globalLimit: 1),
        model: 'gpt-4o',
        modelUsedTokens: 999999,
        globalUsedTokens: 999999,
      );
      expect(decision.allowed, isTrue);
      expect(decision.isWarning, isFalse);
    });

    test('全局限额没用完就放行', () {
      final decision = evaluateQuota(
        policy: policy(globalLimit: 10000),
        model: 'gpt-4o',
        modelUsedTokens: 1000,
        globalUsedTokens: 3000,
      );
      expect(decision.allowed, isTrue);
      expect(decision.status.limitTokens, 10000);
      expect(decision.status.usedTokens, 3000);
    });

    test('全局限额用完时拒绝', () {
      final decision = evaluateQuota(
        policy: policy(globalLimit: 10000),
        model: 'gpt-4o',
        modelUsedTokens: 4000,
        globalUsedTokens: 10000,
      );
      expect(decision.allowed, isFalse);
      expect(decision.reason, QuotaScope.global);
      expect(decision.status.exceeded, isTrue);
    });

    test('预估 token 也要计入，避免一次大请求冲爆额度', () {
      final decision = evaluateQuota(
        policy: policy(globalLimit: 10000),
        model: 'gpt-4o',
        modelUsedTokens: 9000,
        globalUsedTokens: 9000,
        estimatedTokens: 2000,
      );
      expect(decision.allowed, isFalse);
    });

    test('预估刚好卡在上限内则放行', () {
      final decision = evaluateQuota(
        policy: policy(globalLimit: 10000),
        model: 'gpt-4o',
        modelUsedTokens: 8000,
        globalUsedTokens: 8000,
        estimatedTokens: 2000,
      );
      expect(decision.allowed, isTrue);
    });

    test('模型限额优先于全局限额（报错更具体）', () {
      final decision = evaluateQuota(
        policy: policy(
          globalLimit: 100000,
          modelLimits: <String, int>{'cheap-model': 500},
        ),
        model: 'cheap-model',
        modelUsedTokens: 500,
        globalUsedTokens: 600,
      );
      expect(decision.allowed, isFalse);
      expect(decision.reason, QuotaScope.model);
      expect(decision.status.model, 'cheap-model');
      expect(decision.status.limitTokens, 500);
    });

    test('模型没配限额时只受全局限额约束', () {
      final decision = evaluateQuota(
        policy: policy(
          globalLimit: 10000,
          modelLimits: <String, int>{'expensive-model': 100},
        ),
        model: 'other-model',
        modelUsedTokens: 5000,
        globalUsedTokens: 5000,
      );
      expect(decision.allowed, isTrue);
      expect(decision.status.scope, QuotaScope.global);
    });

    test('达到告警比例时带 warning 但仍放行', () {
      final decision = evaluateQuota(
        policy: policy(globalLimit: 10000, warnRatio: 0.8),
        model: 'gpt-4o',
        modelUsedTokens: 8500,
        globalUsedTokens: 8500,
      );
      expect(decision.allowed, isTrue);
      expect(decision.isWarning, isTrue);
      expect(decision.status.ratio, closeTo(0.85, 0.0001));
    });

    test('没到告警比例不带 warning', () {
      final decision = evaluateQuota(
        policy: policy(globalLimit: 10000, warnRatio: 0.8),
        model: 'gpt-4o',
        modelUsedTokens: 3000,
        globalUsedTokens: 3000,
      );
      expect(decision.allowed, isTrue);
      expect(decision.isWarning, isFalse);
    });

    test('剩余额度不会为负', () {
      final decision = evaluateQuota(
        policy: policy(globalLimit: 1000),
        model: 'gpt-4o',
        modelUsedTokens: 2000,
        globalUsedTokens: 2000,
      );
      expect(decision.status.remaining, 0);
    });

    test('不限额度时 remaining 返回 -1（表示无上限）', () {
      final decision = evaluateQuota(
        policy: policy(globalLimit: 0),
        model: 'gpt-4o',
        modelUsedTokens: 500,
        globalUsedTokens: 500,
      );
      expect(decision.status.remaining, -1);
      expect(decision.status.hasLimit, isFalse);
    });

    test('月周期窗口只给 month，日周期只给 day', () {
      final now = DateTime(2026, 11, 26, 10, 30);
      final daily = quotaWindow(policy(period: QuotaPeriod.daily), now);
      expect(daily.day, '2026-11-26');
      expect(daily.month, isNull);

      final monthly = quotaWindow(policy(period: QuotaPeriod.monthly), now);
      expect(monthly.day, isNull);
      expect(monthly.month, '2026-11');
    });
  });
}
