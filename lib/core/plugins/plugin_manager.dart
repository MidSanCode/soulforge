import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../state/app_state.dart';
import '../api/llm_client.dart';
import '../iteration/iteration_service.dart';
import '../media/imagegen/image_gen_service.dart';
import '../media/speech_service.dart';
import '../prompt/tool_calls.dart';
import '../search/search_service.dart';
import 'plugin_host_impl.dart';
import 'plugin_manifest.dart';
import 'plugin_runtime.dart';
import 'plugin_store.dart';
import 'quickjs_sandbox.dart';
import 'search_plugin.dart';

/// 插件管理器：管理插件的安装、启用、运行期调用。
///
/// 是 UI 与插件之间唯一的门面。
class PluginManager extends ChangeNotifier {
  PluginManager({
    required this.appState,
    this.speech = const NullSpeechService(),
    this.imageGen,
    this.search,
    this.onNotify,
    this.onClipboardWrite,
    this.onClipboardRead,
  });

  final AppState appState;
  final SpeechSynthesisService speech;

  /// 生图服务（为空时插件调 `image.generate` 会拿到「未配置」）。
  final ImageGenService? imageGen;

  /// 联网搜索服务（为空时插件调 `search.web` 会拿到「未配置」）。
  final SearchService? search;

  /// 插件触发迭代用的共享客户端。
  ///
  /// 之前这里没有传 IterationService，导致插件调 `iteration.run` 永远返回
  /// 「宿主未配置可用的 AI 连接」——能力声明了但实际不可用。现在补上。
  final LlmClient _iterationClient = LlmClient();
  late final IterationService _iterationService =
      IterationService(store: appState.iterations, client: _iterationClient);

  /// 通知回调（UI 注入，用于 snackbar）。
  final Future<void> Function(String title, String message)? onNotify;
  final Future<void> Function(String text)? onClipboardWrite;
  final Future<String> Function()? onClipboardRead;

  /// 已激活插件的运行时。
  final Map<String, PluginRuntime> _runtimes = <String, PluginRuntime>{};

  /// 启用失败/已停用但仍保留日志的运行时。
  ///
  /// 为什么留着：失败那次才是用户会去点「日志」的那一次。以前
  /// `_activate` 失败后立刻 `runtime.dispose()` 并把引用丢掉，
  /// 于是日志恰好在这个最需要它的时刻消失——用户看到的是空白，
  /// 只能来问我们。这里只保留日志与错误信息，沙箱已经 dispose 过。
  final Map<String, PluginRuntime> _retired = <String, PluginRuntime>{};

  /// 最近一次错误（供 UI 展示）。
  String? lastError;

  /// 平台是否支持插件运行时（编译期判断）。
  bool get runtimeSupported => QuickJsSandbox.platformSupported;

  /// 运行时是否真的可用（原生库已加载）。UI 用它给出准确提示。
  bool get runtimeAvailable => QuickJsSandbox.isSupported;

  /// 主动探测运行时可用性（启动时调用一次）。
  Future<bool> probeRuntime() => QuickJsSandbox.probeAvailability();

  List<PluginManifest> get plugins => appState.pluginList;

  /// 已安装数量。界面统一走这里，避免各处各算一套。
  int get installedCount => plugins.length;

  /// 已启用（开关打开）的数量。
  ///
  /// 和「运行中」不是一回事：启用了但运行时起不来（Web 端、缺原生库）
  /// 依然算已启用。以前界面上只显示「N 个已安装 · M 个运行中」，
  /// 用户看到开关全开却是 0 个运行中，很容易以为数目错了。
  int get enabledCount => plugins.where((p) => p.enabled).length;

  /// 装了但读不出来的目录（清单损坏 / 重复 id）。
  List<PluginDirProblem> get problems => appState.pluginProblems;

  /// 丢掉一个读不出来的插件目录。
  Future<void> forgetBrokenDir(String dir) async {
    await appState.plugins.delete(dir);
    await appState.reloadPlugins();
    notifyListeners();
  }

  /// 已启用的插件。
  List<PluginManifest> get enabledPlugins => plugins.where((p) => p.enabled).toList();

  PluginRuntime? runtimeFor(String pluginId) => _runtimes[pluginId];

  /// 是否有任何插件注册了提示词处理器。
  ///
  /// ChatRuntime 用它做提前返回：没有插件时不必为每条消息
  /// 都走一遍异步拦截链（那会让每次生成多出几十个 await）。
  bool get hasPromptHandlers {
    for (final runtime in _runtimes.values) {
      if (runtime.isActive && runtime.host.promptHandlers.isNotEmpty) return true;
    }
    return false;
  }

