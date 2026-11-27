import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';

import '../core/api/backend_adapter.dart';
import '../core/api/llm_client.dart';
import '../core/iteration/iteration_record.dart';
import '../core/iteration/iteration_scheduler.dart';
import '../core/iteration/iteration_service.dart';
import '../core/models/chat.dart';
import '../core/models/extensions.dart';
import '../core/models/preset.dart';
import '../core/models/settings.dart';
import '../core/usage/quota.dart';
import '../core/usage/usage_models.dart';
import '../core/plugins/plugin_manager.dart';
import '../core/prompt/group_scheduler.dart';
import '../core/prompt/macro_engine.dart';
import '../core/prompt/prompt_builder.dart';
import '../core/prompt/tool_calls.dart';
import '../core/prompt/tokenizer.dart';
import '../core/prompt/world_info_scanner.dart';
import 'app_state.dart';

/// 单次对话的运行时状态。
class ChatRuntime extends ChangeNotifier {
  ChatRuntime({
    required this.appState,
    required this.chat,
    LlmClient? client,
    this.plugins,
    IterationService? iterationService,
  })  : _client = client ?? LlmClient(),
        _providedIterationService = iterationService {
    character = appState.characterById(chat.characterId);
    _restoreRuntimeState();
  }

  final AppState appState;
  ChatSession chat;
  final LlmClient _client;

  /// 插件管理器（可空：Web 端或无插件场景下不传）。
  ///
  /// 有插件注册了拦截器时，生成前后会各走一遍拦截链。
  final PluginManager? plugins;

  final IterationService? _providedIterationService;

  /// 自动迭代用的服务（默认复用本运行时的 LlmClient）。
  late final IterationService _iterationService = _providedIterationService ??
      IterationService(store: appState.iterations, client: _client);

  dynamic character;

  /// 正在流式接收的文本（null 表示空闲）。
  String? streamingText;
  bool isGenerating = false;
  String? error;
  TokenUsage? lastUsage;
  int lastPromptTokens = 0;

  /// 自动迭代是否正在跑（后台任务，不阻塞对话）。
  bool autoIterating = false;

  /// 最近一次自动迭代的结果提示（供界面显示，可清空）。
  String? autoIterationNotice;

  /// 上一次自动迭代失败的原因（静默记录，不打断对话）。
  String? autoIterationError;

  /// 额度告警提示（接近上限时显示，不影响正常对话）。
  String? quotaWarning;

  /// 最近一次构建的提示词（用于检查器）。
  BuiltPrompt? lastBuiltPrompt;

  /// 世界书运行时状态。
  final Map<String, WorldInfoRuntimeState> worldRuntime = <String, WorldInfoRuntimeState>{};

  /// 会话级变量（宏 {{setvar}} 写入）。
  final Map<String, String> chatVariables = <String, String>{};

  StreamSubscription<GenerationChunk>? _subscription;
  final Tokenizer _tokenizer = Tokenizer();
  final MacroEngine _macro = MacroEngine();

  /// 当前可用的用户人格名。
  String get userName => appState.activePersona?.name ?? appState.settings.userName;

  /// 角色名。
  String get charName => (character?.name as String?) ?? chat.characterName;

  // ---------- 发送 ----------

  /// 发送一条用户消息并触发生成。
  Future<void> sendMessage(String text, {bool triggerGeneration = true}) async {
    final content = text.trim();
    if (content.isEmpty) return;

    final processed = applyRegex(
      content,
      RegexTarget.userInput,
      userName: userName,
      charName: charName,
    );

    final now = DateTime.now().millisecondsSinceEpoch;
    chat.messages.add(ChatMessage(
      id: 'msg_$now',
      role: MessageRole.user,
      content: processed,
      name: userName,
      sendDate: now,
    ));
    chat.touch();
    await appState.saveChat(chat);
    notifyListeners();

    if (triggerGeneration) {
      await generate();
    }
  }

