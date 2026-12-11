import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';

import 'plugin_log.dart';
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
  final PluginLogBuffer _log = PluginLogBuffer();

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

  /// 探测失败的原因。`isSupported` 只有 bool，说不出「为什么」；
  /// 排查时这句比一个 false 有用得多。
  static String _availabilityError = '';

  static String get availabilityError => _availabilityError;

  static bool get isSupported {
    if (!platformSupported) return false;
    return _availabilityCache ?? false;
  }

  /// 主动探测一次原生库可用性（幂等，结果缓存）。
  ///
  /// 失败时不吞异常细节：`flutter_js` 在 dll 缺失时抛的是
  /// `ArgumentError: Invalid argument(s): Failed to load dynamic library ...`，
  /// 把原文留下来，用户点「日志」才能看到到底缺哪个文件。
  static Future<bool> probeAvailability() async {
    if (!platformSupported) {
      _availabilityCache = false;
      _availabilityError = '当前平台不支持（Web 端无 dart:ffi）';
      return false;
    }
    if (_availabilityCache != null) return _availabilityCache!;
    QuickJsRuntimeHandle? handle;
    try {
      final runtime = getJavascriptRuntime(xhr: false);
      runtime.evaluate('1+1');
      handle = QuickJsRuntimeHandle(runtime);
      _availabilityCache = true;
      _availabilityError = '';
    } catch (e) {
      _availabilityCache = false;
      _availabilityError = e.toString();
    } finally {
      handle?.dispose();
    }
    return _availabilityCache!;
  }

  /// 仅测试用：重置探测缓存。
  @visibleForTesting
  static void resetAvailabilityCache() {
    _availabilityCache = null;
    _availabilityError = '';
  }

  bool get isReady => _runtime != null && !_disposed;

  List<String> get logs => _log.lines;

  /// 结构化日志（UI 用来分级筛选）。
  List<PluginLogEntry> get logEntries => _log.entries;

  /// 直接写一条日志。宿主用它把「宿主侧的失败」也记到插件的账上。
  void log(PluginLogLevel level, String message, {String detail = ''}) =>
      _log.add(level, message, detail: detail);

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
      _log.error('QuickJS 初始化失败', detail: describePluginError(e));
      throw StateError('QuickJS 初始化失败: $e');
    }
    _installShims();
    _installBridge();
    _log.info('沙箱已就绪（超时 ${timeoutMs}ms）');
  }

  void _installShims() {
    const shim = r'''
var __sf_logs = [];
var __sf_pending = [];
var __sf_results = {};
var __sf_nextId = 1;

var console = {
  log: function(){ __sf_pushLog('info', arguments); },
  info: function(){ __sf_pushLog('info', arguments); },
  warn: function(){ __sf_pushLog('warn', arguments); },
  error: function(){ __sf_pushLog('error', arguments); },
  debug: function(){ __sf_pushLog('debug', arguments); }
};

// 日志按「结构化条目」收集，不是拼成一整段文本。
// 以前 takeLogs() 用 '\n' 把所有输出 join 起来，插件打一条多行日志
// （异常堆栈、格式化 JSON）就会被拆成好几条，级别也丢了。
function __sf_pushLog(level, args){
  var parts = [];
  for (var i = 0; i < args.length; i++) {
    var v = args[i];
    if (typeof v === 'string') { parts.push(v); continue; }
    try { parts.push(JSON.stringify(v)); } catch (e) { parts.push('' + v); }
  }
  __sf_logs.push({ level: level, text: parts.join(' ') });
  // 插件死循环打日志时别把内存吃光
  if (__sf_logs.length > 1000) __sf_logs.splice(0, __sf_logs.length - 1000);
}

function __sf_takeLogs(){
  var out = __sf_logs.slice(0);
  __sf_logs.length = 0;
  try { return JSON.stringify(out); } catch (e) { return '[]'; }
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
        } catch (e) {
          _log.warn(
            '同步调用 $method 的参数不是合法 JSON',
            detail: '${describePluginError(e)}\n原文：$argsJson',
          );
        }
        final handler = syncHandler;
        if (handler == null) {
          _log.warn('同步调用 $method 被拒：宿主桥还没接上');
          return jsonEncode(<String, dynamic>{'ok': false, 'error': 'bridge_not_ready'});
        }
        final result = handler(method, parsed);
        return jsonEncode(<String, dynamic>{'ok': true, 'data': result});
      } catch (e) {
        // 桥里的异常会以字符串形式回到 JS，插件里常常 catch 一下就算了；
        // 不记到宿主日志里就彻底消失了。
        final text = describePluginError(e);
        _log.error('同步调用失败', detail: text);
        return jsonEncode(<String, dynamic>{'ok': false, 'error': text});
      }
    }

    try {
      _runtime!.setupBridge('__sf_sync', bridgeHandler as dynamic);
    } catch (e) {
      // 某些平台不支持 setupBridge；此时插件只能使用无宿主能力的功能。
      // 这个失败必须说出来：否则插件里 readSync 永远返回空，看起来像
      // 「插件逻辑写错了」。
      _log.warn(
        '同步桥注册失败，插件将无法使用 readSync',
        detail: describePluginError(e),
      );
    }
  }

  /// 执行一段脚本。
  Future<ScriptResult> evaluate(String code, {String? sourceName}) async {
    if (!isReady) await init();
    final where = sourceName ?? 'plugin:$pluginId';
    final stopwatch = Stopwatch()..start();
    try {
      final result = _runtime!.evaluate(code, sourceUrl: where);
      stopwatch.stop();
      _collectLogs();

      if (result.isError) {
        // 脚本报错是插件开发里最常见的失败，必须留痕：以前这里只把
        // 错误塞进返回值，日志里一个字都没有，用户点「日志」只能看到空白。
        _log.error('脚本执行失败：$where', detail: result.stringResult);
        return ScriptResult(
          ok: false,
          error: result.stringResult,
          durationMs: stopwatch.elapsedMilliseconds,
          logs: logs,
        );
      }

      if (stopwatch.elapsedMilliseconds > timeoutMs) {
        final msg = '脚本执行超时（${stopwatch.elapsedMilliseconds}ms > ${timeoutMs}ms）';
        _log.error(msg, detail: where);
        return ScriptResult(
          ok: false,
          error: msg,
          durationMs: stopwatch.elapsedMilliseconds,
          logs: logs,
        );
      }

      return ScriptResult(
        ok: true,
        value: _normalize(result.stringResult),
        durationMs: stopwatch.elapsedMilliseconds,
        logs: logs,
      );
    } catch (e) {
      stopwatch.stop();
      final text = describePluginError(e);
      _log.error('脚本执行抛异常：$where', detail: text);
      return ScriptResult(
        ok: false,
        error: text,
        durationMs: stopwatch.elapsedMilliseconds,
        logs: logs,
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
    // 结果统一包一层 `{__sf_result: ...}` 再 stringify。
    //
    // 不包的话「返回字符串」和「返回对象」在 Dart 侧长得不一样：
    // `evaluate()` 的 `_normalize` 会把 `{"a":1}` 直接解成 Map，而
    // `"一段文本"` 会被解成裸 String。以前这里不管拿到什么都再做一次
    // `jsonDecode(value.toString())`——Map 的 toString() 是 `{a: 1}` 这种
    // 非 JSON 文本，于是 /search 这类「返回一段话」的命令全报
    // 「函数返回不可序列化」。包一层之后外层永远是对象，
    // 里面装的是什么类型都不影响解析。
    final code = '''
(function(){
  if (typeof $functionName !== 'function') {
    throw new Error('函数 $functionName 未定义');
  }
  var __r = $functionName($jsonArgs);
  if (typeof __r === 'function') {
    throw new Error('函数 $functionName 返回了函数，宿主无法接收');
  }
  var __w;
  try {
    __w = JSON.stringify({ __sf_result: __r === undefined ? null : __r });
  } catch (e) {
    throw new Error('函数 $functionName 的返回值无法转成 JSON（可能含循环引用）: ' + e);
  }
  return __w;
})()
''';
    final result = await evaluate(code, sourceName: 'plugin:$pluginId#$functionName');
    if (!result.ok) return result;

    final unwrapped = unwrapCallResult(result.value);
    if (!unwrapped.ok) {
      // 解包失败说明 JS 侧交出来的不是我们约定的包装对象。把拿到的原文
      // 记进日志——以前这里只返回一句错误，用户完全看不到到底拿到了什么。
      final preview = _previewOf(result.value);
      _log.error(
        '函数 $functionName 的返回值无法解包',
        detail: '${unwrapped.error}\n原文：$preview',
      );
      return ScriptResult(
        ok: false,
        error: '插件 $functionName ${unwrapped.error}',
        durationMs: result.durationMs,
        logs: result.logs,
      );
    }
    return ScriptResult(
      ok: true,
      value: unwrapped.value,
      durationMs: result.durationMs,
      logs: result.logs,
    );
  }

  /// 日志里放原文预览：太长就截断，避免把整个响应体糊进去。
  static String _previewOf(Object? value) {
    if (value == null) return 'null';
    final text = value.toString();
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return flat.length <= 300 ? flat : '${flat.substring(0, 300)}…';
  }

  /// 取出 JS 侧挂起的宿主调用。
  Future<List<PendingHostCall>> drain() async {
    if (!isReady) return <PendingHostCall>[];
    final result = await evaluate('__sf_drain()');
    if (!result.ok) return <PendingHostCall>[];

    // `evaluate()` 的 `_normalize` 已经把 JSON 文本解成了 List。
    // 以前这里又对 `result.value` 做 `toString()` 再 `jsonDecode`——
    // `List.toString()` 是 `[{id: 1, ...}]`（键没引号），必然解析失败，
    // 于是**挂起的宿主调用全被当成空队列丢掉**：搜索请求一次都发不出去，
    // 插件只能干等 30 秒然后报「工具执行超时」。
    // 现在 List 直接用，String 才去解析（两种形态都吃）。
    dynamic decoded = result.value;
    if (decoded is String) {
      try {
        decoded = jsonDecode(decoded);
      } catch (e) {
        // 以前这里静默 return：队列被丢掉，表现成「工具永远超时」，
        // 日志里却什么线索都没有。至少留一条原文预览。
        _log.error(
          '取挂起调用失败：drain 返回值不是合法 JSON',
          detail: '${describePluginError(e)}\n原文：${_previewOf(decoded)}',
        );
        return <PendingHostCall>[];
      }
    }
    if (decoded is! List) {
      if (decoded != null) {
        _log.warn(
          '取挂起调用失败：drain 返回的不是数组',
          detail: '实际类型 ${decoded.runtimeType}，原文：${_previewOf(decoded)}',
        );
      }
      return <PendingHostCall>[];
    }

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
    } catch (e) {
      // 宿主交回来的东西 JSON 化失败（比如带了 DateTime / 自定义对象）。
      // 这条以前被完全吞掉，插件侧只会看到「槽位永远填不上」。
      _log.error(
        '宿主调用 #$id 的结果无法序列化',
        detail: '${describePluginError(e)}\n值：${_previewOf(value)}',
      );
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
      if (logs.isError) return;
      final text = logs.stringResult;
      if (text.isEmpty || text == 'null') return;

      // 垫片返回的是 `[{level, text}, ...]`。也兼容老格式（纯文本行），
      // 免得某个平台的桥接层把 JSON 吞掉之后一条日志都收不到。
      dynamic decoded;
      try {
        decoded = jsonDecode(text);
      } catch (_) {
        decoded = null;
      }
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) {
            final line = (item['text'] ?? '').toString();
            if (line.trim().isEmpty) continue;
            _log.add(PluginLogLevelInfo.parse(item['level']?.toString()), line);
          } else if (item != null) {
            final line = item.toString();
            if (line.trim().isNotEmpty) _log.info(line);
          }
        }
        return;
      }

      // 兜底：按行拆，认 `[warn]` / `[error]` 前缀
      for (final line in text.split('\n')) {
        if (line.trim().isEmpty) continue;
        final match = RegExp(r'^\[(warn|error|debug)\]\s*').firstMatch(line);
        if (match == null) {
          _log.info(line);
        } else {
          _log.add(PluginLogLevelInfo.parse(match.group(1)), line.substring(match.end));
        }
      }
    } catch (e) {
      // 日志采集自己失败也要能看见，否则排查时完全瞎。
      _log.warn('采集插件控制台输出失败', detail: describePluginError(e));
    }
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