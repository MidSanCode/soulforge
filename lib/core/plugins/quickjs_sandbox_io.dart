import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';

import 'quickjs_types.dart';

export 'quickjs_types.dart';

/// QuickJS 沙箱。
///
/// ## 调用模型
///
/// JS 不能直接「await」宿主，因为宿主 API 是异步的而 QuickJS 求值是同步的。
/// 这里采用**两阶段泵（two-phase pump）**：
///
/// 1. 插件调用 `soulforge.api.call(method, args)`，同步返回一个 `requestId`，
///    并把请求压入 JS 侧队列；
/// 2. 宿主求值 `__sf_drain()` 取出全部挂起请求（JSON 数组）；
/// 3. 宿主逐个执行（每次都过权限校验）；
/// 4. 宿主求值 `__sf_resolve(id, jsonResult)` 把结果写回；
/// 5. 插件通过 `soulforge.api.onResult(id, cb)` 或轮询 `soulforge.api.result(id)` 取结果。
///
/// 对于**只读**能力，另有 `soulforge.api.readSync(method, args)` 同步通道，
/// 直接从内存缓存返回，无需泵，用起来最自然。
///
/// ## 安全边界
///
/// - 不注入 `fetch` / `XMLHttpRequest` / 文件系统：网络与文件只能走宿主 API；
/// - 每个插件独立运行时，互不可见；
/// - 返回值只接受 JSON 可表达的类型；
/// - 执行计时超过 [timeoutMs] 记为超时并拒绝结果。
class QuickJsSandbox {
  QuickJsSandbox({
    required this.pluginId,
    this.timeoutMs = 2000,
    this.memoryLimitMb = 64,
  });

  final String pluginId;
  final int timeoutMs;
  final int memoryLimitMb;

  JavascriptRuntime? _runtime;
  bool _disposed = false;
  final List<String> _logs = <String>[];

  /// 同步宿主调用处理器：入参 (method, args)，返回可直接 JSON 化的结果。
  ///
  /// 由 [PluginRuntime] 注入，内部做权限校验。
  dynamic Function(String method, Map<String, dynamic> args)? syncHandler;

  /// 平台是否支持 QuickJS（编译期判断）。
  ///
  /// Web 端没有 flutter_js 实现，直接返回 false。
  static bool get platformSupported => !kIsWeb;
  /// 原生库是否真的可加载（运行期探测，结果缓存）。
  ///
  /// 与 [platformSupported] 的区别：`flutter test` 的 VM 环境没有打包
  /// quickjs 原生库，此时平台「支持」但库不可用。UI 应据此给出准确提示，
  /// 测试应据此跳过而不是失败。
  static bool? _availabilityCache;

  static bool get isSupported {
    if (!platformSupported) return false;
    return _availabilityCache ?? false;
  }

  /// 主动探测一次原生库可用性（幂等，结果缓存）。
  static Future<bool> probeAvailability() async {
    if (!platformSupported) {
      _availabilityCache = false;
      return false;
    }
    if (_availabilityCache != null) return _availabilityCache!;
    QuickJsRuntimeHandle? handle;
    try {
      final runtime = getJavascriptRuntime(xhr: false);
      runtime.evaluate('1+1');
      handle = QuickJsRuntimeHandle(runtime);
      _availabilityCache = true;
    } catch (_) {
      _availabilityCache = false;
    } finally {
      handle?.dispose();
    }
    return _availabilityCache!;
  }

  /// 仅测试用：重置探测缓存。
  @visibleForTesting
  static void resetAvailabilityCache() {
    _availabilityCache = null;
  }

  bool get isReady => _runtime != null && !_disposed;

  List<String> get logs => List<String>.unmodifiable(_logs);

  /// 初始化运行时并注入垫片与桥。
  Future<void> init() async {
    if (_disposed) throw StateError('沙箱已销毁');
    if (_runtime != null) return;
    if (!isSupported) {
      throw UnsupportedError('当前平台不支持 QuickJS 插件运行时（Web 端暂不支持）');
    }
    try {
      // xhr: false —— 不注入网络能力，网络必须走宿主 API
      _runtime = getJavascriptRuntime(xhr: false);
    } catch (e) {
      throw StateError('QuickJS 初始化失败: $e');
    }
    _installShims();
    _installBridge();
  }