  /// 生成一条回复。
  ///
  /// 内部是个循环：模型如果调用了工具（联网搜索等），就把结果喂回去
  /// **再跑一轮**，直到它给出不调用工具的最终回复，或者到达轮次上限。
  /// 一次 `generate()` 期间 `isGenerating` 一直为 true，界面上的转圈不会闪。
  Future<void> generate({
    bool continueMode = false,
    bool impersonate = false,
    bool quiet = false,
  }) async {
    if (isGenerating) return;
    final startedAt = DateTime.now().millisecondsSinceEpoch;
    isGenerating = true;
    error = null;
    streamingText = '';
    notifyListeners();

    final connection = appState.activeConnection;
    if (connection == null) {
      error = '尚未配置 API 连接，请先在设置中添加。';
      isGenerating = false;
      notifyListeners();
      return;
    }

    // 发请求之前先看额度：宁可拦住，也别让用户一觉醒来发现额度没了。
    if (!await _passesQuota(connection)) {
      isGenerating = false;
      streamingText = null;
      notifyListeners();
      return;
    }

    var round = 0;
    try {
      while (true) {
        final needsAnotherRound = await _generatePass(
          connection,
          continueMode: round == 0 && continueMode,
          impersonate: impersonate,
          quiet: quiet,
        );
        if (!needsAnotherRound) break;
        round++;
        if (round > kMaxToolRounds) break;
        // 下一轮重新流式输出，先把上一轮的残留清掉
        streamingText = '';
        notifyListeners();
      }
    } catch (e) {
      error = e.toString();
    } finally {
      isGenerating = false;
      streamingText = null;
      await _subscription?.cancel();
      _subscription = null;
      await _recordUsage(connection, startedAt);
      notifyListeners();
    }
  }

  /// 单轮生成。返回 true 表示「模型调了工具，需要再来一轮」。
  Future<bool> _generatePass(
    ConnectionProfile connection, {
    bool continueMode = false,
    bool impersonate = false,
    bool quiet = false,
  }) async {
    try {
      final preset = appState.activePreset;
      final persona = appState.activePersona;
      final books = appState.worldBooksFor(chat, character);
      final builder = PromptBuilder(macroEngine: _macro);

      // 群聊：计算下一位发言者并注入提示
      final groupNudge = _buildGroupNudge(continueMode: continueMode);

      final built = builder.build(
        character: character,
        preset: preset,
        chat: chat,
        persona: persona,
        worldBooks: books,
        authorNote: _authorNoteFromSettings(),
        userName: userName,
        maxContextTokens: connection.maxContextTokens,
        modelName: connection.model,
        runtimeState: worldRuntime,
        continueMode: continueMode,
        assistantPrefill: impersonate
            ? null
            : (groupNudge.isNotEmpty ? groupNudge : preset.assistantPrefill),
      );

      // 插件提示词拦截：在所有内容（含世界书、宏）都组装完之后改写。
      // 放在这里而不是 builder 内部，是因为插件看到的是「真正要发出去的文本」。
      final intercepted = _injectToolInstructions(await _applyPromptHandlers(built));
      lastBuiltPrompt = intercepted;
      lastPromptTokens = intercepted.totalTokens;

      // 更新世界书运行时状态
      final turn = chat.messages.length;
      for (final a in built.activations) {
        final state = worldRuntime.putIfAbsent(a.entry.id, () => WorldInfoRuntimeState());
        if (state.firstSeenTurn < 0) state.firstSeenTurn = turn;
        state.lastActivatedTurn = turn;
        state.activationCount++;
      }

      final request = GenerationRequest(
        messages: intercepted.messages,
        connection: connection,
        samplers: preset.samplers,
        maxTokens: connection.maxResponseTokens,
        stopStrings: _buildStopStrings(preset, connection, impersonate),
        stream: connection.streaming && appState.settings.streaming,
        prefixText: continueMode ? _lastAssistantContent() : '',
      );

      final buffer = StringBuffer();
      final completer = Completer<void>();

      _subscription = _client.stream(request).listen(
        (chunk) {
          if (chunk.error != null) {
            error = chunk.error;
            completer.completeIfNot();
            return;
          }
          if (chunk.text.isNotEmpty) {
            buffer.write(chunk.text);
            streamingText = buffer.toString();
            notifyListeners();
          }
          if (chunk.usage != null) {
            lastUsage = chunk.usage;
          }
          if (chunk.done) {
            completer.completeIfNot();
          }
        },
        onError: (Object e) {
          error = e.toString();
          completer.completeIfNot();
        },
        onDone: () {
          completer.completeIfNot();
        },
        cancelOnError: true,
      );

      await completer.future;
      await _subscription?.cancel();
      _subscription = null;

      final raw = buffer.toString();
      if (error != null && raw.trim().isEmpty) {
        return false;
      }

      // 工具调用解析放在后处理之前：模型可能把工具块写进代码围栏里，
      // 先让输出拦截器和正则改一遍再解析，很容易把块改坏。
      final parsed = parseToolCalls(raw);
      if (parsed.hasCalls && _canUseTools) {
        final handled = await _runToolCalls(parsed.calls, impersonate: impersonate);
        if (handled) {
          // 把这一轮里除了工具块之外的话也留下来，用户能看到模型在干什么
          final narration = await _postProcessAsync(parsed.text, impersonate: impersonate);
          if (narration.trim().isNotEmpty) {
            _appendAssistantMessage(narration, impersonate: impersonate, quiet: quiet);
          }
          return true;
        }
      }

      final cleaned = await _postProcessAsync(raw, impersonate: impersonate);
      if (cleaned.trim().isNotEmpty) {
        _appendAssistantMessage(cleaned, impersonate: impersonate, quiet: quiet);
      }
      return false;
    } catch (e) {
      error = e.toString();
      return false;
    } finally {
      await _subscription?.cancel();
      _subscription = null;
    }
  }

