import 'dart:async';
import 'dart:convert';

import '../diagnostics/app_log.dart';
import 'plugin_host_api.dart';
import 'plugin_host_impl.dart';
import 'plugin_manifest.dart';
import 'plugin_permissions.dart';
import 'quickjs_sandbox.dart';

/// 一个已加载插件的运行时实例。
///
/// 生命周期：`install()` → `activate()` → (运行期调用) → `deactivate()`。
///
/// 运行期两种调用方式：
/// 1. **同步读**（`soulforge.api.readSync`）：直接从宿主内存取数据，
///    适合 listCharacters / getCharacter 这类只读、快速的调用；
/// 2. **异步泵**（`soulforge.api.call` + `pump()`）：适合网络、AI、
///    写操作等耗时调用。宿主在每帧或每次消息后调用 [pump] 处理队列。
class PluginRuntime {
  PluginRuntime({
    required this.manifest,
    required this.host,
    QuickJsSandbox? sandbox,
  }) : sandbox = sandbox ??
            QuickJsSandbox(
              pluginId: manifest.id,
              timeoutMs: manifest.timeoutMs,
              memoryLimitMb: manifest.memoryLimitMb,
            );

  /// 已经销毁的运行时，日志仍然可读。
  ///
  /// 这是「插件日志什么都不显示」最主要的成因：启用失败时 `_activate` 会
  /// 直接 `runtime.dispose()` 并把 runtime 丢掉，于是**恰好是失败那次**
  /// 的日志最先消失。现在 manager 会把失败的运行时收进 `_retired`，
  /// 日志还留在 `logsFor()` 里可以翻。
  bool _retired = false;
  bool get isRetired => _retired;

  final PluginManifest manifest;
  final PluginHostImpl host;
  final QuickJsSandbox sandbox;

  bool _activated = false;
  bool _pumping = false;
  String _lastError = '';
  final List<String> _initLogs = <String>[];

  /// 运行期日志（启停、工具调用、超时、宿主拒绝）。
  ///
  /// 单独一份而不是塞进 `_initLogs`：初始化日志只该出现一次，
  /// 运行期日志会一直增长，混在一起看不清「这次调用发生了什么」。
  final PluginLogBuffer _runLog = PluginLogBuffer();

  bool get isActive => _activated;
  String get lastError => _lastError;

  /// 合并三处日志：加载期、运行期、宿主侧。
  List<String> get logs => <String>[
        ..._initLogs,
        ...logEntries.map((e) => e.toLine()),
      ];

  /// 结构化日志（UI 用来分级筛选）。
  ///
  /// 三处来源按时间合并后排序：加载期、运行期、宿主/沙箱。
  /// 不排序的话「注册工具」会排在「开始加载」前面，读起来完全错乱。
  List<PluginLogEntry> get logEntries {
    final merged = <PluginLogEntry>[
      ..._runLog.entries,
      ...host.logEntries,
      ...sandbox.logEntries,
    ];
    merged.sort((a, b) => a.ts.compareTo(b.ts));
    return merged;
  }

  /// 标记为已停用但仍保留日志（manager 在启用失败时用）。
  void retire() {
    _retired = true;
    _activated = false;
  }

  /// 往运行期日志里写一条，同时抄一份到全局「运行日志」。
  ///
  /// 为什么抄两份：插件页的日志弹窗和设置页的运行日志是两个入口，
  /// 用户从哪边点进来都该看得到同样的失败。
  /// 注意**不能**再抄进 `host.log`——那是插件自己 `soulforge.log()` 的去处，
  /// 抄进去会让每条日志在弹窗里出现两遍。
  void _log(PluginLogLevel level, String message, {String detail = ''}) {
    _runLog.add(level, message, detail: detail);
    final source = 'plugin:${manifest.id}';
    switch (level) {
      case PluginLogLevel.debug:
      case PluginLogLevel.info:
        AppLog.instance.info(source, message, detail: detail);
      case PluginLogLevel.warn:
        AppLog.instance.warn(source, message, detail: detail);
      case PluginLogLevel.error:
        AppLog.instance.error(source, message, detail: detail);
    }
  }

