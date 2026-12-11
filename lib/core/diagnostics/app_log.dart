import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../api/backend_adapter.dart';

/// 日志级别。
enum LogLevel {
  /// 常规流程（切换模式、压缩上下文之类）。
  info,

  /// 有异常但流程继续（回退到本地模板、插件报错被吞）。
  warn,

  /// 真失败：请求没发出去、模型没回话。
  error,
}

extension LogLevelInfo on LogLevel {
  String get label => switch (this) {
        LogLevel.info => '信息',
        LogLevel.warn => '警告',
        LogLevel.error => '错误',
      };
}

/// 一条日志。
class LogEntry {
  LogEntry({
    required this.ts,
    required this.level,
    required this.source,
    required this.message,
    this.code = '',
    this.detail = '',
  });

  final int ts;
  final LogLevel level;

  /// 来源，例如 `chat` / `api` / `image` / `plugin`。
  final String source;

  /// 给人看的一句话。
  final String message;

  /// 附加的错误码，例如 `HTTP 401`。没有就空串。
  final String code;

  /// 原始信息（响应体、堆栈等），默认折叠。
  final String detail;

  String get timeText => DateFormat('MM-dd HH:mm:ss').format(
        DateTime.fromMillisecondsSinceEpoch(ts),
      );

  /// 复制到剪贴板时用的一行。
  String toLine() {
    final buffer = StringBuffer('$timeText [${level.label}] $source: $message');
    if (code.isNotEmpty) buffer.write(' ($code)');
    if (detail.isNotEmpty) buffer.write('\n  $detail');
    return buffer.toString();
  }
}

/// 运行日志（内存环形缓冲）。
///
/// 为什么不落盘：这些日志的用途是「刚才那次失败到底怎么回事」，
/// 关掉应用就没意义了；落盘还要处理 Web 端存储、清理策略、隐私问题
/// （日志里有提示词片段）。真需要长期留存的，用户自己点「复制」。
class AppLog {
  AppLog._();

  static final AppLog instance = AppLog._();

  /// 最多留多少条。再多也没人翻，还占内存。
  static const int maxEntries = 400;

  final List<LogEntry> _entries = <LogEntry>[];

  /// 有新日志时自增，界面用它判断要不要重建。
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 按时间正序（旧的在前）。
  List<LogEntry> get entries => List<LogEntry>.unmodifiable(_entries);

  int get errorCount => _entries.where((e) => e.level == LogLevel.error).length;

  void add(LogEntry entry) {
    _entries.add(entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    revision.value++;
  }

  void info(String source, String message, {String detail = '', String code = ''}) =>
      add(LogEntry(
        ts: DateTime.now().millisecondsSinceEpoch,
        level: LogLevel.info,
        source: source,
        message: message,
        detail: detail,
        code: code,
      ));

  void warn(String source, String message, {String detail = '', String code = ''}) =>
      add(LogEntry(
        ts: DateTime.now().millisecondsSinceEpoch,
        level: LogLevel.warn,
        source: source,
        message: message,
        detail: detail,
        code: code,
      ));

  void error(String source, String message, {String detail = '', String code = ''}) =>
      add(LogEntry(
        ts: DateTime.now().millisecondsSinceEpoch,
        level: LogLevel.error,
        source: source,
        message: message,
        detail: detail,
        code: code,
      ));

  /// 记一条异常，返回翻译结果，方便调用方直接拿去显示。
  ///
  /// 参数不能叫 `error`：会把这个类自己的 `error()` 方法遮住，
  /// 变成「表达式不是函数」的编译错误。
  ApiErrorInfo logError(String source, Object err) {
    final info = describeApiError(err);
    error(
      source,
      info.message,
      code: info.code,
      detail: info.detail.isEmpty ? err.toString() : info.detail,
    );
    return info;
  }

  void clear() {
    _entries.clear();
    revision.value++;
  }

  /// 全部日志拼成一段文本（复制用）。
  String dump() => _entries.map((e) => e.toLine()).join('\n');
}

/// 一次错误翻译的结果。
class ApiErrorInfo {
  const ApiErrorInfo({
    required this.message,
    this.code = '',
    this.detail = '',
    this.hint = '',
  });

  /// 通俗的一句话，已经带上错误码，可直接显示。
  final String message;

  /// `HTTP 401` 这样的码；网络层错误为空。
  final String code;

  /// 上游原文（响应体 / 异常字符串）。
  final String detail;

  /// 建议用户怎么做。
  final String hint;