  // ---------- 工具调用 ----------

  /// 单次生成里最多跑几轮工具。再多就是模型在绕圈了。
  static const int kMaxToolRounds = 3;

  /// 当前有没有可用工具（没有就完全不走工具逻辑）。
  bool get _canUseTools => plugins?.hasTools ?? false;

  /// 执行模型请求的工具，并把结果写进对话（system 消息，会进下一轮提示词）。
  ///
  /// 返回 true 表示「至少有一个工具真的执行了」，调用方据此决定再跑一轮。
  Future<bool> _runToolCalls(List<ToolCall> calls, {required bool impersonate}) async {
    final manager = plugins;
    if (manager == null) return false;

    var handled = false;
    for (final call in calls) {
      final now = DateTime.now().millisecondsSinceEpoch;
      // 调用记录：让用户看见 AI 到底查了什么
      chat.messages.add(ChatMessage(
        id: 'tool_${now}_${call.name}',
        role: MessageRole.system,
        content: '调用工具 ${call.name}'
            '${call.hasArgs ? "：${_toolArgsSummary(call)}" : ""}',
        sendDate: now,
        extra: <String, dynamic>{
          'tool': 'call',
          'toolName': call.name,
          'args': call.args,
        },
      ));

      if (call.parseError.isNotEmpty) {
        _appendToolResult(
          call.name,
          '参数解析失败（${call.parseError}）。请用合法 JSON 重新调用，例如 {"query": "关键词"}。',
          ok: false,
        );
        handled = true;
        continue;
      }

      final result = await manager.invokeTool(call.name, call.args);
      _appendToolResult(
        call.name,
        result.ok ? result.text : '工具执行失败：${result.error}',
        ok: result.ok,
      );
      handled = true;
    }

    if (handled) {
      chat.touch();
      await appState.saveChat(chat);
      notifyListeners();
    }
    return handled;
  }

  void _appendToolResult(String toolName, String text, {required bool ok}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    chat.messages.add(ChatMessage(
      id: 'toolres_${now}_$toolName',
      role: MessageRole.system,
      content: formatToolResultForModel(toolName: toolName, result: text),
      sendDate: now,
      extra: <String, dynamic>{
        'tool': 'result',
        'toolName': toolName,
        'ok': ok,
      },
    ));
  }

  /// 给用户看的一句话参数摘要（太长就截断）。
  String _toolArgsSummary(ToolCall call) {
    if (call.args.isEmpty) return call.rawArgs;
    final text = call.args.entries
        .map((e) => '${e.key}=${e.value}')
        .join('，');
    return text.length > 80 ? '${text.substring(0, 80)}…' : text;
  }

  /// 重新生成最后一条回复（保留为 swipe 候选）。
  Future<void> regenerate() async {
    if (isGenerating) return;
    if (chat.messages.isEmpty) return;
    final last = chat.messages.last;
    if (last.isUser) {
      await generate();
      return;
    }
    // 移除最后一条助手消息，重新生成
    if (last.isAssistant) {
      chat.messages.removeLast();
      notifyListeners();
    }
    await generate();
  }