  /// 是否有任何插件注册了输出处理器。
  bool get hasOutputHandlers {
    for (final runtime in _runtimes.values) {
      if (runtime.isActive && runtime.host.outputHandlers.isNotEmpty) return true;
    }
    return false;
  }

  /// 是否有插件正在运行（UI 用来判断拦截链是否可能生效）。
  bool get hasActiveRuntimes => _runtimes.values.any((r) => r.isActive);

  /// 当前所有已注册的斜杠命令（`插件名:命令名`）。
  Map<String, PluginRuntime> get commandIndex {
    final index = <String, PluginRuntime>{};
    for (final entry in _runtimes.entries) {
      final runtime = entry.value;
      if (!runtime.isActive) continue;
      for (final cmd in runtime.manifest.commands) {
        index['${runtime.manifest.id}:${cmd.name}'] = runtime;
      }
    }
    return index;
  }

  // ---------- 安装 ----------

  /// 从文件内容安装插件。
  ///
  /// [files] 是相对路径 → 内容（String 或字节）。
  /// 返回安装结果；调用方负责在 `needsWarning` 时弹风险提示。
  Future<PluginInstallResult> install(
    Map<String, dynamic> files, {
    PluginSource source = PluginSource.local,
  }) async {
    final result = await appState.plugins.installFromFiles(files, source: source);
    if (result.ok && result.manifest != null) {
      await appState.savePlugin(result.manifest!);
    }
    return result;
  }

  /// 卸载插件。
  Future<void> uninstall(String pluginId) async {
    await _deactivate(pluginId);
    await appState.deletePlugin(pluginId);
  }

  // ---------- 授权与开关 ----------

  /// 授予权限（必需 + 选中的可选）。
  Future<void> grantPermissions(
    String pluginId,
    List<PluginPermission> granted, {
    bool acknowledgeWarning = false,
  }) async {
    final plugin = appState.pluginById(pluginId);
    if (plugin == null) return;
    plugin.grantedPermissions = granted;
    if (acknowledgeWarning) plugin.warningAcknowledged = true;
    await appState.savePlugin(plugin);
  }

  /// 用户确认「我已知悉风险」。
  Future<void> acknowledgeWarning(String pluginId) async {
    final plugin = appState.pluginById(pluginId);
    if (plugin == null) return;
    plugin.warningAcknowledged = true;
    await appState.savePlugin(plugin);
  }

  /// 启用插件。返回错误信息（null 表示成功）。
  Future<String?> enable(String pluginId) async {
    final plugin = appState.pluginById(pluginId);
    if (plugin == null) return '插件不存在';

    // 校验顺序刻意如此：先看用户是否知情与授权（这是插件的属性），
    // 再看运行时是否可用（这是环境的属性）。这样错误信息更有指向性。
    if (plugin.needsWarning && !plugin.warningAcknowledged) {
      return '该插件未经验证，需要先确认风险提示';
    }
    final missing = plugin.missingRequiredPermissions;
    if (missing.isNotEmpty) {
      return '缺少必需权限：${missing.map((p) => p.label).join("、")}';
    }

    if (!runtimeSupported) {
      return '当前平台不支持插件运行时（Web 端暂不支持 QuickJS）';
    }
    if (!runtimeAvailable) {
      final available = await probeRuntime();
      if (!available) {
        return '插件运行时不可用：未找到 QuickJS 原生库。\n'
            '请使用完整构建的桌面客户端（flutter test 环境不含该库）。';
      }
    }

    plugin.enabled = true;
    await appState.savePlugin(plugin);

    final error = await _activate(plugin);
    if (error != null) {
      plugin.enabled = false;
      await appState.savePlugin(plugin);
      lastError = error;
      // 这条记录很关键：`_activate` 可能压根没走到建运行时那一步
      // （缺权限、平台不支持），那种情况下 runtime 日志是空的，
      // 用户点「日志」又是空白。这里补一条 manager 视角的原因。
      _noteManagerFailure(plugin.id, error);
      notifyListeners();
      return error;
    }
    notifyListeners();
    return null;
  }

