import '../models/settings.dart';
import 'usage_models.dart';
import 'usage_store.dart';

/// 额度周期。
class QuotaPeriod {
  const QuotaPeriod._();

  static const String daily = 'daily';
  static const String monthly = 'monthly';

  static const List<String> all = <String>[daily, monthly];
}

/// 额度策略：从设置里读出来的一份快照。
///
/// 做成不可变快照而不是直接传 [AppSettings]，是为了让判定逻辑变成纯函数，
/// 可以脱离 Flutter 和存储单独测试。
class QuotaPolicy {
  const QuotaPolicy({
    this.enabled = false,
    this.period = QuotaPeriod.daily,
    this.globalLimitTokens = 0,
    this.modelLimits = const <String, int>{},
    this.warnRatio = 0.8,
  });

  final bool enabled;
  final String period;

  /// 全局上限（该周期内所有模型合计），0 表示不限。
  final int globalLimitTokens;

  /// 分模型上限（该周期内该模型），0 或缺省表示不限。
  final Map<String, int> modelLimits;

  /// 超过这个比例就开始提醒，0~1。
  final double warnRatio;

  bool get isMonthly => period == QuotaPeriod.monthly;

  factory QuotaPolicy.fromSettings(AppSettings settings) {
    return QuotaPolicy(
      enabled: settings.quotaEnabled,
      period: settings.quotaPeriod,
      globalLimitTokens: settings.quotaLimitTokens,
      modelLimits: Map<String, int>.from(settings.modelQuotas),
      warnRatio: settings.quotaWarnRatio.clamp(0.1, 1.0),
    );
  }
}

/// 当前用量与上限的关系。
class QuotaStatus {
  const QuotaStatus({
    required this.model,
    required this.usedTokens,
    required this.limitTokens,
    this.exceeded = false,
    this.warning = false,
    this.scope = QuotaScope.global,
    this.period = QuotaPeriod.daily,
  });

  final String model;
  final int usedTokens;

  /// 0 表示不限。
  final int limitTokens;
  final bool exceeded;
  final bool warning;

  /// 触发的是全局限额还是模型限额。
  final String scope;
  final String period;

  bool get hasLimit => limitTokens > 0;

  double get ratio {
    if (limitTokens <= 0) return 0;
    return usedTokens / limitTokens;
  }

  int get remaining {
    if (limitTokens <= 0) return -1;
    final left = limitTokens - usedTokens;
    return left < 0 ? 0 : left;
  }
}

/// 限额作用域。
class QuotaScope {
  const QuotaScope._();

  static const String global = 'global';
  static const String model = 'model';
}

/// 一次请求能不能发。
class QuotaDecision {
  const QuotaDecision({
    required this.allowed,
    required this.status,
    this.reason,
  });

  final bool allowed;
  final QuotaStatus status;

  /// 被拒时是哪个维度超了：`QuotaScope.global` / `QuotaScope.model`。
  final String? reason;

  bool get isWarning => allowed && status.warning;
}