  void _installShims() {
    const shim = r'''
var __sf_logs = [];
var __sf_pending = [];
var __sf_results = {};
var __sf_nextId = 1;

var console = {
  log: function(){ __sf_logs.push(Array.prototype.slice.call(arguments).join(' ')); },
  info: function(){ __sf_logs.push(Array.prototype.slice.call(arguments).join(' ')); },
  warn: function(){ __sf_logs.push('[warn] ' + Array.prototype.slice.call(arguments).join(' ')); },
  error: function(){ __sf_logs.push('[error] ' + Array.prototype.slice.call(arguments).join(' ')); }
};

function __sf_takeLogs(){
  var out = __sf_logs.slice(0);
  __sf_logs.length = 0;
  return out.join('\n');
}

function __sf_drain(){
  var out = __sf_pending.slice(0);
  __sf_pending.length = 0;
  return JSON.stringify(out);
}

function __sf_resolve(id, jsonResult){
  __sf_results[id] = jsonResult;
  var cb = __sf_callbacks[id];
  if (typeof cb === 'function') {
    delete __sf_callbacks[id];
    try { cb(JSON.parse(jsonResult)); } catch (e) {
      __sf_logs.push('[error] 回调异常: ' + e);
    }
  }
}

var __sf_callbacks = {};

// 工具结果的「槽位」。
//
// 工具的 JS 实现常常要等网络（宿主 API 是异步的），但 callFunction 是同步求值，
// 拿不到将来的值。约定：工具函数先返回 { pending: <key> }，
// 等异步回调回来再 soulforge.tool.resolve(<key>, 结果)，
// 宿主会轮询 __sf_slot_take 直到取到值。
var __sf_slots = {};
var __sf_slotSeq = 1;

function __sf_slot_take(k){
  if (!(k in __sf_slots)) return null;
  var v = __sf_slots[k];
  delete __sf_slots[k];
  return JSON.stringify(v === undefined ? null : v);
}

var soulforge = {
  version: '2.0',
  pluginId: '__PLUGIN_ID__',
  api: {
    // 只读：同步返回，无需泵
    readSync: function(method, args){
      return JSON.parse(__sf_sync(method, JSON.stringify(args || {})));
    },
    // 异步：返回 requestId，结果通过 onResult 取
    call: function(method, args, cb){
      var id = __sf_nextId++;
      __sf_pending.push({ id: id, method: method, args: args || {} });
      if (typeof cb === 'function') __sf_callbacks[id] = cb;
      return id;
    },
    result: function(id){
      if (!(id in __sf_results)) return null;
      var v = __sf_results[id];
      delete __sf_results[id];
      return JSON.parse(v);
    },
    hasResult: function(id){ return id in __sf_results; }
  },
  tool: {
    // 生成一个不重复的槽位名
    slot: function(){ return 'slot_' + (__sf_slotSeq++); },
    // 把异步结果写回槽位
    resolve: function(key, value){ __sf_slots[key] = value; }
  },
  log: function(){ __sf_logs.push(Array.prototype.slice.call(arguments).join(' ')); }
};
''';
    _runtime!.evaluate(shim.replaceAll('__PLUGIN_ID__', pluginId));
  }

  void _installBridge() {
    // 同步桥：JS 调 __sf_sync(method, argsJson) 拿回 JSON 字符串。
    //
    // flutter_js 的 setupBridge 参数类型是 `void Function(dynamic)`，
    // 但底层实际把返回值当动态值使用。为了让桥能真正返回结果，
    // 这里用 dynamic 类型擦除绕过静态检查（库本身就是这么用的）。
    dynamic bridgeHandler(dynamic args) {
      try {
        final list = args is List ? args : <dynamic>[args];
        final method = list.isNotEmpty ? list[0].toString() : '';
        final argsJson = list.length > 1 ? list[1].toString() : '{}';
        Map<String, dynamic> parsed = <String, dynamic>{};
        try {
          final decoded = jsonDecode(argsJson);
          if (decoded is Map) parsed = Map<String, dynamic>.from(decoded);
        } catch (_) {}
        final handler = syncHandler;
        if (handler == null) {
          return jsonEncode(<String, dynamic>{'ok': false, 'error': 'bridge_not_ready'});
        }
        final result = handler(method, parsed);
        return jsonEncode(<String, dynamic>{'ok': true, 'data': result});
      } catch (e) {
        return jsonEncode(<String, dynamic>{'ok': false, 'error': e.toString()});
      }
    }

    try {
      _runtime!.setupBridge('__sf_sync', bridgeHandler as dynamic);
    } catch (_) {
      // 某些平台不支持 setupBridge；此时插件只能使用无宿主能力的功能
    }
  }

  /// 执行一段脚本。
  Future<ScriptResult> evaluate(String code, {String? sourceName}) async {
    if (!isReady) await init();
    final stopwatch = Stopwatch()..start();
    try {
      final result = _runtime!.evaluate(code, sourceUrl: sourceName ?? 'plugin:$pluginId');
      stopwatch.stop();
      _collectLogs();

      if (result.isError) {
        return ScriptResult(
          ok: false,
          error: result.stringResult,
          durationMs: stopwatch.elapsedMilliseconds,
          logs: List<String>.from(_logs),
        );
      }

      if (stopwatch.elapsedMilliseconds > timeoutMs) {
        return ScriptResult(
          ok: false,
          error: '脚本执行超时（${stopwatch.elapsedMilliseconds}ms > ${timeoutMs}ms）',
          durationMs: stopwatch.elapsedMilliseconds,
          logs: List<String>.from(_logs),
        );
      }

      return ScriptResult(
        ok: true,
        value: _normalize(result.stringResult),
        durationMs: stopwatch.elapsedMilliseconds,
        logs: List<String>.from(_logs),
      );
    } catch (e) {
      stopwatch.stop();
      return ScriptResult(
        ok: false,
        error: e.toString(),
        durationMs: stopwatch.elapsedMilliseconds,
        logs: List<String>.from(_logs),
      );
    }
  }

