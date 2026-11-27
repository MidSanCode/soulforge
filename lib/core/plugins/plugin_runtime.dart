import 'dart:async';
import 'dart:convert';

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

  final PluginManifest manifest;
  final PluginHostImpl host;
  final QuickJsSandbox sandbox;

  bool _activated = false;
  bool _pumping = false;
  String _lastError = '';
  final List<String> _initLogs = <String>[];

  bool get isActive => _activated;
  String get lastError => _lastError;
  List<String> get logs => <String>[..._initLogs, ...host.logs, ...sandbox.logs];

  PluginPermissionGuard get guard => host.guard;

  /// 加载脚本并调用 `onLoad`（如果存在）。
  Future<bool> activate() async {
    if (_activated) return true;
    if (!QuickJsSandbox.isSupported) {
      _lastError = '当前平台不支持 QuickJS（Web 端插件运行时不可用）';
      return false;
    }
    if (!manifest.canEnableSafely) {
      _lastError = '插件未验证且用户尚未确认风险，拒绝启用';
      return false;
    }
    final missing = manifest.missingRequiredPermissions;
    if (missing.isNotEmpty) {
      _lastError = '缺少必需权限：${missing.map((p) => p.label).join("、")}';
      return false;
    }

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
            return false;
          }
          continue;
        }
        final result = await sandbox.evaluate(code, sourceName: 'plugin:${manifest.id}/$name');
        _initLogs.addAll(result.logs);
        if (!result.ok) {
          _lastError = '脚本 $name 执行失败: ${result.error}';
          return false;
        }
      }

      // 调用 onLoad
      final onLoad = await sandbox.evaluate(
        'typeof onLoad === "function" ? (onLoad(), "ok") : "skip"',
      );
      if (!onLoad.ok) {
        _lastError = 'onLoad 失败: ${onLoad.error}';
        return false;
      }

      // 处理 onLoad 里排队的调用
      await pump();

      _activated = true;
      return true;
    } catch (e) {
      _lastError = e.toString();
      return false;
    }
  }

  /// 停用：调用 `onUnload` 并清理钩子。
  Future<void> deactivate() async {
    if (!_activated) return;
    try {
      await sandbox.evaluate('typeof onUnload === "function" ? (onUnload(), "ok") : "skip"');
    } catch (_) {}
    host.unregisterAll();
    sandbox.dispose();
    _activated = false;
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
    } finally {
      _pumping = false;
    }
    return handled;
  }

  /// 调用插件注册的斜杠命令。
  Future<PluginCommandResult> invokeCommand(String commandName, String args) async {
    if (!_activated) {
      return PluginCommandResult.failure('插件未激活');
    }
    final command = manifest.commands.where((c) => c.name == commandName).firstOrNull;
    if (command == null) {
      return PluginCommandResult.failure('插件未声明命令: $commandName');
    }
    // 命令自带的权限要求也要满足
    for (final p in command.requires) {
      if (!guard.has(p)) {
        return PluginCommandResult.failure(
          PluginPermissionGuard.denialMessage(manifest.id, p),
        );
      }
    }

    final jsName = 'command_$commandName';
    final exists = await sandbox.evaluate('typeof $jsName === "function" ? "1" : "0"');
    if (!exists.ok || exists.value?.toString() != '1') {
      return PluginCommandResult.failure('插件未实现函数 $jsName');
    }

    // 命令函数收的是**字符串**（和工具函数收对象不同），
    // 这样插件里可以自然写 `function command_search(q) { return q.trim(); }`。
    final result = await sandbox.callFunction(jsName, args);
    await pump();
    if (!result.ok) {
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
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final taken = await sandbox.takeSlot(slot);
      if (taken != null) return taken;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await pump();
    }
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
      return PluginToolResult.failure('插件未激活');
    }
    for (final p in tool.requires) {
      if (!guard.has(p)) {
        return PluginToolResult.failure(
          PluginPermissionGuard.denialMessage(manifest.id, p),
        );
      }
    }

    final fn = tool.effectiveFunction;
    final exists = await sandbox.evaluate('typeof $fn === "function" ? "1" : "0"');
    if (!exists.ok || exists.value?.toString() != '1') {
      return PluginToolResult.failure('插件未实现函数 $fn');
    }

    final result = await sandbox.callFunction(fn, <String, dynamic>{'args': args});
    // 先把这次调用里排队的宿主请求处理掉（比如发一个 http 请求）
    await pump();
    if (!result.ok) {
      return PluginToolResult.failure(result.error);
    }

    var value = result.value;

    // 异步工具：等槽位被填
    value = await _awaitSlotIfPending(value, timeout: timeout);
    if (value is Map && value['pending'] != null) {
      return PluginToolResult.failure('工具执行超时（${timeout.inSeconds}s）');
    }

    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      final text = (map['text'] ?? map['result'] ?? '').toString();
      final error = (map['error'] ?? '').toString();
      if (error.isNotEmpty && text.isEmpty) {
        return PluginToolResult.failure(error);
      }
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
      host.log('error', e.toString());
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
          );
          return true;

        case 'search.web':
          final r = await host.searchWeb(
            (args['query'] ?? '').toString(),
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
          return <String, dynamic>{'error': '未知方法: $method'};
      }
    } on PluginPermissionException catch (e) {
      host.log('error', e.toString());
      return <String, dynamic>{
        'error': 'permission_denied',
        'permission': e.permission.id,
        'message': e.toString(),
      };
    } catch (e) {
      host.log('error', '调用 $method 失败: $e');
      return <String, dynamic>{'error': e.toString()};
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
