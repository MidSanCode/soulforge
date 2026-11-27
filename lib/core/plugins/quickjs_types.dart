/// QuickJS 沙箱的公共类型。
///
/// 与平台实现分离：实现分别在 `quickjs_sandbox_io.dart`（桌面/移动，用
/// flutter_js + dart:ffi）与 `quickjs_sandbox_web.dart`（Web，无 JS 引擎）。
/// 这样 `dart:ffi` 不会进入 Web 编译。
library;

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