  /// 记一条「管理器层面」的失败。
  ///
  /// 有些失败发生在运行时创建之前（缺权限、Web 端、原生库缺失），
  /// 那时没有任何 runtime 可以承载日志。借一份「失败的运行时」来装这条
  /// 记录，保证 `logsFor()` 不会空手而归。
  void _noteManagerFailure(String pluginId, String message) {
    if (_runtimes.containsKey(pluginId)) return;
    final existing = _retired[pluginId];
    if (existing != null) return; // _activate 已经写过更详细的了
    final plugin = appState.pluginById(pluginId);
    if (plugin == null) return;
    final host = PluginHostImpl(
      manifest: plugin,
      appState: appState,
      speech: speech,
      imageGen: imageGen,
      onNotify: onNotify,
      onClipboardWrite: onClipboardWrite,
      onClipboardRead: onClipboardRead,
      iterationService: _iterationService,
      search: search,
    );
    final runtime = PluginRuntime(manifest: plugin, host: host);
    runtime.log(PluginLogLevel.error, '启用被拒', detail: message);
    runtime.retire();
    _retired[pluginId] = runtime;
  }

  /// 停用插件。
  Future<void> disable(String pluginId) async {
    final plugin = appState.pluginById(pluginId);
    if (plugin == null) return;
    plugin.enabled = false;
    await appState.savePlugin(plugin);
    await _deactivate(pluginId);
    notifyListeners();
  }

  /// 内置插件跟着 app 版本自动更新。
  ///
  /// 内置插件的文件是随代码走的，但磁盘上可能还留着老版本——用户不会想到
  /// 「再去插件页点一次安装」才能拿到新工具（比如 v1.2.0 才有的
  /// github_search）。这里只在版本号不同的时候重写文件；
  /// 授权和开关状态由 `installFromFiles` 原样保留。
  ///
  /// 只升级**已经装过**的：没装说明用户还没要，不能替他装。
  Future<void> upgradeBuiltinPlugins() async {
    final files = <Map<String, dynamic>>[
      buildSearchPluginFiles(id: 'builtin.web_search'),
    ];

    for (final entry in files) {
      final rawJson = entry['plugin.json'];
      if (rawJson is! String) continue;
      Map<String, dynamic> parsed;
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is! Map) continue;
        parsed = Map<String, dynamic>.from(decoded);
      } catch (_) {
        continue;
      }
      final id = (parsed['id'] ?? '').toString();
      final version = (parsed['version'] ?? '').toString();
      if (id.isEmpty || version.isEmpty) continue;

      final installed = plugins.where((p) => p.id == id).toList();
      if (installed.isEmpty) continue;
      if (installed.first.version == version) continue;