  /// 外部写入日志（manager 在运行时之外发现失败时用）。
  void log(PluginLogLevel level, String message, {String detail = ''}) =>
      _log(level, message, detail: detail);

  PluginPermissionGuard get guard => host.guard;

  /// 加载脚本并调用 `onLoad`（如果存在）。
  Future<bool> activate() async {
    if (_activated) return true;

    // 分清两种「不支持」，否则桌面端用户会被一句「Web 端不可用」误导，
    // 跑去怀疑自己装错了版本——而实际原因往往是原生库没加载起来。
    if (!QuickJsSandbox.platformSupported) {
      _lastError = '当前平台不支持 QuickJS 插件运行时（Web 端没有原生库）';
      _log(PluginLogLevel.error, _lastError);
      return false;
    }
    if (!QuickJsSandbox.isSupported) {
      // 这里只是缓存没探到，不一定是真的没有库。自己探一次再下结论：
      // 启动路径（activateAll）以前没人调过 probeAvailability，
      // 缓存一直是 null，于是每个已启用插件都被误判成「平台不支持」。
      final available = await QuickJsSandbox.probeAvailability();
      if (!available) {
        final why = QuickJsSandbox.availabilityError;
        _lastError = 'QuickJS 原生库加载失败：没找到 flutter_js_plugin.dll / '
            'quickjs_c_bridge.dll。\n'
            '请使用完整构建的客户端（flutter build windows），'
            '并确认这两个 dll 与可执行文件在同一目录。'
            '${why.isEmpty ? "" : "\n底层报错：$why"}';
        _log(PluginLogLevel.error, _lastError);
        return false;
      }
      _log(PluginLogLevel.info, '原生库探测通过（此前缓存未初始化）');
    }

    if (!manifest.canEnableSafely) {
      _lastError = '插件未验证且用户尚未确认风险，拒绝启用';
      _log(PluginLogLevel.warn, _lastError);
      return false;
    }
    final missing = manifest.missingRequiredPermissions;
    if (missing.isNotEmpty) {
      _lastError = '缺少必需权限：${missing.map((p) => p.label).join("、")}';
      _log(PluginLogLevel.warn, _lastError);
      return false;
    }

    _log(PluginLogLevel.info, '开始加载 v${manifest.version}（${manifest.id}）');
    try {
      await sandbox.init();
      sandbox.syncHandler = _handleSyncCall;

      // 按顺序加载脚本：entry 优先，然后 scripts
      final scripts = <String>{manifest.entry, ...manifest.scripts}.toList();
      for (final name in scripts) {
        if (name.trim().isEmpty) continue;
        final code = await host.appState.plugins.readScript(manifest.id, name);
        if (code == null) {
          if (name == manifest.entry) {
            _lastError = '入口脚本不存在: $name';
            _log(PluginLogLevel.error, _lastError);
            return false;
          }
          _log(PluginLogLevel.warn, '声明了脚本 $name 但文件不存在，跳过');
          continue;
        }
        final result = await sandbox.evaluate(code, sourceName: 'plugin:${manifest.id}/$name');
        _initLogs.addAll(result.logs);
        if (!result.ok) {
          _lastError = '脚本 $name 执行失败: ${result.error}';
          _log(PluginLogLevel.error, _lastError);
          return false;
        }
      }

      // 调用 onLoad
      final onLoad = await sandbox.evaluate(
        'typeof onLoad === "function" ? (onLoad(), "ok") : "skip"',
      );
      if (!onLoad.ok) {
        _lastError = 'onLoad 失败: ${onLoad.error}';
        _log(PluginLogLevel.error, _lastError);
        return false;
      }
      if (onLoad.value?.toString() == 'skip') {
        _log(PluginLogLevel.info, '脚本没有定义 onLoad，直接启用');
      }

      // 处理 onLoad 里排队的调用
      final handled = await pump();

      _activated = true;
      _log(PluginLogLevel.info, '已启用，处理了 $handled 个初始化调用');
      return true;
    } catch (e) {
      _lastError = describePluginError(e);
      _log(PluginLogLevel.error, '启用失败', detail: _lastError);
      return false;
    }
  }

