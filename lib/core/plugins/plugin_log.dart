import 'package:intl/intl.dart';

/// 插件日志级别。
///
/// 为什么插件要自己一套而不是直接用 `AppLog`：插件日志是**按插件隔离**的
/// （用户点「日志」按钮只想看这一个插件说了什么），而 `AppLog` 是全应用
/// 混合的时间线。两者用途不同，但最终都汇到「运行日志」面板里。
enum PluginLogLevel {
  /// 调试细节：参数、槽位号、返回值预览。
  debug,

  /// 正常流程：加载完成、注册了几个工具。
  info,

  /// 有异常但流程继续：解析失败退回兜底、某次调用被拒绝。
  warn,

  /// 真失败：脚本报错、宿主调用抛异常、工具超时。
  error,
}

extension PluginLogLevelInfo on PluginLogLevel {
  String get label => switch (this) {
        PluginLogLevel.debug => '调试',
        PluginLogLevel.info => '信息',
        PluginLogLevel.warn => '警告',
        PluginLogLevel.error => '错误',
      };

  /// 沙箱 `console.*` 与内部错误串里用的短标记。
  String get tag => switch (this) {
        PluginLogLevel.debug => 'debug',
        PluginLogLevel.info => 'info',
        PluginLogLevel.warn => 'warn',
        PluginLogLevel.error => 'error',
      };

  /// 从字符串解析级别。认不出来的一律当 info。
  static PluginLogLevel parse(String? raw) {
    final t = (raw ?? '').trim().toLowerCase();
    if (t.contains('error') || t.contains('错误')) return PluginLogLevel.error;
    if (t.contains('warn') || t.contains('警告')) return PluginLogLevel.warn;
    if (t.contains('debug') || t.contains('调试')) return PluginLogLevel.debug;
    return PluginLogLevel.info;
  }
}

/// 一条插件日志。
///
/// 刻意做成不可变值对象：日志会被 UI 反复筛选、复制，改字段容易出诡异的
/// 「同一条日志内容变了」的 bug。
class PluginLogEntry {
  const PluginLogEntry({
    required this.ts,
    required this.level,
    required this.message,
    this.detail = '',
  });

  final int ts;
  final PluginLogLevel level;
  final String message;

  /// 原始信息（异常堆栈、返回值片段）。默认折叠，复制时带上。
  final String detail;

  String get timeText =>
      DateFormat('HH:mm:ss').format(DateTime.fromMillisecondsSinceEpoch(ts));

  /// 单行文本：`12:03:44 [错误] 工具执行超时`。
  String toLine() {
    final buffer = StringBuffer('$timeText [${level.label}] $message');
    if (detail.isNotEmpty) buffer.write('\n    $detail');
    return buffer.toString();
  }
}

/// 一个插件的日志环形缓冲。
///
/// 上限存在的意义和 `AppLog` 一样：插件里一个 `while` 循环打日志就能把
/// 内存吃光，而日志本身几乎没人看完整份。
class PluginLogBuffer {
  PluginLogBuffer({this.maxEntries = 500});

  final int maxEntries;

  final List<PluginLogEntry> _entries = <PluginLogEntry>[];

  /// 按时间正序（旧的在前）。
  List<PluginLogEntry> get entries => List<PluginLogEntry>.unmodifiable(_entries);

  bool get isEmpty => _entries.isEmpty;

  int get length => _entries.length;

  /// 纯文本视图，给「复制全部」和老的 `logs` 接口用。
  List<String> get lines => _entries.map((e) => e.toLine()).toList(growable: false);

  void add(PluginLogLevel level, String message, {String detail = ''}) {
    final text = message.trim();
    if (text.isEmpty && detail.trim().isEmpty) return;
    _entries.add(PluginLogEntry(
      ts: DateTime.now().millisecondsSinceEpoch,
      level: level,
      message: text.isEmpty ? detail.trim() : text,
      detail: text.isEmpty ? '' : detail,
    ));
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
  }

  void debug(String message, {String detail = ''}) =>
      add(PluginLogLevel.debug, message, detail: detail);

  void info(String message, {String detail = ''}) =>
      add(PluginLogLevel.info, message, detail: detail);

  void warn(String message, {String detail = ''}) =>
      add(PluginLogLevel.warn, message, detail: detail);

  void error(String message, {String detail = ''}) =>
      add(PluginLogLevel.error, message, detail: detail);

  void clear() => _entries.clear();
}

/// 把异常压成一行可读文本。
///
/// 日志里直接 `$e` 有时是 `Instance of 'X'`，看不出任何东西；带上类型名
/// 至少能知道是哪一类错。
String describePluginError(Object error) {
  final text = error.toString().trim();
  if (text.isEmpty) return error.runtimeType.toString();
  if (text.startsWith('Instance of')) return '${error.runtimeType}: $text';
  return text;
}