  /// 生成一条 swipe 候选。
  Future<void> swipeGenerate() async {
    if (isGenerating) return;
    final target = _lastAssistantMessage();
    if (target == null) {
      await generate();
      return;
    }
    isGenerating = true;
    error = null;
    streamingText = '';
    notifyListeners();

    final connection = appState.activeConnection;
    if (connection == null) {
      error = '尚未配置 API 连接。';
      isGenerating = false;
      streamingText = null;
      notifyListeners();
      return;
    }

    try {
      final preset = appState.activePreset;
      // 历史中排除最后一条助手消息，以便生成新的候选
      final history = chat.messages.sublist(0, chat.messages.length - 1);
      final builder = PromptBuilder(macroEngine: _macro);
      final built = builder.build(
        character: character,
        preset: preset,
        chat: chat,
        persona: appState.activePersona,
        worldBooks: appState.worldBooksFor(chat, character),
        authorNote: _authorNoteFromSettings(),
        userName: userName,
        overrideHistory: history,
        maxContextTokens: connection.maxContextTokens,
        modelName: connection.model,
        runtimeState: worldRuntime,
      );

      final intercepted = await _applyPromptHandlers(built);

      final request = GenerationRequest(
        messages: intercepted.messages,
        connection: connection,
        samplers: preset.samplers,
        maxTokens: connection.maxResponseTokens,
        stopStrings: _buildStopStrings(preset, connection, false),
        stream: connection.streaming && appState.settings.streaming,
      );

      final buffer = StringBuffer();
      final completer = Completer<void>();
      _subscription = _client.stream(request).listen(
        (chunk) {
          if (chunk.error != null) {
            error = chunk.error;
            completer.completeIfNot();
            return;
          }
          if (chunk.text.isNotEmpty) {
            buffer.write(chunk.text);
            streamingText = buffer.toString();
            notifyListeners();
          }
          if (chunk.done) completer.completeIfNot();
        },
        onError: (Object e) {
          error = e.toString();
          completer.completeIfNot();
        },
        onDone: () => completer.completeIfNot(),
        cancelOnError: true,
      );
      await completer.future;
      await _subscription?.cancel();
      _subscription = null;

      // 候选生成不走工具循环，但要把模型硬写出来的工具块剔掉，
      // 否则它会被当成正文存进 swipe。
      final swipeRaw = parseToolCalls(buffer.toString()).text;
      final cleaned = await _postProcessAsync(swipeRaw, impersonate: false);
      if (cleaned.trim().isNotEmpty) {
        target.addSwipe(cleaned);
        chat.touch();
        await appState.saveChat(chat);
      }
    } catch (e) {
      error = e.toString();
    } finally {
      isGenerating = false;
      streamingText = null;
      notifyListeners();
    }
  }

  /// 停止生成。
  void stop() {
    _subscription?.cancel();
    _subscription = null;
    if (!isGenerating) return;
    final partial = streamingText;
    isGenerating = false;
    streamingText = null;
    notifyListeners();
    if (partial != null && partial.trim().isNotEmpty) {
      // 输出拦截器是异步的，不能阻塞 UI 线程，所以放到微任务里收尾。
      unawaited(_finishStopped(partial));
    }
  }

  Future<void> _finishStopped(String partial) async {
    final cleaned = await _postProcessAsync(partial, impersonate: false);
    if (cleaned.trim().isNotEmpty) {
      _appendAssistantMessage(cleaned, impersonate: false, quiet: false);
      notifyListeners();
    }
  }

  // ---------- 消息操作 ----------

  Future<void> editMessage(String messageId, String newContent) async {
    final index = chat.messages.indexWhere((m) => m.id == messageId);
    if (index < 0) return;
    final msg = chat.messages[index];
    msg.setContent(newContent);
    msg.isEdited = true;
    chat.touch();
    await appState.saveChat(chat);
    notifyListeners();
  }

  Future<void> deleteMessage(String messageId) async {
    chat.messages.removeWhere((m) => m.id == messageId);
    chat.touch();
    await appState.saveChat(chat);
    notifyListeners();
  }

  Future<void> toggleMessageHidden(String messageId) async {
    final index = chat.messages.indexWhere((m) => m.id == messageId);
    if (index < 0) return;
    chat.messages[index].hidden = !chat.messages[index].hidden;
    chat.touch();
    await appState.saveChat(chat);
    notifyListeners();
  }

  Future<void> nextSwipe(String messageId) async {
    final index = chat.messages.indexWhere((m) => m.id == messageId);
    if (index < 0) return;
    if (chat.messages[index].nextSwipe()) {
      chat.touch();
      await appState.saveChat(chat);
      notifyListeners();
    }
  }

  Future<void> prevSwipe(String messageId) async {
    final index = chat.messages.indexWhere((m) => m.id == messageId);
    if (index < 0) return;
    if (chat.messages[index].prevSwipe()) {
      chat.touch();
      await appState.saveChat(chat);
      notifyListeners();
    }
  }

  /// 从某条消息处分叉出新对话。
  Future<ChatSession?> branchFrom(String messageId) async {
    final index = chat.messages.indexWhere((m) => m.id == messageId);
    if (index < 0) return null;
    final newId = 'chat_${DateTime.now().millisecondsSinceEpoch}';
    final branched = chat.fork(newId, upToIndex: index);
    await appState.saveChat(branched);
    return branched;
  }