  /// 停用：调用 `onUnload` 并清理钩子。
  Future<void> deactivate() async {
    if (!_activated) return;
    try {
      await sandbox.evaluate('typeof onUnload === "function" ? (onUnload(), "ok") : "skip"');
    } catch (e) {
      _log(PluginLogLevel.warn, 'onUnload 抛异常', detail: describePluginError(e));
    }
    host.unregisterAll();
    sandbox.dispose();
    _activated = false;
    _log(PluginLogLevel.info, '已停用');
  }

  /// 处理 JS 侧排队的异步调用。
  ///
  /// 返回本次处理的调用数量。可以在 UI 定时器里周期性调用。
  Future<int> pump() async {
    if (!_activated && _initLogs.isEmpty) return 0;
    if (_pumping) return 0;
    _pumping = true;
    var handled = 0;
    try {
      // 一次最多处理 32 个，避免插件无限排队拖死宿主
      for (var round = 0; round < 4; round++) {
        final calls = await sandbox.drain();
        if (calls.isEmpty) break;
        for (final call in calls) {
          final result = await _handleAsyncCall(call.method, call.args);
          await sandbox.resolve(call.id, result);
          handled++;
          if (handled >= 32) break;
        }
        if (handled >= 32) break;
      }
    } catch (e) {
      // 泵自己出错以前是直接往上抛，调用方（300ms 定时器）只把
      // `lastError` 记进 PluginManager，插件日志里什么都没有。
      _log(PluginLogLevel.error, '处理插件排队调用时出错', detail: describePluginError(e));
    } finally {
      _pumping = false;
    }
    return handled;
  }