  /// 调用 JS 函数，参数与返回值都走 JSON。
  ///
  /// [args] 是 `Object?` 而不是 `Map`：斜杠命令的处理函数按惯例收一个
  /// **字符串**（`function command_search(q)`），工具的处理函数收一个
  /// **对象**（`function tool_web_search(args)`）。以前只允许 Map，
  /// 命令那边就只能拿到 `{args: "..."}`，插件里写 `args.trim()` 直接崩。
  Future<ScriptResult> callFunction(
    String functionName, [
    Object? args = const <String, dynamic>{},
  ]) async {
    final jsonArgs = jsonEncode(args);
    final code = '''
(function(){
  if (typeof $functionName !== 'function') {
    throw new Error('函数 $functionName 未定义');
  }
  var __r = $functionName($jsonArgs);
  if (__r === undefined) return 'null';
  return JSON.stringify(__r);
})()
''';
    final result = await evaluate(code, sourceName: 'plugin:$pluginId#$functionName');
    if (!result.ok) return result;
    final text = result.value?.toString() ?? 'null';
    if (text == 'null') {
      return ScriptResult(ok: true, value: null, durationMs: result.durationMs, logs: result.logs);
    }
    try {
      return ScriptResult(
        ok: true,
        value: jsonDecode(text),
        durationMs: result.durationMs,
        logs: result.logs,
      );
    } catch (e) {
      return ScriptResult(
        ok: false,
        error: '函数返回不可序列化: $e',
        durationMs: result.durationMs,
        logs: result.logs,
      );
    }
  }

  /// 取出 JS 侧挂起的宿主调用。
  Future<List<PendingHostCall>> drain() async {
    if (!isReady) return <PendingHostCall>[];
    final result = await evaluate('__sf_drain()');
    if (!result.ok) return <PendingHostCall>[];
    final raw = result.value?.toString() ?? '[]';
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <PendingHostCall>[];
      final calls = <PendingHostCall>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final args = map['args'] is Map
            ? Map<String, dynamic>.from(map['args'] as Map)
            : <String, dynamic>{};
        calls.add(PendingHostCall(
          id: (map['id'] as num?)?.toInt() ?? 0,
          method: (map['method'] ?? '').toString(),
          args: args,
        ));
      }
      return calls;
    } catch (_) {
      return <PendingHostCall>[];
    }
  }

  /// 取出工具异步结果的槽位。
  ///
  /// 返回 null 表示槽位还没被填（插件还在等网络）。
  Future<dynamic> takeSlot(String key) async {
    if (!isReady) return null;
    final result = await evaluate('__sf_slot_take(${_jsStringLiteral(key)})');
    if (!result.ok) return null;
    return result.value;
  }

  /// 把异步宿主调用的结果写回 JS。
  Future<void> resolve(int id, dynamic value) async {
    if (!isReady) return;
    String json;
    try {
      json = jsonEncode(value);
    } catch (_) {
      json = jsonEncode(<String, dynamic>{'error': 'result_not_serializable'});
    }
    await evaluate('__sf_resolve($id, ${_jsStringLiteral(json)})');
  }

  static String _jsStringLiteral(String s) {
    final escaped = s
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r');
    return "'$escaped'";
  }

  void _collectLogs() {
    final runtime = _runtime;
    if (runtime == null) return;
    try {
      final logs = runtime.evaluate('__sf_takeLogs()');
      if (!logs.isError) {
        final text = logs.stringResult;
        if (text.isNotEmpty && text != 'null') {
          _logs.addAll(text.split('\n'));
          // 限制日志长度，避免内存增长
          if (_logs.length > 500) {
            _logs.removeRange(0, _logs.length - 500);
          }
        }
      }
    } catch (_) {}
  }

  dynamic _normalize(String raw) {
    if (raw == 'undefined' || raw == 'null') return null;
    final trimmed = raw.trim();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        return jsonDecode(trimmed);
      } catch (_) {
        return raw;
      }
    }
    if (trimmed == 'true') return true;
    if (trimmed == 'false') return false;
    final n = num.tryParse(trimmed);
    if (n != null) return n;
    // 去掉 QuickJS 对字符串结果的引号包裹
    if (trimmed.length >= 2 && trimmed.startsWith('"') && trimmed.endsWith('"')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is String) return decoded;
      } catch (_) {}
    }
    return raw;
  }

  void dispose() {
    _disposed = true;
    try {
      _runtime?.dispose();
    } catch (_) {}
    _runtime = null;
  }
}

/// 用于探测可用性的临时运行时包装。
class QuickJsRuntimeHandle {
  QuickJsRuntimeHandle(this._runtime);
  final JavascriptRuntime _runtime;

  void dispose() {
    try {
      _runtime.dispose();
    } catch (_) {}
  }
}