      await install(entry, source: PluginSource.builtin);
    }
    notifyListeners();
  }

  /// 启动时加载所有已启用的插件。
  ///
  /// **必须先探测原生库**：`activateAll` 走的是 `_activate`，而 `_activate`
  /// 直接读 `QuickJsSandbox.isSupported`（缓存值）。`enable()` 有
  /// `probeRuntime()` 兜底所以装完能用，但重启应用时没人探测过，
  /// 缓存还是 null → `isSupported` 返回 false → 每个已启用插件都被判成
  /// 「当前平台不支持 QuickJS（Web 端插件运行时不可用）」。
  /// 表现就是「装好能用，一重启就全废」，而 dll 明明就在旁边。
  Future<void> activateAll() async {
    final enabled = plugins.where((p) => p.enabled && p.canEnableSafely).toList();
    if (enabled.isEmpty) {
      notifyListeners();
      return;
    }

    // 探测一次（幂等）。失败也不早退：让每个插件各自报出具体原因，
    // 用户点「日志」能看到比「平台不支持」更有用的信息。
    final available = await probeRuntime();
    if (!available) {
      final why = QuickJsSandbox.availabilityError;
      for (final plugin in enabled) {
        _noteManagerFailure(
          plugin.id,
          '启动时加载失败：QuickJS 原生库不可用。\n'
              '确认 flutter_js_plugin.dll / quickjs_c_bridge.dll 与可执行文件'
              '在同一目录（完整构建产物里才有）。'
              '${why.isEmpty ? "" : "\n底层报错：$why"}',
        );
      }
    }

    for (final plugin in enabled) {
      await _activate(plugin);
    }
    notifyListeners();
  }

  Future<String?> _activate(PluginManifest plugin) async {
    await _deactivate(plugin.id);

    final host = PluginHostImpl(
      manifest: plugin,
      appState: appState,
      llmConnection: appState.activeConnection,
      speech: speech,
      imageGen: imageGen,
      onNotify: onNotify,
      onClipboardWrite: onClipboardWrite,
      onClipboardRead: onClipboardRead,
      iterationService: _iterationService,
      search: search,
    );

    final runtime = PluginRuntime(manifest: plugin, host: host);
    final ok = await runtime.activate();
    if (!ok) {
      // 先留下日志再 dispose：失败原因全在 runtime.logs 里，
      // 直接扔掉等于把用户唯一的线索也扔了。
      runtime.retire();
      _retired[plugin.id] = runtime;
      runtime.dispose();
      return runtime.lastError.isEmpty ? '插件加载失败' : runtime.lastError;
    }
    _runtimes[plugin.id] = runtime;
    // 启用成功就把旧的失败记录清掉，免得日志里混着上一次的报错。
    _retired.remove(plugin.id);
    return null;
  }

  Future<void> _deactivate(String pluginId) async {
    final runtime = _runtimes.remove(pluginId);
    if (runtime != null) {
      await runtime.deactivate();
      runtime.dispose();
    }
  }

  // ---------- 运行期调用 ----------

  /// 周期泵：处理插件排队的异步调用。
  ///
  /// UI 层可以每 200ms 调用一次，或只在有交互时调用。
  Future<void> pumpAll() async {
    for (final runtime in _runtimes.values) {
      if (!runtime.isActive) continue;
      try {
        await runtime.pump();
      } catch (e) {
        lastError = '插件 ${runtime.manifest.id} 泵出错: $e';
      }
    }
  }

  /// 执行插件斜杠命令。
  Future<PluginCommandResult> runCommand(String pluginId, String command, String args) async {
    final runtime = _runtimes[pluginId];
    if (runtime == null || !runtime.isActive) {
      return PluginCommandResult.failure('插件未运行');
    }
    return runtime.invokeCommand(stripCommandPrefix(command), args);
  }

  /// 去掉命令名前面的斜杠。
  ///
  /// 聊天页解析出来的命令是带斜杠的（`/search`），而清单里存的是不带斜杠的
  /// 名字（`search`）。以前直接拿 `/search` 去比对，永远匹配不上，
  /// 表现就是「明明装了插件，却提示未知命令」。
  static String stripCommandPrefix(String raw) {
    var name = raw.trim();
    while (name.startsWith('/')) {
      name = name.substring(1);
    }
    return name;
  }

  /// 按 `插件id:命令名` 查找并执行。
  Future<PluginCommandResult?> runCommandByQualifiedName(String qualified, String args) async {
    final parts = stripCommandPrefix(qualified).split(':');
    if (parts.length != 2) return null;
    final runtime = _runtimes[parts[0]];
    if (runtime == null || !runtime.isActive) return null;
    return runtime.invokeCommand(parts[1], args);
  }

  /// 只写命令名（不带插件前缀）时按名字找。
  ///
  /// 多个插件同名命令时取第一个匹配——这比让用户每次都敲
  /// `builtin.web_search:search` 现实得多。
  Future<PluginCommandResult?> runCommandByName(String name, String args) async {
    final wanted = stripCommandPrefix(name);
    for (final runtime in _runtimes.values) {
      if (!runtime.isActive) continue;
      for (final cmd in runtime.manifest.commands) {
        if (cmd.name != wanted) continue;
        return runtime.invokeCommand(cmd.name, args);
      }
    }
    return null;
  }

  /// 对所有已启用插件运行提示词拦截器。
  Future<String> applyPromptHandlers(String text, Map<String, dynamic> context) async {
    var current = text;
    for (final runtime in _runtimes.values) {
      if (!runtime.isActive) continue;
      try {
        current = await runtime.runPromptHandlers(current, context);
      } catch (e) {
        lastError = '插件 ${runtime.manifest.id} 提示词处理失败: $e';
      }
    }
    return current;
  }

  /// 对所有已启用插件运行输出拦截器。
  Future<String> applyOutputHandlers(String text, Map<String, dynamic> context) async {
    var current = text;
    for (final runtime in _runtimes.values) {
      if (!runtime.isActive) continue;
      try {
        current = await runtime.runOutputHandlers(current, context);
      } catch (e) {
        lastError = '插件 ${runtime.manifest.id} 输出处理失败: $e';
      }
    }
    return current;
  }

  /// 所有插件的斜杠命令列表（用于命令面板与帮助）。
  List<PluginCommandEntry> get allCommands {
    final list = <PluginCommandEntry>[];
    for (final runtime in _runtimes.values) {
      if (!runtime.isActive) continue;
      for (final cmd in runtime.manifest.commands) {
        list.add(PluginCommandEntry(
          pluginId: runtime.manifest.id,
          pluginName: runtime.manifest.name,
          command: cmd,
        ));
      }
    }
    return list;
  }

  // ---------- AI 工具 ----------

  /// 所有已启用插件注册的工具。
  List<PluginToolEntry> get allTools {
    final list = <PluginToolEntry>[];
    for (final runtime in _runtimes.values) {
      if (!runtime.isActive) continue;
      for (final tool in runtime.host.tools) {
        list.add(PluginToolEntry(
          pluginId: runtime.manifest.id,
          pluginName: runtime.manifest.name,
          tool: tool,
        ));
      }
    }
    return list;
  }

  /// 是否有任何可用的 AI 工具。
  bool get hasTools {
    for (final runtime in _runtimes.values) {
      if (runtime.isActive && runtime.host.tools.isNotEmpty) return true;
    }
    return false;
  }

  /// 给模型看的工具说明（拼进系统提示词）。没有工具时返回空串。
  String buildToolInstructions() {
    final specs = allTools
        .map((e) => ToolSpec(
              name: e.tool.name,
              description: e.tool.description,
              params: <String, String>{
                for (final p in e.tool.params)
                  p.name: p.required ? p.description : '${p.description}（可选）',
              },
            ))
        .toList();
    return buildToolInstructionsFromSpecs(specs);
  }

  /// 「临门提醒」，用第一个真实工具的名字和参数做示例。
  ///
  /// 用真名而不是 `工具名` 占位：占位符会被模型原样照抄，解析器认不出来。
  String buildToolReminder() {
    final tools = allTools;
    if (tools.isEmpty) return '';
    final first = tools.first.tool;
    return buildToolReminderFromSpecs(
      toolName: first.name,
      paramName: first.params.isEmpty ? '' : first.params.first.name,
    );
  }

  /// 按工具名找到所属插件并执行。
  Future<PluginToolResult> invokeTool(String toolName, Map<String, dynamic> args) async {
    for (final runtime in _runtimes.values) {
      if (!runtime.isActive) continue;
      for (final tool in runtime.host.tools) {
        if (tool.name != toolName) continue;
        try {
          return await runtime.invokeTool(tool, args);
        } catch (e) {
          return PluginToolResult.failure('工具 $toolName 执行异常: $e');
        }
      }
    }
    return PluginToolResult.failure('没有名为 $toolName 的工具');
  }

  /// 汇总所有插件的运行日志（调试用）。
  ///
  /// 优先取正在运行的运行时；插件没在跑时退回「上次失败留下的那份」，
  /// 这样用户点「日志」总能看到东西。
  List<String> logsFor(String pluginId) {
    final runtime = _runtimes[pluginId] ?? _retired[pluginId];
    if (runtime != null) return runtime.logs;
    return const <String>[];
  }

  /// 结构化日志（UI 用来分级筛选）。
  List<PluginLogEntry> logEntriesFor(String pluginId) {
    final runtime = _runtimes[pluginId] ?? _retired[pluginId];
    if (runtime != null) return runtime.logEntries;
    return const <PluginLogEntry>[];
  }

  /// 这个插件是否有可读的日志（运行中或上次失败留下的）。
  bool hasLogsFor(String pluginId) =>
      _runtimes.containsKey(pluginId) || _retired.containsKey(pluginId);

  @override
  void dispose() {
    for (final runtime in _runtimes.values) {
      runtime.dispose();
    }
    _runtimes.clear();
    // 保留失败的运行时，但沙箱已经释放过，这里只清引用。
    _retired.clear();
    _iterationClient.dispose();
    super.dispose();
  }
}