  /// 调用插件注册的斜杠命令。
  Future<PluginCommandResult> invokeCommand(String commandName, String args) async {
    if (!_activated) {
      _log(PluginLogLevel.warn, '命令 /$commandName 被拒：插件未激活');
      return PluginCommandResult.failure('插件未激活');
    }
    final command = manifest.commands.where((c) => c.name == commandName).firstOrNull;
    if (command == null) {
      _log(PluginLogLevel.error, '命令 /$commandName 未在清单里声明');
      return PluginCommandResult.failure('插件未声明命令: $commandName');
    }
    // 命令自带的权限要求也要满足
    for (final p in command.requires) {
      if (!guard.has(p)) {
        final message = PluginPermissionGuard.denialMessage(manifest.id, p);
        _log(PluginLogLevel.error, '命令 /$commandName 权限不足：${p.label}', detail: message);
        return PluginCommandResult.failure(message);
      }
    }

    final jsName = 'command_$commandName';
    final exists = await sandbox.evaluate('typeof $jsName === "function" ? "1" : "0"');
    if (!exists.ok || exists.value?.toString() != '1') {
      _log(PluginLogLevel.error, '命令 /$commandName 缺少入口函数 $jsName');
      return PluginCommandResult.failure('插件未实现函数 $jsName');
    }

    _log(PluginLogLevel.info, '执行命令 /$commandName', detail: args.isEmpty ? '' : '参数：$args');
    // 命令函数收的是**字符串**（和工具函数收对象不同），
    // 这样插件里可以自然写 `function command_search(q) { return q.trim(); }`。
    final result = await sandbox.callFunction(jsName, args);
    await pump();
    if (!result.ok) {
      _log(PluginLogLevel.error, '命令 /$commandName 执行失败', detail: result.error);
      return PluginCommandResult.failure(result.error);
    }
    // 命令也可以走异步槽位（比如 /search 要发网络请求）
    final value = await _awaitSlotIfPending(result.value);
    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      return PluginCommandResult(
        ok: true,
        text: (map['text'] ?? '').toString(),
        error: '',
      );
    }
    return PluginCommandResult(ok: true, text: value?.toString() ?? '');
  }

  /// 如果返回值是 `{pending: <槽位>}`，轮询到槽位被填为止。
  Future<dynamic> _awaitSlotIfPending(
    dynamic value, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (value is! Map || value['pending'] == null) return value;
    final slot = value['pending'].toString();
    final watch = Stopwatch()..start();
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final taken = await sandbox.takeSlot(slot);
      if (taken != null) {
        _log(PluginLogLevel.debug, '槽位 $slot 已回填（${watch.elapsedMilliseconds}ms）');
        return taken;
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await pump();
    }
    // 超时是最容易被误判成「插件坏了」的情况，必须写清楚卡在哪个槽位。
    _log(
      PluginLogLevel.error,
      '等待槽位 $slot 超时（${timeout.inSeconds}s）',
      detail: '插件没有在回调里调用 soulforge.tool.resolve("$slot", ...)，'
          '或者对应的宿主调用一直没有返回。',
    );
    return <String, dynamic>{'text': '工具执行超时（${timeout.inSeconds}s）'};
  }

  /// 调用插件暴露给 AI 的工具。
  ///
  /// 与斜杠命令的区别是**支持异步**：工具函数可以返回 `{pending: <槽位>}`，
  /// 在异步回调里用 `soulforge.tool.resolve(槽位, 值)` 回填，宿主在这里
  /// 轮询槽位直到取到结果。搜索、抓网页这类要发网络请求的工具必须这样写，
  /// 因为 `callFunction` 是同步求值，拿不到将来的值。
  Future<PluginToolResult> invokeTool(
    PluginTool tool,
    Map<String, dynamic> args, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (!_activated) {
      _log(PluginLogLevel.warn, '工具 ${tool.name} 被拒：插件未激活');
      return PluginToolResult.failure('插件未激活');
    }
    for (final p in tool.requires) {
      if (!guard.has(p)) {
        final message = PluginPermissionGuard.denialMessage(manifest.id, p);
        _log(PluginLogLevel.error, '工具 ${tool.name} 权限不足：${p.label}', detail: message);
        return PluginToolResult.failure(message);
      }
    }

    final fn = tool.effectiveFunction;
    final exists = await sandbox.evaluate('typeof $fn === "function" ? "1" : "0"');
    if (!exists.ok || exists.value?.toString() != '1') {
      _log(PluginLogLevel.error, '工具 ${tool.name} 缺少入口函数 $fn');
      return PluginToolResult.failure('插件未实现函数 $fn');
    }

    _log(PluginLogLevel.info, '调用工具 ${tool.name}', detail: '参数：$args');

    // 工具函数的形参是**模型给的那份参数本身**：插件里写
    // `function tool_web_search(args) { args.query }` 就能拿到。
    //
    // 以前这里传的是 `{'args': args}`，平白多包了一层，于是内置搜索插件的
    // `pickQuery()` 读 `args.query` 永远是 undefined —— 每个 web_search 调用
    // 都在「必须提供 query 参数」处直接返回，真正的搜索请求一次都没发出去。
    // 当时被返回值序列化的报错挡在前面，所以这个错位一直没被发现。
    //
    // 额外留一个 `args` 别名指向同一份数据：早期按 `{args: {...}}` 写的
    // 第三方插件不至于立刻失效（模型自己传了 `args` 参数时不覆盖）。
    final payload = <String, dynamic>{
      ...args,
      if (!args.containsKey('args')) 'args': args,
    };
    final result = await sandbox.callFunction(fn, payload);
    // 先把这次调用里排队的宿主请求处理掉（比如发一个 http 请求）
    await pump();
    if (!result.ok) {
      return PluginToolResult.failure(result.error);
    }

    var value = result.value;

    // 异步工具：等槽位被填
    value = await _awaitSlotIfPending(value, timeout: timeout);
    if (value is Map && value['pending'] != null) {
      _log(PluginLogLevel.error, '工具 ${tool.name} 超时未返回结果');
      return PluginToolResult.failure('工具执行超时（${timeout.inSeconds}s）');
    }

    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      final text = (map['text'] ?? map['result'] ?? '').toString();
      final error = (map['error'] ?? '').toString();
      if (error.isNotEmpty && text.isEmpty) {
        _log(PluginLogLevel.error, '工具 ${tool.name} 返回错误', detail: error);
        return PluginToolResult.failure(error);
      }
      _log(PluginLogLevel.debug, '工具 ${tool.name} 完成', detail: '返回 ${text.length} 字');
      return PluginToolResult(ok: true, text: text.isEmpty ? map.toString() : text);
    }
    return PluginToolResult(ok: true, text: value?.toString() ?? '');
  }

  /// 调用提示词拦截器：返回处理后的文本。
  Future<String> runPromptHandlers(String text, Map<String, dynamic> context) async {
    var current = text;
    for (final entry in host.promptHandlers) {
      final parts = entry.split(':');
      if (parts.length < 3) continue;
      final fn = parts.sublist(2).join(':');
      final result = await sandbox.callFunction(fn, <String, dynamic>{
        'text': current,
        ...context,
      });
      if (result.ok && result.value is String) {
        current = result.value as String;
      } else if (result.ok && result.value is Map) {
        final map = Map<String, dynamic>.from(result.value as Map);
        if (map['text'] is String) current = map['text'] as String;
      }
    }
    return current;
  }

  /// 调用输出拦截器。
  Future<String> runOutputHandlers(String text, Map<String, dynamic> context) async {
    var current = text;
    for (final entry in host.outputHandlers) {
      final parts = entry.split(':');
      if (parts.length < 3) continue;
      final fn = parts.sublist(2).join(':');
      final result = await sandbox.callFunction(fn, <String, dynamic>{
        'text': current,
        ...context,
      });
      if (result.ok && result.value is String) {
        current = result.value as String;
      } else if (result.ok && result.value is Map) {
        final map = Map<String, dynamic>.from(result.value as Map);
        if (map['text'] is String) current = map['text'] as String;
      }
    }
    return current;
  }

  // ---------- 同步桥 ----------

  /// 同步只读能力：JS 侧 `soulforge.api.readSync(...)` 走这里。
  ///
  /// 只暴露**不需要等待**的能力，避免阻塞 UI 线程。
  dynamic _handleSyncCall(String method, Map<String, dynamic> args) {
    try {
      switch (method) {
        case 'info':
          return <String, dynamic>{
            'id': manifest.id,
            'name': manifest.name,
            'version': manifest.version,
            'apiVersion': kPluginApiVersion,
            'permissions': guard.granted.map((p) => p.id).toList(),
          };

        case 'characters.list':
          guard.require(PluginPermission.readCharacters);
          return host.appState.characterList
              .map((c) => <String, dynamic>{'id': c.id, 'name': c.name, 'tags': c.tags})
              .toList();

        case 'characters.get':
          guard.require(PluginPermission.readCharacters);
          final id = (args['id'] ?? '').toString();
          final card = host.appState.characterById(id);
          if (card == null) return null;
          return PluginCharacterInfo.fromCard(card).toJson();

        case 'worlds.list':
          guard.require(PluginPermission.readWorlds);
          return host.appState.worldList
              .map((b) => <String, dynamic>{
                    'id': b.id,
                    'name': b.name,
                    'entryCount': b.entries.length,
                  })
              .toList();

        case 'chats.list':
          guard.require(PluginPermission.readChats);
          final characterId = (args['characterId'] ?? '').toString();
          return host.appState
              .chatsFor(characterId)
              .map(PluginChatInfo.fromSession)
              .map((c) => c.toJson())
              .toList();

        case 'settings.get':
          guard.require(PluginPermission.readSettings);
          return <String, dynamic>{
            'userName': host.appState.settings.userName,
            'language': host.appState.settings.language,
            'fontScale': host.appState.settings.fontScale,
            // 刻意不暴露 apiKey
          };

        case 'storage.get':
          // 同步存储读取：从内存缓存（由异步 storage.set 维护）返回
          return null;

        default:
          throw StateError('readSync 不支持方法: $method');
      }
    } on PluginPermissionException catch (e) {
      _log(PluginLogLevel.error, '同步调用 $method 被权限守卫拒绝', detail: e.toString());
      rethrow;
    } catch (e) {
      _log(PluginLogLevel.error, '同步调用 $method 失败', detail: describePluginError(e));
      rethrow;
    }
  }

  // ---------- 异步桥 ----------

  Future<dynamic> _handleAsyncCall(String method, Map<String, dynamic> args) async {
    try {
      switch (method) {
        case 'characters.updateField':
          return await host.updateCharacterField(
            (args['id'] ?? '').toString(),
            (args['field'] ?? '').toString(),
            (args['value'] ?? '').toString(),
          );

        case 'characters.create':
          final created = await host.createCharacter(args);
          return created?.toJson();

        case 'chats.messages':
          final messages = await host.getChatMessages(
            (args['chatId'] ?? '').toString(),
            limit: (args['limit'] as num?)?.toInt() ?? 50,
          );
          return messages.map((m) => m.toJson()).toList();

        case 'chats.append':
          return await host.appendChatMessage(
            (args['chatId'] ?? '').toString(),
            (args['role'] ?? 'assistant').toString(),
            (args['content'] ?? '').toString(),
          );

        case 'worlds.setEntryActive':
          return await host.activateWorldEntry(
            (args['worldId'] ?? '').toString(),
            (args['entryId'] ?? '').toString(),
            active: args['active'] != false,
          );

        // ---------- 拦截器注册 ----------
        //
        // 这三个方法之前**没有桥接**：宿主侧实现了 registerPromptHandler /
        // registerOutputHandler / registerCommand，但 JS 侧没有任何途径调到，
        // 等于插件永远无法注册拦截器。补上桥之后 ChatRuntime 的拦截链才有意义。

        case 'intercept.prompt':
          host.registerPromptHandler(
            (args['id'] ?? 'default').toString(),
            (args['fn'] ?? '').toString(),
          );
          return true;

        case 'intercept.output':
          host.registerOutputHandler(
            (args['id'] ?? 'default').toString(),
            (args['fn'] ?? '').toString(),
          );
          return true;

        case 'commands.register':
          host.registerCommand(
            (args['name'] ?? '').toString(),
            (args['fn'] ?? '').toString(),
          );
          return true;

        case 'tools.register':
          host.registerTool(
            name: (args['name'] ?? '').toString(),
            description: (args['description'] ?? '').toString(),
            params: (args['params'] is List)
                ? (args['params'] as List)
                    .whereType<Map>()
                    .map((e) => PluginToolParam.fromJson(Map<String, dynamic>.from(e)))
                    .toList()
                : const <PluginToolParam>[],
            jsFunctionName: (args['fn'] ?? '').toString(),
            // 插件可以在运行期追加额外权限要求；以前这里没接，
            // 清单/注册里写的 requires 会被静默丢掉。
            requires: (args['requires'] is List)
                ? (args['requires'] as List)
                    .map((e) => PluginPermissionInfo.fromId(e.toString()))
                    .whereType<PluginPermission>()
                    .toList()
                : const <PluginPermission>[],
          );
          _log(
            PluginLogLevel.info,
            '注册工具 ${args['name']}',
            detail: '入口函数 ${args['fn']}',
          );
          return true;

        case 'search.web':
          final r = await host.searchWeb(
            (args['query'] ?? '').toString(),
            limit: (args['limit'] as num?)?.toInt() ?? 5,
          );
          return r.toJson();

        case 'search.github':
          final r = await host.searchGithub(
            (args['query'] ?? '').toString(),
            type: (args['type'] ?? 'repositories').toString(),
            limit: (args['limit'] as num?)?.toInt() ?? 5,
          );
          return r.toJson();

        case 'http.request':
          final response = await host.httpRequest(
            url: (args['url'] ?? '').toString(),
            method: (args['method'] ?? 'GET').toString(),
            headers: (args['headers'] is Map)
                ? (args['headers'] as Map).map((k, v) => MapEntry(k.toString(), v.toString()))
                : const <String, String>{},
            body: args['body']?.toString(),
            timeoutMs: (args['timeoutMs'] as num?)?.toInt() ?? 15000,
          );
          return response.toJson();

        case 'storage.get':
          return await host.storageGet((args['key'] ?? '').toString());

        case 'storage.set':
          await host.storageSet((args['key'] ?? '').toString(), args['value']);
          return true;

        case 'storage.remove':
          await host.storageRemove((args['key'] ?? '').toString());
          return true;

        case 'storage.keys':
          return await host.storageKeys();

        case 'notify':
          await host.notify(
            (args['title'] ?? 'SoulForge').toString(),
            (args['message'] ?? '').toString(),
          );
          return true;

        case 'clipboard.set':
          await host.setClipboard((args['text'] ?? '').toString());
          return true;

        case 'clipboard.get':
          return await host.getClipboard();

        case 'speak':
          final r = await host.speak(
            (args['text'] ?? '').toString(),
            characterId: args['characterId']?.toString(),
            voice: args['voice']?.toString(),
          );
          return r.toJson();

        case 'speak.stop':
          await host.stopSpeaking();
          return true;

        case 'sprite.set':
          final r = await host.setSprite(
            characterId: (args['characterId'] ?? '').toString(),
            expression: args['expression']?.toString(),
            motion: args['motion']?.toString(),
            x: (args['x'] as num?)?.toDouble(),
            y: (args['y'] as num?)?.toDouble(),
            scale: (args['scale'] as num?)?.toDouble(),
            opacity: (args['opacity'] as num?)?.toDouble(),
            layer: args['layer']?.toString(),
          );
          return r.toJson();

        case 'image.generate':
          final img = await host.generateImage(
            prompt: (args['prompt'] ?? '').toString(),
            negativePrompt: (args['negativePrompt'] ?? '').toString(),
            size: (args['size'] ?? '').toString(),
            count: (args['count'] as num?)?.toInt() ?? 1,
          );
          return img.toJson();

        case 'iteration.run':
          final r = await host.runIteration(
            characterId: (args['characterId'] ?? '').toString(),
            instruction: (args['instruction'] ?? '').toString(),
            targetFields: (args['targetFields'] is List)
                ? (args['targetFields'] as List).map((e) => e.toString()).toList()
                : const <String>[],
            creativity: (args['creativity'] as num?)?.toDouble() ?? 0.7,
          );
          return r.toJson();

        case 'iteration.list':
          final list = await host.listIterations((args['characterId'] ?? '').toString());
          return list.map((e) => e.toJson()).toList();

        case 'log':
          host.log(
            (args['level'] ?? 'info').toString(),
            (args['message'] ?? '').toString(),
          );
          return true;

        default:
          _log(PluginLogLevel.warn, '插件调用了未知宿主方法 $method', detail: '参数：$args');
          return <String, dynamic>{'error': '未知方法: $method'};
      }
    } on PluginPermissionException catch (e) {
      _log(PluginLogLevel.error, '宿主调用 $method 被权限守卫拒绝', detail: e.toString());
      return <String, dynamic>{
        'error': 'permission_denied',
        'permission': e.permission.id,
        'message': e.toString(),
      };
    } catch (e) {
      final text = describePluginError(e);
      _log(PluginLogLevel.error, '宿主调用 $method 失败', detail: text);
      return <String, dynamic>{'error': text};
    }
  }

  void dispose() {
    sandbox.dispose();
  }
}

/// 命令执行结果。
class PluginCommandResult {
  PluginCommandResult({required this.ok, this.text = '', this.error = ''});

  final bool ok;
  final String text;
  final String error;

  factory PluginCommandResult.failure(String error) =>
      PluginCommandResult(ok: false, error: error);
}

/// 工具执行结果。
class PluginToolResult {
  PluginToolResult({required this.ok, this.text = '', this.error = ''});

  final bool ok;

  /// 给模型看的文本。
  final String text;
  final String error;

  factory PluginToolResult.failure(String error) =>
      PluginToolResult(ok: false, error: error);
}

/// 避免对 PluginStore 的循环依赖，这里复制常量。
const int kPluginApiVersion = 2;

/// 把 JSON 字符串安全解析成 Map。
Map<String, dynamic> parseJsonMap(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {}
  return <String, dynamic>{};
}
