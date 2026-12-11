import 'dart:async';

import 'package:http/http.dart' as http;

import '../../state/app_state.dart';
import '../iteration/iteration_engine.dart';
import '../iteration/iteration_service.dart';
import '../iteration/iteration_record.dart';
import '../media/imagegen/image_gen_service.dart';
import '../media/speech_service.dart';
import '../media/sprite_renderer.dart';
import '../models/character.dart';
import '../models/chat.dart';
import '../models/settings.dart';
import '../search/search_service.dart';
import 'plugin_host_api.dart';
import 'plugin_log.dart';
import 'plugin_manifest.dart';
import 'plugin_permissions.dart';

/// 宿主 API 的真实实现：把插件调用转成 [AppState] 操作。
///
/// 每一个方法第一行都是权限校验，这是安全模型的核心。
class PluginHostImpl implements PluginHostApi {
  PluginHostImpl({
    required this.manifest,
    required this.appState,
    this.llmConnection,
    this.speech = const NullSpeechService(),
    this.imageGen,
    this.onNotify,
    this.onClipboardWrite,
    this.onClipboardRead,
    this.iterationService,
    this.search,
  }) : guard = PluginPermissionGuard.fromManifest(manifest);

  final PluginManifest manifest;
  final AppState appState;

  /// 调用 LLM 用的连接（可为空，此时 callLlm 不可用）。
  final ConnectionProfile? llmConnection;

  /// 语音服务（默认空实现）。
  final SpeechSynthesisService speech;

  /// 生图服务（为空表示宿主未接入生图）。
  final ImageGenService? imageGen;

  /// 通知回调（由 UI 注入）。
  final Future<void> Function(String title, String message)? onNotify;

  /// 剪贴板写入回调。
  final Future<void> Function(String text)? onClipboardWrite;

  /// 剪贴板读取回调。
  final Future<String> Function()? onClipboardRead;

  /// 迭代服务（为空时插件无法触发迭代）。
  final IterationService? iterationService;

  /// 联网搜索服务（为空时插件无法搜索）。
  final SearchService? search;

  @override
  final PluginPermissionGuard guard;

  @override
  String get pluginId => manifest.id;

  final List<String> _registeredHandlers = <String>[];
  final List<String> _registeredCommands = <String>[];
  final List<PluginTool> _registeredTools = <PluginTool>[];

  /// 宿主侧日志。
  ///
  /// 以前这里只有一个 `List<String>`，而且**只有插件的 `soulforge.log()`
  /// 会往里写**：宿主自己发现的失败（权限拒绝、搜索服务没接、HTTP 报错）
  /// 全都只往返回值里塞，用户点「日志」看到的是空白，只能靠猜。
  final PluginLogBuffer _log = PluginLogBuffer();

  /// 插件运行日志（纯文本，兼容老接口）。
  List<String> get logs => _log.lines;

  /// 结构化日志（UI 用来分级筛选）。
  List<PluginLogEntry> get logEntries => _log.entries;

  // ---------- 角色 ----------

  @override
  Future<List<PluginCharacterInfo>> listCharacters() async {
    guard.require(PluginPermission.readCharacters);
    return appState.characterList.map(PluginCharacterInfo.fromCard).toList();
  }

  @override
  Future<PluginCharacterInfo?> getCharacter(String id) async {
    guard.require(PluginPermission.readCharacters);
    final card = appState.characterById(id);
    return card == null ? null : PluginCharacterInfo.fromCard(card);
  }

  @override
  Future<bool> updateCharacterField(String id, String field, String value) async {
    guard.require(PluginPermission.writeCharacters);
    final card = appState.characterById(id);
    if (card == null) return false;
    if (!CharacterFields.all.contains(field)) {
      throw ArgumentError('未知字段: $field');
    }
    final engine = IterationEngine();
    final updated = _applyField(engine, card, field, value);
    await appState.updateCharacter(updated);
    return true;
  }

  CharacterCard _applyField(IterationEngine engine, CharacterCard card, String field, String value) {
    // 复用迭代引擎的字段写入逻辑，保证语义一致
    return engine.apply(card, <FieldChange>[
      FieldChange(field: field, before: '', after: value),
    ]);
  }