/// 一个可被 AI 调用的工具。
class PluginToolEntry {
  PluginToolEntry({
    required this.pluginId,
    required this.pluginName,
    required this.tool,
  });

  final String pluginId;
  final String pluginName;
  final PluginTool tool;
}

/// 一条可执行的插件命令。
class PluginCommandEntry {
  PluginCommandEntry({
    required this.pluginId,
    required this.pluginName,
    required this.command,
  });

  final String pluginId;
  final String pluginName;
  final PluginCommand command;

  String get qualifiedName => '$pluginId:${command.name}';
}

/// 生成一份示例插件包（供「新建插件」与文档使用）。
///
/// 这个示例演示了权限声明、同步读取、异步调用、存储与通知。
Map<String, dynamic> buildExamplePluginFiles({String id = 'example.hello'}) {
  final manifest = PluginManifest(
    id: id,
    name: '示例插件',
    version: '1.0.0',
    author: 'SoulForge',
    description: '演示插件 API：读取角色、写入存储、发送通知',
    permissions: <PluginPermission>[
      PluginPermission.readCharacters,
      PluginPermission.storage,
      PluginPermission.notifications,
    ],
    source: PluginSource.builtin,
    commands: <PluginCommand>[
      PluginCommand(
        name: 'hello',
        description: '列出所有角色名并通知',
        usage: '/$id:hello',
      ),
    ],
  );

  const mainJs = r'''
// 示例插件：演示宿主 API 的两种调用方式

function onLoad() {
  soulforge.log('示例插件已加载');
}

function onUnload() {
  soulforge.log('示例插件已卸载');
}

// 同步读取：直接从宿主内存拿数据
function listNames() {
  var chars = soulforge.api.readSync('characters.list', {});
  return chars.map(function(c){ return c.name; });
}

// 异步调用：走队列，由宿主执行后回调
function ping(callback) {
  soulforge.api.call('notify', {
    title: '示例插件',
    message: '你好，这是异步通知'
  }, callback);
}

// 斜杠命令入口：函数名必须是 command_<命令名>
function command_hello(args) {
  var names = listNames();
  soulforge.api.call('notify', {
    title: '角色列表',
    message: '共 ' + names.length + ' 个角色：' + names.join('、')
  });
  return { text: '找到 ' + names.length + ' 个角色' };
}
''';

  return <String, dynamic>{
    'plugin.json': manifest.toJsonString(),
    'main.js': mainJs,
  };
}