/// 判定一次请求是否放行。
///
/// 规则：
/// 1. 策略没启用 → 直接放行
/// 2. 模型限额：`该模型已用 + 预估 > 模型上限` → 拒绝
/// 3. 全局限额：`全部已用 + 预估 > 全局上限` → 拒绝
/// 4. 放行但 `已用/上限 >= 告警比例` → 带上 warning
///
/// 注意预估也要算进去：只比「已用」的话，一次超大请求能把额度冲爆。
QuotaDecision evaluateQuota({
  required QuotaPolicy policy,
  required String model,
  required int modelUsedTokens,
  required int globalUsedTokens,
  int estimatedTokens = 0,
}) {
  if (!policy.enabled) {
    return QuotaDecision(
      allowed: true,
      status: QuotaStatus(
        model: model,
        usedTokens: globalUsedTokens,
        limitTokens: 0,
        period: policy.period,
      ),
    );
  }

  final estimate = estimatedTokens < 0 ? 0 : estimatedTokens;
  final modelLimit = policy.modelLimits[model] ?? 0;
  final globalLimit = policy.globalLimitTokens;

  // 没有预估时按「至少还要 1 个 token」算：
  // 已用正好等于上限意味着一点余量都没有，应该拦住，而不是放行后再失败。
  final need = estimate > 0 ? estimate : 1;

  // 先看模型限额：它更严格，报错也更具体。
  if (modelLimit > 0 && modelUsedTokens + need > modelLimit) {
    return QuotaDecision(
      allowed: false,
      reason: QuotaScope.model,
      status: QuotaStatus(
        model: model,
        usedTokens: modelUsedTokens,
        limitTokens: modelLimit,
        exceeded: true,
        warning: true,
        scope: QuotaScope.model,
        period: policy.period,
      ),
    );
  }

  if (globalLimit > 0 && globalUsedTokens + need > globalLimit) {
    return QuotaDecision(
      allowed: false,
      reason: QuotaScope.global,
      status: QuotaStatus(
        model: model,
        usedTokens: globalUsedTokens,
        limitTokens: globalLimit,
        exceeded: true,
        warning: true,
        scope: QuotaScope.global,
        period: policy.period,
      ),
    );
  }

  // 放行，但判断要不要提前提醒。
  final effectiveLimit = modelLimit > 0 ? modelLimit : globalLimit;
  final effectiveUsed = modelLimit > 0 ? modelUsedTokens : globalUsedTokens;
  final scope = modelLimit > 0 ? QuotaScope.model : QuotaScope.global;
  var warning = false;
  if (effectiveLimit > 0) {
    warning = effectiveUsed / effectiveLimit >= policy.warnRatio;
  }

  return QuotaDecision(
    allowed: true,
    status: QuotaStatus(
      model: model,
      usedTokens: effectiveUsed,
      limitTokens: effectiveLimit,
      warning: warning,
      scope: scope,
      period: policy.period,
    ),
  );
}

/// 按当前周期取日期键。
({String? day, String? month}) quotaWindow(QuotaPolicy policy, DateTime now) {
  if (policy.isMonthly) {
    return (day: null, month: UsageClock.monthKey(now));
  }
  return (day: UsageClock.dayKey(now), month: null);
}

/// 额度检查服务：把设置和用量存储接起来。
class QuotaService {
  QuotaService({
    required this.settingsResolver,
    required this.usage,
  });

  /// 每次检查都重新读设置，用户在设置页改完立刻生效。
  final AppSettings Function() settingsResolver;
  final UsageStore usage;

  QuotaPolicy get policy => QuotaPolicy.fromSettings(settingsResolver());

  /// 检查能不能再发一次请求。
  Future<QuotaDecision> check(String model, {int estimatedTokens = 0}) async {
    final current = policy;
    if (!current.enabled) {
      return evaluateQuota(
        policy: current,
        model: model,
        modelUsedTokens: 0,
        globalUsedTokens: 0,
      );
    }

    final window = quotaWindow(current, DateTime.now());
    final global = await usage.totals(day: window.day, month: window.month);
    final modelTotals = await usage.totals(
      day: window.day,
      month: window.month,
      model: model,
    );

    return evaluateQuota(
      policy: current,
      model: model,
      modelUsedTokens: modelTotals.totalTokens,
      globalUsedTokens: global.totalTokens,
      estimatedTokens: estimatedTokens,
    );
  }

  /// 当前周期内所有模型的用量（设置页展示用）。
  Future<UsageTotals> currentPeriodTotals() {
    final window = quotaWindow(policy, DateTime.now());
    return usage.totals(day: window.day, month: window.month);
  }

  /// 当前周期内单个模型的用量。
  Future<UsageTotals> currentModelTotals(String model) {
    final window = quotaWindow(policy, DateTime.now());
    return usage.totals(day: window.day, month: window.month, model: model);
  }
}