  @override
  Future<PluginCharacterInfo?> createCharacter(Map<String, dynamic> data) async {
    guard.require(PluginPermission.writeCharacters);
    final now = DateTime.now().microsecondsSinceEpoch;
    final card = CharacterCard(
      id: 'char_$now',
      name: (data['name'] ?? '新角色').toString(),
      description: (data['description'] ?? '').toString(),
      personality: (data['personality'] ?? '').toString(),
      scenario: (data['scenario'] ?? '').toString(),
      firstMessage: (data['firstMessage'] ?? '').toString(),
      messageExample: (data['messageExample'] ?? '').toString(),
      tags: (data['tags'] is List)
          ? (data['tags'] as List).map((e) => e.toString()).toList()
          : <String>[],
    );
    await appState.addCharacter(card);
    return PluginCharacterInfo.fromCard(card);
  }

  // ---------- 对话 ----------

  @override
  Future<List<PluginChatInfo>> listChats(String characterId) async {
    guard.require(PluginPermission.readChats);
    return appState.chatsFor(characterId).map(PluginChatInfo.fromSession).toList();
  }

  @override
  Future<List<PluginMessageInfo>> getChatMessages(String chatId, {int limit = 50}) async {
    guard.require(PluginPermission.readChats);
    for (final chat in appState.chatList) {
      if (chat.id == chatId) {
        final slice = chat.messages.length > limit
            ? chat.messages.sublist(chat.messages.length - limit)
            : chat.messages;
        return slice.map(PluginMessageInfo.fromMessage).toList();
      }
    }
    return <PluginMessageInfo>[];
  }

  @override
  Future<bool> appendChatMessage(String chatId, String role, String content) async {
    guard.require(PluginPermission.writeChats);
    for (final chat in appState.chatList) {
      if (chat.id != chatId) continue;
      final now = DateTime.now().millisecondsSinceEpoch;
      chat.messages.add(ChatMessage(
        id: 'msg_$now',
        role: role == 'user' ? MessageRole.user : MessageRole.assistant,
        content: content,
        name: role == 'user' ? appState.settings.userName : chat.characterName,
        sendDate: now,
        extra: <String, dynamic>{'pluginId': pluginId},
      ));
      await appState.saveChat(chat);
      return true;
    }
    return false;
  }

  // ---------- 世界书 ----------

  @override
  Future<List<PluginWorldInfo>> listWorlds() async {
    guard.require(PluginPermission.readWorlds);
    return appState.worldList
        .map((b) => PluginWorldInfo.fromBook(
              b,
              enabled: appState.settings.enabledWorldIds.contains(b.id),
            ))
        .toList();
  }

  @override
  Future<bool> activateWorldEntry(String worldId, String entryId, {bool active = true}) async {
    guard.require(PluginPermission.writeWorlds);
    final book = appState.worldById(worldId);
    if (book == null) return false;
    for (final entry in book.entries) {
      if (entry.id == entryId) {
        entry.disable = !active;
        await appState.saveWorld(book);
        return true;
      }
    }
    return false;
  }

  // ---------- 拦截钩子 ----------

  @override
  void registerPromptHandler(String handlerId, String jsFunctionName) {
    guard.require(PluginPermission.interceptPrompts);
    _registeredHandlers.add('prompt:$handlerId:$jsFunctionName');
  }

  @override
  void registerOutputHandler(String handlerId, String jsFunctionName) {
    guard.require(PluginPermission.interceptOutput);
    _registeredHandlers.add('output:$handlerId:$jsFunctionName');
  }

  @override
  void registerCommand(String name, String jsFunctionName) {
    guard.require(PluginPermission.slashCommands);
    _registeredCommands.add('$name:$jsFunctionName');
  }

  @override
  void registerTool({
    required String name,
    String description = '',
    List<PluginToolParam> params = const <PluginToolParam>[],
    required String jsFunctionName,
    List<PluginPermission> requires = const <PluginPermission>[],
  }) {
    guard.require(PluginPermission.aiTools);
    if (name.trim().isEmpty || jsFunctionName.trim().isEmpty) {
      throw ArgumentError('工具名与实现函数名都不能为空');
    }
    // `requires` 以前根本没接：清单里给工具写的额外权限要求（比如搜索工具
    // 要 network）在注册时被丢掉，等于形同虚设。宿主二次校验因此永远通过。
    _registeredTools.add(PluginTool(
      name: name.trim(),
      description: description,
      jsFunction: jsFunctionName.trim(),
      params: params,
      requires: requires,
    ));
  }

  List<String> get promptHandlers =>
      _registeredHandlers.where((h) => h.startsWith('prompt:')).toList();