/// 生成一份「拦截器示例」插件包。
///
/// 存在的意义：拦截链（`intercept:prompts` / `intercept:output`）是插件系统里
/// 最难验证的部分——它没有界面，效果只体现在「发出去的提示词」和
/// 「收到的回复」上。装这个插件后随便聊一句就能肉眼确认链路通了：
/// AI 回复结尾会多出一行「（本段由拦截器示例改写）」。
Map<String, dynamic> buildInterceptorExampleFiles({String id = 'example.intercept'}) {
  final manifest = PluginManifest(
    id: id,
    name: '拦截器示例',
    version: '1.0.0',
    author: 'SoulForge',
    description: '演示提示词/输出拦截：改写系统提示词、给 AI 回复追加标记',
    permissions: <PluginPermission>[
      PluginPermission.interceptPrompts,
      PluginPermission.interceptOutput,
      PluginPermission.slashCommands,
    ],
    source: PluginSource.builtin,
    commands: <PluginCommand>[
      PluginCommand(
        name: 'toggle',
        description: '临时开关拦截效果',
        usage: '/$id:toggle',
      ),
    ],
  );

  final mainJs = r'''
// 拦截器示例：演示 prompt / output 两个钩子
//
// 注册是异步的（走宿主队列），所以放在 onLoad 里：
// 激活流程是 onLoad() → pump()，注册会被立即处理。

var enabled = true;

function onLoad() {
  soulforge.api.call('intercept.prompt', { id: 'style', fn: 'onPrompt' });
  soulforge.api.call('intercept.output', { id: 'suffix', fn: 'onOutput' });
  soulforge.api.call('commands.register', { name: 'toggle', fn: 'command_toggle' });
  soulforge.log('拦截器已注册');
}

function onUnload() {
  soulforge.log('拦截器已卸载');
}

// 提示词钩子：ctx 里有 text / role / source / characterName / userName
function onPrompt(ctx) {
  if (!enabled) return ctx.text;
  // 只在系统提示词末尾追加，避免污染历史消息
  if (ctx.role !== 'system') return ctx.text;
  return ctx.text + '\n\n[示例插件] 请在每次回复的最后加一句简短的环境描写。';
}

// 输出钩子：返回值会被当作最终回复
function onOutput(ctx) {
  if (!enabled) return ctx.text;
  return ctx.text + '\n\n（本段由拦截器示例改写）';
}

function command_toggle(args) {
  enabled = !enabled;
  return { text: enabled ? '拦截已开启' : '拦截已关闭' };
}
''';

  return <String, dynamic>{
    'plugin.json': manifest.toJsonString(),
    'main.js': mainJs,
  };
}