  /// 插入一条消息。
  Future<void> insertMessage(int index, ChatMessage message) async {
    chat.messages.insert(index.clamp(0, chat.messages.length), message);
    chat.touch();
    await appState.saveChat(chat);
    notifyListeners();
  }

  /// 插入一条「图片消息」。
  ///
  /// `content` 刻意留空：`PromptBuilder` 会把空内容的消息排除在提示词之外
  /// （见 prompt_builder 的 `visibleHistory` 过滤），所以图片不会污染上下文，
  /// 但仍会显示在对话里。要让 AI 知道「发过一张图」，由调用方在 content 里
  /// 补一句描述即可。
  Future<void> insertImageMessage({
    required String imagePath,
    String prompt = '',
    String description = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    chat.messages.add(ChatMessage(
      id: 'msg_img_$now',
      role: MessageRole.assistant,
      content: description,
      name: charName,
      sendDate: now,
      extra: <String, dynamic>{
        'kind': 'image',
        'imagePath': imagePath,
        if (prompt.isNotEmpty) 'imagePrompt': prompt,
      },
    ));
    chat.touch();
    await appState.saveChat(chat);
    notifyListeners();
  }

  // ---------- 内部工具 ----------

  void _appendAssistantMessage(String content, {required bool impersonate, required bool quiet}) {
    final now = DateTime.now().millisecondsSinceEpoch;

    // 群聊：解析实际发言者
    String speaker = charName;
    String body = content;
    if (chat.groupId != null && !impersonate) {
      final scheduler = _groupScheduler;
      if (scheduler != null) {
        final parsed = scheduler.parseSpeakerFromResponse(content, fallback: _pendingGroupSpeaker);
        if (parsed != null) {
          speaker = parsed;
          body = scheduler.stripSpeakerPrefix(content, parsed);
          scheduler.recordSpeaker(parsed);
        }
      }
    }
    _pendingGroupSpeaker = null;

    chat.messages.add(ChatMessage(
      id: 'msg_$now',
      role: impersonate ? MessageRole.user : MessageRole.assistant,
      content: body,
      name: impersonate ? userName : speaker,
      sendDate: now,
      extra: quiet ? <String, dynamic>{'quiet': true} : <String, dynamic>{},
    ));
    chat.touch();

    // 轮数计数器必须在 saveChat 之前更新，否则重启后进度会丢。
    // 冒名（impersonate）产生的是用户消息，不算角色发言，不推进计数。
    final turns = impersonate ? _autoIterationTurns() : _bumpAutoIterationTurn();
    appState.saveChat(chat);

    if (!impersonate) {
      unawaited(_maybeAutoIterate(turns));
    }
  }

  // ---------- 自动迭代 ----------

  int _autoIterationTurns() =>
      (chat.metadata['autoIterationTurns'] as num?)?.toInt() ?? 0;

  int _bumpAutoIterationTurn() {
    final next = _autoIterationTurns() + 1;
    chat.metadata['autoIterationTurns'] = next;
    return next;
  }

  /// 判断是否该自动迭代；该跑就静默跑一次。
  ///
  /// 设计要点：
  /// - **不打断对话**：失败只写 `autoIterationError`，不弹错误横幅；
  /// - **仍然留记录**：`IterationService` 自己会把失败记录落盘，历史里能看到；
  /// - **额度先扣后用**：只有真正发出了模型请求才消耗今日额度。
  Future<void> _maybeAutoIterate(int turnsSinceLast) async {
    final settings = appState.settings;
    final today = autoIterationDayKey(DateTime.now());
    final usedToday = settings.autoIterationDayKey == today ? settings.autoIterationDayCount : 0;

    final decision = decideAutoIteration(
      enabled: settings.autoIterationEnabled,
      everyTurns: settings.autoIterationEveryTurns,
      turnsSinceLast: turnsSinceLast,
      maxPerDay: settings.autoIterationMaxPerDay,
      usedToday: usedToday,
      busy: autoIterating || isGenerating,
    );
    if (!decision.shouldRun) return;

    final card = appState.characterById(chat.characterId);
    final connection = appState.activeConnection;
    if (card == null || connection == null) return;

    autoIterating = true;
    autoIterationError = null;
    notifyListeners();
    try {
      final instruction = settings.autoIterationInstruction.trim();
      final outcome = await _iterationService.run(
        character: card,
        request: IterationRequest(
          instruction: instruction.isEmpty ? kDefaultAutoIterationInstruction : instruction,
          targetFields: const <String>[],
          creativity: 0.55,
          maxFields: 3,
        ),
        connection: connection,
        source: IterationSource.auto,
      );

      // 无论成功失败，轮数归零：否则失败后每次发言都会重试，额度会被吃光。
      chat.metadata['autoIterationTurns'] = 0;

      if (outcome.ok && outcome.updatedCharacter != null) {
        await appState.updateCharacter(outcome.updatedCharacter!);
        character = appState.characterById(chat.characterId);
        autoIterationNotice = '自动迭代完成：${outcome.message}';
      } else if (outcome.error.isNotEmpty) {
        autoIterationError = outcome.error;
        autoIterationNotice = null;
      } else {
        autoIterationNotice = '自动迭代：${outcome.message}';
      }

      // 只有真的调过模型才扣额度（无变更也算调过）。
      if (outcome.record != null) {
        _consumeAutoIterationQuota(today);
      }
    } catch (e) {
      autoIterationError = e.toString();
    } finally {
      autoIterating = false;
      await appState.saveChat(chat);
      notifyListeners();
    }
  }

  void _consumeAutoIterationQuota(String today) {
    final settings = appState.settings;
    final quota = AutoIterationQuota(
      dayKey: settings.autoIterationDayKey,
      count: settings.autoIterationDayCount,
    ).consumed(today);
    settings.autoIterationDayKey = quota.dayKey;
    settings.autoIterationDayCount = quota.count;
    unawaited(appState.saveSettings());
  }

  /// 今日剩余可自动迭代次数（-1 表示不限制）。
  int get autoIterationRemainingToday {
    final settings = appState.settings;
    if (settings.autoIterationMaxPerDay <= 0) return -1;
    final today = autoIterationDayKey(DateTime.now());
    final used = settings.autoIterationDayKey == today ? settings.autoIterationDayCount : 0;
    final left = settings.autoIterationMaxPerDay - used;
    return left < 0 ? 0 : left;
  }

  // ---------- 工具调用 ----------

  /// 把「可用工具」说明塞进系统提示词段。
  ///
  /// 插在系统段末尾（第一条非 system 消息之前）而不是最前面：
  /// 放最后更贴近模型此刻要做的事，又不会打乱角色设定与越狱提示的先后。
  BuiltPrompt _injectToolInstructions(BuiltPrompt built) {
    final manager = plugins;
    if (manager == null) return built;
    final block = manager.buildToolInstructions();
    if (block.trim().isEmpty) return built;

    final messages = List<BuiltPromptMessage>.from(built.messages);
    var index = messages.indexWhere((m) => m.role != 'system');
    if (index < 0) index = messages.length;
    messages.insert(
      index,
      BuiltPromptMessage(
        role: 'system',
        content: block,
        source: '可用工具',
        isSystemPrompt: false,
      ),
    );
    return BuiltPrompt(
      messages: messages,
      totalTokens: built.totalTokens,
      activations: built.activations,
      trimmedMessages: built.trimmedMessages,
      droppedMessages: built.droppedMessages,
      systemPromptUsed: built.systemPromptUsed,
    );
  }

  // ---------- 插件拦截 ----------

  /// 对构建好的提示词跑一遍插件的提示词处理器。
  ///
  /// 没有插件注册处理器时**原样返回**（不复制、不 await），
  /// 保证没装插件时的行为与以前完全一致。
  Future<BuiltPrompt> _applyPromptHandlers(BuiltPrompt built) async {
    final manager = plugins;
    if (manager == null || !manager.hasPromptHandlers) return built;

    final context = <String, dynamic>{
      'stage': 'prompt',
      'characterId': chat.characterId,
      'characterName': charName,
      'userName': userName,
      'chatId': chat.id,
      'messageCount': built.messages.length,
    };

    final rewritten = <BuiltPromptMessage>[];
    var changed = false;
    for (final message in built.messages) {
      try {
        final out = await manager.applyPromptHandlers(message.content, <String, dynamic>{
          ...context,
          'role': message.role,
          'source': message.source,
          'isSystemPrompt': message.isSystemPrompt,
        });
        if (out != message.content) {
          changed = true;
          rewritten.add(BuiltPromptMessage(
            role: message.role,
            content: out,
            source: message.source.isEmpty ? 'plugin' : '${message.source}+plugin',
            isSystemPrompt: message.isSystemPrompt,
            name: message.name,
          ));
        } else {
          rewritten.add(message);
        }
      } catch (_) {
        // 单个插件出错不能弄坏整次生成，保留原文继续。
        rewritten.add(message);
      }
    }

    if (!changed) return built;
    return BuiltPrompt(
      messages: rewritten,
      totalTokens: built.totalTokens,
      activations: built.activations,
      trimmedMessages: built.trimmedMessages,
      droppedMessages: built.droppedMessages,
      systemPromptUsed: built.systemPromptUsed,
    );
  }

  // ---------- 额度与统计 ----------

  /// 额度够不够发这次请求。
  ///
  /// 检查本身出错时放行——统计/额度是辅助功能，不能因为查不到用量就把人挡在门外。
  Future<bool> _passesQuota(ConnectionProfile connection) async {
    try {
      final decision = await appState.quota.check(
        connection.model,
        estimatedTokens: connection.maxResponseTokens,
      );
      if (!decision.allowed) {
        error = _quotaMessage(decision);
        quotaWarning = null;
        return false;
      }
      quotaWarning = decision.isWarning ? _quotaMessage(decision) : null;
      return true;
    } catch (_) {
      return true;
    }
  }

  String _quotaMessage(QuotaDecision decision) {
    final status = decision.status;
    final scope = status.scope == QuotaScope.model
        ? 'quota.scopeModel'.tr(args: <String>[status.model])
        : 'quota.scopeGlobal'.tr();
    final period = status.period == QuotaPeriod.monthly
        ? 'quota.periodThisMonth'.tr()
        : 'quota.periodToday'.tr();
    final used = formatTokenCount(status.usedTokens);
    final limit = formatTokenCount(status.limitTokens);

    if (!decision.allowed) {
      return 'quota.exhausted'.tr(args: <String>[period, scope, used, limit]);
    }
    final percent = '${(status.ratio * 100).round()}';
    return 'quota.warning'.tr(args: <String>[period, scope, percent, used, limit]);
  }

  /// 把这次调用的用量记进统计。
  ///
  /// 失败也不抛：统计写不进去不该让用户看到报错。
  Future<void> _recordUsage(ConnectionProfile connection, int startedAt) async {
    final usage = lastUsage;
    final promptTokens = usage?.promptTokens ?? lastPromptTokens;
    final completionTokens = usage?.completionTokens ?? 0;
    final totalTokens = usage?.totalTokens ?? (promptTokens + completionTokens);
    if (totalTokens <= 0) return;

    final now = DateTime.now();
    final pricing = appState.settings.modelPrices[connection.model];
    try {
      await appState.usage.record(UsageRecord(
        ts: now.millisecondsSinceEpoch,
        day: UsageClock.dayKey(now),
        month: UsageClock.monthKey(now),
        provider: connection.backend.name,
        model: connection.model,
        promptTokens: promptTokens,
        completionTokens: completionTokens,
        totalTokens: totalTokens,
        costMicros: pricing?.costMicros(
              promptTokens: promptTokens,
              completionTokens: completionTokens,
            ) ??
            0,
        durationMs: now.millisecondsSinceEpoch - startedAt,
        kind: UsageKind.chat,
        ok: error == null,
      ));
    } catch (_) {
      // 统计失败静默忽略
    }
  }

  /// 对 AI 输出跑一遍插件的输出处理器。
  Future<String> _postProcessAsync(String raw, {required bool impersonate}) async {    final text = _postProcess(raw, impersonate: impersonate);
    final manager = plugins;
    if (manager == null || !manager.hasOutputHandlers) return text;
    try {
      return await manager.applyOutputHandlers(text, <String, dynamic>{
        'stage': 'output',
        'characterId': chat.characterId,
        'characterName': charName,
        'userName': userName,
        'chatId': chat.id,
        'impersonate': impersonate,
      });
    } catch (_) {
      return text;
    }
  }

  /// 群聊调度器（非群聊返回 null）。
  GroupTurnScheduler? get _groupScheduler {
    if (chat.groupId == null) return null;
    final members = _groupMemberNames();
    if (members.isEmpty) return null;
    return GroupTurnScheduler(
      members: members,
      strategy: (chat.metadata['activationStrategy'] ?? 'natural').toString(),
      allowSelfResponse: chat.metadata['allowSelfResponse'] == true,
    );
  }

  /// 群聊成员名字列表。
  List<String> _groupMemberNames() {
    final raw = chat.metadata['groupMembers'];
    if (raw is! List) return <String>[];
    return raw
        .map((id) => appState.characterById(id.toString())?.name)
        .whereType<String>()
        .toList();
  }

  /// 本次生成预期的发言者（群聊用）。
  String? _pendingGroupSpeaker;

  /// 构建群聊发言提示；非群聊返回空串。
  String _buildGroupNudge({required bool continueMode}) {
    final scheduler = _groupScheduler;
    if (scheduler == null) return '';

    String? lastSpeaker;
    for (var i = chat.messages.length - 1; i >= 0; i--) {
      final m = chat.messages[i];
      if (m.isAssistant && !m.hidden) {
        lastSpeaker = m.name.isNotEmpty ? m.name : null;
        break;
      }
    }

    final next = scheduler.nextSpeaker(lastSpeaker: lastSpeaker);
    _pendingGroupSpeaker = next;
    return scheduler.buildGroupNudge(
      userName: userName,
      nextSpeaker: next,
      lastSpeaker: lastSpeaker,
    );
  }

  String _postProcess(String raw, {required bool impersonate}) {
    var text = raw;
    // 去掉常见的角色前缀
    final prefixes = <String>[
      '$charName: ',
      '${charName.toLowerCase()}: ',
      '$userName: ',
      'assistant: ',
    ];
    if (!impersonate) {
      for (final p in prefixes) {
        if (text.startsWith(p)) {
          text = text.substring(p.length);
          break;
        }
      }
    }
    text = applyRegex(text, RegexTarget.aiOutput, userName: userName, charName: charName);
    return text.trim();
  }

  /// 应用正则脚本。
  String applyRegex(String text, RegexTarget target, {String userName = '', String charName = ''}) {
    if (!appState.settings.regexGlobalEnabled) return text;
    var result = text;
    final scripts = appState.regexList.where((s) => s.appliesTo(target)).toList();
    for (final script in scripts) {
      if (script.findRegex.trim().isEmpty) continue;
      try {
        final regex = script.buildRegExp();
        var replacement = script.replaceString;
        if (script.substituteRegex == 1) {
          final ctx = MacroContext(userName: userName, charName: charName);
          replacement = _macro.expand(replacement, ctx);
        }
        // 支持 {{match}} 与 $1 形式的分组引用
        result = result.replaceAllMapped(regex, (match) {
          var out = replacement;
          out = out.replaceAll('{{match}}', match.group(0) ?? '');
          for (var i = 1; i <= match.groupCount; i++) {
            out = out.replaceAll('\$$i', match.group(i) ?? '');
          }
          return out;
        });
      } catch (_) {
        // 单条正则失败不影响整体
      }
    }
    for (final script in scripts) {
      for (final trim in script.trimStrings) {
        if (trim.isNotEmpty) result = result.replaceAll(trim, '');
      }
    }
    return result;
  }

  List<String> _buildStopStrings(Preset preset, dynamic connection, bool impersonate) {
    if (!preset.useStopStrings) return preset.samplers.stopStrings;
    final stops = <String>[...preset.samplers.stopStrings];
    if (!impersonate) {
      stops.add('\n$userName:');
      stops.add('\n$charName:');
      stops.add('\nUser:');
    } else {
      stops.add('\n$charName:');
    }
    return stops.where((s) => s.isNotEmpty).toList();
  }

  String _lastAssistantContent() {
    for (var i = chat.messages.length - 1; i >= 0; i--) {
      if (chat.messages[i].isAssistant) return chat.messages[i].content;
    }
    return '';
  }

  ChatMessage? _lastAssistantMessage() {
    for (var i = chat.messages.length - 1; i >= 0; i--) {
      if (chat.messages[i].isAssistant) return chat.messages[i];
    }
    return null;
  }

  AuthorNote? _authorNoteFromSettings() {
    final raw = appState.settings.extensionSettings['authorNote'];
    if (raw is Map) {
      return AuthorNote.fromJson(Map<String, dynamic>.from(raw));
    }
    return null;
  }

  void _restoreRuntimeState() {
    final raw = chat.metadata['worldRuntime'];
    if (raw is Map) {
      raw.forEach((key, value) {
        if (value is Map) {
          worldRuntime[key.toString()] = WorldInfoRuntimeState.fromJson(
            Map<String, dynamic>.from(value),
          );
        }
      });
    }
    final vars = chat.metadata['variables'];
    if (vars is Map) {
      vars.forEach((key, value) {
        chatVariables[key.toString()] = value.toString();
      });
    }
  }

  /// 持久化运行时状态到对话元数据。
  Future<void> persistRuntime() async {
    chat.metadata['worldRuntime'] = worldRuntime.map((k, v) => MapEntry(k, v.toJson()));
    chat.metadata['variables'] = chatVariables;
    await appState.saveChat(chat);
  }

  /// 估算当前上下文的 token 数。
  int estimateContextTokens() {
    var total = 0;
    for (final m in chat.messages) {
      total += _tokenizer.count(m.content) + 4;
    }
    return total;
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _client.dispose();
    super.dispose();
  }
}

extension on Completer<void> {
  void completeIfNot() {
    if (!isCompleted) complete();
  }
}
