/// 自动迭代的触发策略（纯逻辑，不依赖 UI / 网络 / 文件系统）。
///
/// 为什么单独抽出来：自动迭代最容易出错的地方不是「调模型」，而是
/// 「什么时候该调」。每 N 轮、每日上限、正在生成中要跳过——这些条件
/// 一旦和 ChatRuntime 混在一起就只能靠手工点聊天来验证。
/// 抽成纯函数后，判定矩阵可以完整单测。
library;

/// 一天的额度计数器。
///
/// `dayKey` 是 `yyyy-MM-dd` 形式的本地日期。跨天时计数自动归零，
/// 不需要任何定时任务。
class AutoIterationQuota {
  const AutoIterationQuota({this.dayKey = '', this.count = 0});

  final String dayKey;
  final int count;

  /// 若已跨天，返回归零后的新计数（否则返回自身）。
  AutoIterationQuota rollOver(String today) {
    if (dayKey == today) return this;
    return AutoIterationQuota(dayKey: today, count: 0);
  }

  /// 记一次消耗。
  AutoIterationQuota consumed(String today) {
    final rolled = rollOver(today);
    return AutoIterationQuota(dayKey: today, count: rolled.count + 1);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'dayKey': dayKey,
        'count': count,
      };

  factory AutoIterationQuota.fromJson(Map<String, dynamic> json) =>
      AutoIterationQuota(
        dayKey: (json['dayKey'] ?? '').toString(),
        count: (json['count'] as num?)?.toInt() ?? 0,
      );
}

/// 生成本地日期键（`yyyy-MM-dd`）。
String autoIterationDayKey(DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${now.year}-${two(now.month)}-${two(now.day)}';
}

/// 本次为什么没有触发。
enum AutoIterationSkipReason {
  /// 用户没开自动迭代。
  disabled,

  /// 还没攒够 N 轮。
  notEnoughTurns,

  /// 今天的次数用完了。
  dailyLimit,

  /// 正在生成回复或上一次自动迭代还没结束。
  busy,
}

extension AutoIterationSkipLabel on AutoIterationSkipReason {
  String get label {
    switch (this) {
      case AutoIterationSkipReason.disabled:
        return '自动迭代未启用';
      case AutoIterationSkipReason.notEnoughTurns:
        return '对话轮数不足';
      case AutoIterationSkipReason.dailyLimit:
        return '已达今日上限';
      case AutoIterationSkipReason.busy:
        return '正在生成，稍后再说';
    }
  }
}

/// 判定结果。
class AutoIterationDecision {
  const AutoIterationDecision.run()
      : shouldRun = true,
        skipReason = null;

  const AutoIterationDecision.skip(AutoIterationSkipReason reason)
      : shouldRun = false,
        skipReason = reason;

  final bool shouldRun;
  final AutoIterationSkipReason? skipReason;

  String get label => shouldRun ? '触发自动迭代' : (skipReason?.label ?? '跳过');

  @override
  String toString() => 'AutoIterationDecision($label)';
}

/// 自动迭代的判定。
///
/// [turnsSinceLast] 是「距上次自动迭代已经产生的助手消息数」，
/// 由 ChatRuntime 累加、触发后归零。
/// [maxPerDay] 小于等于 0 视为不限制。
AutoIterationDecision decideAutoIteration({
  required bool enabled,
  required int everyTurns,
  required int turnsSinceLast,
  required int maxPerDay,
  required int usedToday,
  bool busy = false,
}) {
  if (!enabled) return const AutoIterationDecision.skip(AutoIterationSkipReason.disabled);
  if (busy) return const AutoIterationDecision.skip(AutoIterationSkipReason.busy);

  final every = everyTurns < 1 ? 1 : everyTurns;
  if (turnsSinceLast < every) {
    return const AutoIterationDecision.skip(AutoIterationSkipReason.notEnoughTurns);
  }
  if (maxPerDay > 0 && usedToday >= maxPerDay) {
    return const AutoIterationDecision.skip(AutoIterationSkipReason.dailyLimit);
  }
  return const AutoIterationDecision.run();
}

/// 自动迭代的默认指令。
///
/// 刻意写得克制：自动迭代是「后台偷偷改角色」，幅度必须小，
/// 否则用户会发现角色莫名其妙变了。
const String kDefaultAutoIterationInstruction =
    '阅读最近的对话，找出角色卡设定里与当前表现不一致、或明显缺失的部分'
    '（例如性格细节、场景补充、对话示例）。只做小幅完善，不要推翻既有设定，'
    '也不要改写角色名与开场白。';