  List<String> get outputHandlers =>
      _registeredHandlers.where((h) => h.startsWith('output:')).toList();

  List<String> get commands => List<String>.unmodifiable(_registeredCommands);

  /// 插件实际注册上来的工具（以运行期注册为准，而不是清单声明）。
  List<PluginTool> get tools => List<PluginTool>.unmodifiable(_registeredTools);

  // ---------- 网络 ----------

  @override
  Future<PluginHttpResponse> httpRequest({
    required String url,
    String method = 'GET',
    Map<String, String> headers = const <String, String>{},
    String? body,
    int timeoutMs = 15000,
  }) async {
    guard.require(PluginPermission.network);
    // 只允许 http/https，拒绝 file:// 等协议
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return PluginHttpResponse(
        status: 0,
        body: '',
        error: '只允许 http/https 请求',
      );
    }
    try {
      final client = http.Client();
      try {
        final request = http.Request(method.toUpperCase(), uri);
        request.headers.addAll(headers);
        if (body != null) request.body = body;
        final streamed = await client.send(request).timeout(Duration(milliseconds: timeoutMs));
        final response = await http.Response.fromStream(streamed);
        return PluginHttpResponse(
          status: response.statusCode,
          body: response.body,
          headers: response.headers,
        );
      } finally {
        client.close();
      }
    } catch (e) {
      return PluginHttpResponse(status: 0, body: '', error: e.toString());
    }
  }

  // ---------- 存储 ----------

  @override
  Future<dynamic> storageGet(String key) async {
    guard.require(PluginPermission.storage);
    return appState.plugins.readData(pluginId, key);
  }

  @override
  Future<void> storageSet(String key, dynamic value) async {
    guard.require(PluginPermission.storage);
    await appState.plugins.writeData(pluginId, key, value);
  }

  @override
  Future<void> storageRemove(String key) async {
    guard.require(PluginPermission.storage);
    await appState.plugins.deleteData(pluginId, key);
  }

  @override
  Future<List<String>> storageKeys() async {
    guard.require(PluginPermission.storage);
    return appState.plugins.listDataKeys(pluginId);
  }

  // ---------- 界面 ----------

  @override
  Future<void> notify(String title, String message) async {
    guard.require(PluginPermission.notifications);
    final cb = onNotify;
    if (cb != null) await cb(title, message);
  }

  @override
  Future<void> setClipboard(String text) async {
    guard.require(PluginPermission.clipboard);
    final cb = onClipboardWrite;
    if (cb != null) await cb(text);
  }

  @override
  Future<String> getClipboard() async {
    guard.require(PluginPermission.clipboard);
    final cb = onClipboardRead;
    return cb == null ? '' : await cb();
  }

  // ---------- 语音（预留接口） ----------

  @override
  Future<PluginTtsResult> speak(String text, {String? characterId, String? voice}) async {
    guard.require(PluginPermission.tts);
    if (!speech.isAvailable) {
      return PluginTtsResult(ok: false, reason: 'no_tts_configured');
    }
    final result = await speech.speak(text, voiceId: voice, characterId: characterId);
    return PluginTtsResult(
      ok: result.ok,
      reason: result.reason,
      durationMs: result.durationMs,
    );
  }

  @override
  Future<void> stopSpeaking() async {
    guard.require(PluginPermission.tts);
    await speech.stop();
  }

  // ---------- 立绘（预留接口） ----------

  @override
  Future<PluginSpriteResult> setSprite({
    required String characterId,
    String? expression,
    String? motion,
    double? x,
    double? y,
    double? scale,
    double? opacity,
    String? layer,
  }) async {
    guard.require(PluginPermission.characterSprite);
    final renderer = SpriteRendererRegistry.instance.renderer;
    if (!renderer.isAvailable) {
      return PluginSpriteResult(ok: false, reason: 'no_sprite_renderer');
    }
    if (!await renderer.hasModel(characterId)) {
      return PluginSpriteResult(ok: false, reason: 'no_model_for_character');
    }
    if (expression != null) {
      await renderer.setExpression(characterId, expression);
    }
    if (motion != null) {
      await renderer.playMotion(characterId, motion);
    }
    if (x != null || y != null || scale != null || opacity != null) {
      await renderer.setTransform(
        characterId,
        x: x,
        y: y,
        scale: scale,
        opacity: opacity,
      );
    }
    return PluginSpriteResult(ok: true);
  }

  // ---------- 生图 ----------

  @override
  Future<PluginImageResult> generateImage({
    required String prompt,
    String negativePrompt = '',
    String size = '',
    int count = 1,
  }) async {
    guard.require(PluginPermission.imageGen);
    final service = imageGen;
    if (service == null || !service.isAvailable) {
      return PluginImageResult(ok: false, error: 'no_image_gen_configured', prompt: prompt);
    }
    final outcome = await service.generate(
      prompt: prompt,
      negativePrompt: negativePrompt,
      size: size,
      count: count,
      forceSave: true,
    );
    if (!outcome.ok) {
      return PluginImageResult(ok: false, error: outcome.error, prompt: prompt);
    }
    return PluginImageResult(
      ok: true,
      path: outcome.savedPath,
      prompt: outcome.prompt,
    );
  }

  // ---------- AI 迭代 ----------

  @override
  Future<PluginIterationResult> runIteration({
    required String characterId,
    required String instruction,
    List<String> targetFields = const <String>[],
    double creativity = 0.7,
  }) async {
    guard.require(PluginPermission.runIteration);
    final service = iterationService;
    final connection = llmConnection;
    if (service == null || connection == null) {
      return PluginIterationResult(ok: false, error: '宿主未配置可用的 AI 连接');
    }
    final character = appState.characterById(characterId);
    if (character == null) {
      return PluginIterationResult(ok: false, error: '角色不存在: $characterId');
    }

    final outcome = await service.run(
      character: character,
      request: IterationRequest(
        instruction: instruction,
        targetFields: targetFields,
        creativity: creativity.clamp(0.0, 1.0),
      ),
      connection: connection,
    );

    if (!outcome.ok || outcome.updatedCharacter == null) {
      return PluginIterationResult(
        ok: false,
        error: outcome.error.isEmpty ? outcome.message : outcome.error,
        batchId: outcome.record?.batchId ?? '',
      );
    }

    await appState.updateCharacter(outcome.updatedCharacter!);
    return PluginIterationResult(
      ok: true,
      batchId: outcome.record?.batchId ?? '',
      changedFields: outcome.record?.fieldNames ?? const <String>[],
      reasoning: outcome.record?.reasoning ?? '',
    );
  }

  @override
  Future<List<PluginIterationSummary>> listIterations(String characterId) async {
    guard.require(PluginPermission.runIteration);
    final history = await appState.iterationHistoryFor(characterId);
    return history.all.map(PluginIterationSummary.fromRecord).toList();
  }

  // ---------- 联网搜索 ----------

  @override
  Future<PluginSearchResponse> searchWeb(String query, {int limit = 5}) async {
    guard.require(PluginPermission.network);
    final service = search;
    if (service == null || !service.isAvailable) {
      return PluginSearchResponse(
        ok: false,
        query: query,
        error: '宿主未配置联网搜索',
      );
    }
    final response = await service.search(query, limit: limit);
    return PluginSearchResponse(
      ok: response.ok,
      query: response.query,
      results: response.hits
          .map((h) => PluginSearchHit(title: h.title, url: h.url, snippet: h.snippet))
          .toList(),
      error: response.error,
      text: response.toPlainText(),
    );
  }

  @override
  Future<PluginSearchResponse> searchGithub(
    String query, {
    String type = 'repositories',
    int limit = 5,
  }) async {
    guard.require(PluginPermission.network);
    final service = search;
    if (service == null) {
      return PluginSearchResponse(
        ok: false,
        query: query,
        error: '宿主没有初始化搜索服务',
      );
    }
    // GitHub 不需要「配置好搜索后端」：它走的是自己的 API，
    // 换网页搜索引擎不该影响它能不能用。
    final response = await service.searchGithub(query, type: type, limit: limit);
    return PluginSearchResponse(
      ok: response.ok,
      query: response.query,
      results: response.hits
          .map((h) => PluginSearchHit(title: h.title, url: h.url, snippet: h.snippet))
          .toList(),
      error: response.error,
      text: response.toPlainText(),
    );
  }

  // ---------- 日志 ----------

  @override
  void log(String level, String message) {
    _log.add(PluginLogLevelInfo.parse(level), message);
  }

  @override
  void unregisterAll() {
    _registeredHandlers.clear();
    _registeredCommands.clear();
    _registeredTools.clear();
  }
}