  /// 带建议的完整文案。
  String get fullMessage => hint.isEmpty ? message : '$message\n$hint';
}

/// 把上游错误翻译成人话。
///
/// 原则：**先告诉用户「哪里出了问题、该去改什么」，再把 HTTP 码缀在后面**。
/// 直接甩 `BackendException [401]: invalid api key` 用户只能来问我们。
ApiErrorInfo describeApiError(Object error) {
  if (error is BackendException) {
    final status = error.statusCode;
    final raw = error.body?.trim() ?? '';
    // 没有响应体时退到 `toString()`：它带着 `[403]` 这样的状态码，
    // 排查时比光有一句 message 有用得多。
    final detail = raw.isNotEmpty ? raw : error.toString();
    if (status == null) {
      // 适配器会把 SocketException / 握手失败之类的底层异常包成
      // `BackendException(msg)`（见 LlmClient.stream 的 handleError），
      // 所以「没有状态码」不等于「不是网络问题」，这里还得再判一次。
      if (_looksLikeCorsError('${error.message} $detail')) {
        return _corsInfo(detail);
      }
      if (_looksLikeNetworkError('${error.message} $detail')) {
        return ApiErrorInfo(
          message: '连不上服务器（网络不通或被拦了）',
          code: '网络',
          detail: detail,
          hint: '检查网络 / 代理，以及设置里的 Base URL 是否写对。',
        );
      }
      return ApiErrorInfo(
        message: _humanize(error.message),
        detail: detail,
      );
    }
    final base = _statusText(status);
    return ApiErrorInfo(
      message: '$base（HTTP $status）',
      code: 'HTTP $status',
      detail: detail,
      hint: _statusHint(status),
    );
  }

  final text = error.toString();

  if (error is TimeoutException || text.contains('TimeoutException')) {
    return ApiErrorInfo(
      message: '请求超时：模型太久没有响应（等待超过设置里的超时时间）',
      code: '超时',
      detail: text,
      hint: '换个更快的模型，或到设置里把「请求超时」调大。',
    );
  }

  if (_looksLikeCorsError(text)) {
    return _corsInfo(text);
  }

  if (_looksLikeNetworkError(text)) {
    return ApiErrorInfo(
      message: '连不上服务器（网络不通或被拦了）',
      code: '网络',
      detail: text,
      hint: '检查网络 / 代理，以及设置里的 Base URL 是否写对。',
    );
  }

  return ApiErrorInfo(message: _humanize(text), detail: text);
}

/// 状态码 → 人话。
String _statusText(int status) {
  switch (status) {
    case 400:
      return '请求被服务端拒绝：多半是模型名不对，或这个模型不支持当前的参数';
    case 401:
      return 'API Key 不对或已失效';
    case 402:
      return '账户余额不足，充完再试';
    case 403:
      return '没有权限：这个 Key 不能访问该模型，或地区受限';
    case 404:
      return '接口或模型不存在：检查 Base URL 和模型名';
    case 408:
      return '服务端等待超时';
    case 413:
      return '上下文太长，超过模型上限';
    case 422:
      return '参数不合法，服务端不接受这次请求';
    case 429:
      return '请求太频繁，或今日额度已经用尽';
    case 500:
      return '服务端内部出错';
    case 502:
    case 503:
    case 504:
      return '服务暂时不可用（上游在维护或过载）';
    default:
      if (status >= 500) return '服务端出错';
      if (status >= 400) return '请求被拒绝';
      return '服务端返回了异常状态';
  }
}

String _statusHint(int status) {
  switch (status) {
    case 401:
    case 403:
      return '到 设置 → API 连接 里重新填 Key。';
    case 404:
      return '确认 Base URL 以 /v1 结尾，模型名和提供方写的一致。';
    case 413:
      return '用菜单里的「压缩上下文」把历史收一收。';
    case 429:
      return '等一会儿再发，或者换一个 Key / 模型。';
    default:
      if (status >= 500) return '这是对方服务的问题，过几分钟重试通常就好。';
      return '';
  }
}

/// 浏览器跨域拦截。
///
/// Web 端被 CORS 挡住时，`http` 包只会抛 `ClientException: XMLHttpRequest
/// error.`——没有状态码、没有响应体，用户完全看不出发生了什么，还以为
/// 是 Key 填错了。这类错误必须单独认出来，否则一律被归到「网络不通」，
/// 而改网络是没用的。
bool _looksLikeCorsError(String text) {
  const markers = <String>[
    'XMLHttpRequest error',
    'Failed to fetch',
    'CORS',
    'cross-origin',
    'blocked by the browser',
  ];
  for (final m in markers) {
    if (text.contains(m)) return true;
  }
  return false;
}

ApiErrorInfo _corsInfo(String detail) => ApiErrorInfo(
      message: '浏览器拦下了这个请求（跨域 / CORS）',
      code: 'CORS',
      detail: detail,
      hint: '到 设置 → API 连接 → CORS 代理 里填一个转发地址；'
          '桌面端和手机端没有这个限制。',
    );

bool _looksLikeNetworkError(String text) {
  const markers = <String>[
    'SocketException',
    'ClientException',
    'Failed host lookup',
    'Connection refused',
    'Connection reset',
    'Network is unreachable',
    'XMLHttpRequest error',
    'HandshakeException',
    'CERTIFICATE_VERIFY_FAILED',
  ];
  for (final m in markers) {
    if (text.contains(m)) return true;
  }
  return false;
}

/// 去掉异常类的壳子，只留人话部分。
String _humanize(String text) {
  var out = text.trim();
  for (final prefix in <String>['BackendException: ', 'Exception: ', 'Error: ']) {
    if (out.startsWith(prefix)) {
      out = out.substring(prefix.length);
    }
  }
  if (out.isEmpty) out = '未知错误';
  if (out.length > 300) out = '${out.substring(0, 300)}…';
  return out;
}
