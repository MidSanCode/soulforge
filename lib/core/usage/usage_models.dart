/// 一条用量记录：一次模型调用的成本快照。
///
/// 为什么单独记一条而不是累加到一个计数器里：累加会丢掉「哪个模型花得多」
/// 「今天是不是异常飙升」这类信息，而排查额度失控恰恰需要这些。
class UsageRecord {
  const UsageRecord({
    required this.ts,
    required this.day,
    required this.month,
    this.provider = '',
    this.model = '',
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.totalTokens = 0,
    this.costMicros = 0,
    this.durationMs = 0,
    this.kind = UsageKind.chat,
    this.ok = true,
  });

  /// 毫秒时间戳。
  final int ts;

  /// 本地日期 `yyyy-MM-dd`，用于按天聚合。
  final String day;

  /// 本地月份 `yyyy-MM`，用于按月聚合。
  final String month;

  final String provider;
  final String model;
  final int promptTokens;
  final int completionTokens;
  final int totalTokens;

  /// 费用，单位「微美元」（1e-6 美元）。用整数避免浮点累积误差。
  final int costMicros;

  final int durationMs;
  final String kind;
  final bool ok;

  double get costUsd => costMicros / 1000000;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ts': ts,
        'day': day,
        'month': month,
        'provider': provider,
        'model': model,
        'promptTokens': promptTokens,
        'completionTokens': completionTokens,
        'totalTokens': totalTokens,
        'costMicros': costMicros,
        'durationMs': durationMs,
        'kind': kind,
        'ok': ok,
      };

  factory UsageRecord.fromJson(Map<String, dynamic> json) => UsageRecord(
        ts: (json['ts'] as num?)?.toInt() ?? 0,
        day: (json['day'] ?? '').toString(),
        month: (json['month'] ?? '').toString(),
        provider: (json['provider'] ?? '').toString(),
        model: (json['model'] ?? '').toString(),
        promptTokens: (json['promptTokens'] as num?)?.toInt() ?? 0,
        completionTokens: (json['completionTokens'] as num?)?.toInt() ?? 0,
        totalTokens: (json['totalTokens'] as num?)?.toInt() ?? 0,
        costMicros: (json['costMicros'] as num?)?.toInt() ?? 0,
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        kind: (json['kind'] ?? UsageKind.chat).toString(),
        ok: json['ok'] != false,
      );
}

/// 调用类型。
class UsageKind {
  const UsageKind._();

  static const String chat = 'chat';
  static const String iteration = 'iteration';
  static const String image = 'image';
  static const String tts = 'tts';

  static const List<String> all = <String>[chat, iteration, image, tts];

  /// 中文名（不依赖 Flutter，测试和日志用）。
  static String label(String kind) {
    switch (kind) {
      case iteration:
        return '自迭代';
      case image:
        return '生图';
      case tts:
        return '语音';
      default:
        return '对话';
    }
  }

  /// 翻译 key，界面用这个。
  static String labelKey(String kind) {
    switch (kind) {
      case iteration:
        return 'usage.kind.iteration';
      case image:
        return 'usage.kind.image';
      case tts:
        return 'usage.kind.tts';
      default:
        return 'usage.kind.chat';
    }
  }
}

/// 汇总值。
class UsageTotals {
  const UsageTotals({
    this.requests = 0,
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.totalTokens = 0,
    this.costMicros = 0,
  });

  final int requests;
  final int promptTokens;
  final int completionTokens;
  final int totalTokens;
  final int costMicros;

  double get costUsd => costMicros / 1000000;

  static const UsageTotals empty = UsageTotals();
}

/// 某一天的汇总（趋势图用）。
class UsageDaily {
  const UsageDaily({
    required this.day,
    this.totalTokens = 0,
    this.costMicros = 0,
    this.requests = 0,
  });

  final String day;
  final int totalTokens;
  final int costMicros;
  final int requests;

  double get costUsd => costMicros / 1000000;
}

/// 某个模型的汇总。
class UsageByModel {
  const UsageByModel({
    required this.model,
    this.totalTokens = 0,
    this.costMicros = 0,
    this.requests = 0,
  });

  final String model;
  final int totalTokens;
  final int costMicros;
  final int requests;

  double get costUsd => costMicros / 1000000;
}

/// 把毫秒时间戳格式化成 `yyyy-MM-dd` / `yyyy-MM`（本地时区）。
class UsageClock {
  const UsageClock._();

  static String dayKey(DateTime time) {
    final local = time.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  static String monthKey(DateTime time) {
    final local = time.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}';
  }
}

/// 把 token 数格式化成好读的形式：`1.2K` / `3.4M`。
String formatTokenCount(int value) {
  if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
  if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
  return '$value';
}

/// 把微美元格式化成美元字符串；没配单价（0）时返回「—」。
String formatCostUsd(int micros) {
  if (micros <= 0) return '—';
  final usd = micros / 1000000;
  if (usd < 0.01) return '\$${usd.toStringAsFixed(4)}';
  if (usd < 1) return '\$${usd.toStringAsFixed(3)}';
  return '\$${usd.toStringAsFixed(2)}';
}
