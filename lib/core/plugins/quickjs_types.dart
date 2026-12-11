/// QuickJS 沙箱的公共类型。
///
/// 与平台实现分离：实现分别在 `quickjs_sandbox_io.dart`（桌面/移动，用
/// flutter_js + dart:ffi）与 `quickjs_sandbox_web.dart`（Web，无 JS 引擎）。
/// 这样 `dart:ffi` 不会进入 Web 编译。
library;

import 'dart:convert';

/// 脚本执行结果。
class ScriptResult {
  ScriptResult({
    required this.ok,
    this.value,
    this.error = '',
    this.durationMs = 0,
    this.logs = const <String>[],
  });

  final bool ok;

  /// 已解码的返回值（字符串/数字/Map/List/null）。
  final dynamic value;
  final String error;
  final int durationMs;
  final List<String> logs;

  factory ScriptResult.failure(String error) => ScriptResult(ok: false, error: error);
}

/// 一次挂起的异步宿主调用（由 JS 侧发起）。
class PendingHostCall {
  PendingHostCall({required this.id, required this.method, required this.args});

  final int id;
  final String method;
  final Map<String, dynamic> args;
}

/// 拆开 `callFunction` 返回值外层的 `{__sf_result: ...}` 包装。
///
/// JS 侧统一返回 `JSON.stringify({__sf_result: ...})`，这里把它拆回来。
/// 抽成独立函数是为了能单测：真正跑一遍需要 QuickJS 原生库，
/// 测试环境里通常没有这个 dll。
///
/// 输入有两种形态，都要吃得下：
/// - `Map`：`evaluate` 的 `_normalize` 已经把 JSON 文本解开了；
/// - `String`：`_normalize` 没认出是 JSON，原样留着。
CallUnwrap unwrapCallResult(Object? value) {
  var current = value;
  if (current is String) {
    final trimmed = current.trim();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        current = jsonDecode(trimmed);
      } catch (_) {
        return CallUnwrap.fail('的返回值不是合法 JSON：${_previewText(trimmed)}');
      }
    }
  }
  if (current is Map && current.containsKey('__sf_result')) {
    return CallUnwrap.ok(current['__sf_result']);
  }
  // 没有包装层：老格式的插件自己返回了 JSON 文本，原样交出。
  return CallUnwrap.ok(current);
}

/// [unwrapCallResult] 的结果。`error` 非空表示解析失败。
class CallUnwrap {
  const CallUnwrap.ok(this.value) : error = null;
  const CallUnwrap.fail(this.error) : value = null;

  final Object? value;
  final String? error;

  bool get ok => error == null;
}

/// 错误信息里只放一小段原文，避免把整个响应体糊进提示框。
String _previewText(String text, {int max = 80}) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length <= max ? flat : '${flat.substring(0, max)}…';
}
