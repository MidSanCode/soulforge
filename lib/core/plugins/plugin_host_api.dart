import 'dart:async';

import '../iteration/iteration_record.dart';
import '../models/character.dart';
import '../models/chat.dart';
import '../models/world_info.dart';
import 'plugin_manifest.dart';
import 'plugin_permissions.dart';

/// 插件宿主 API。
///
/// 这是插件能「做很多事」的核心：每个方法对应 QuickJS 里的一个
/// `soulforge.*` 全局函数。所有方法都通过 [PluginPermissionGuard]
/// 校验权限，未授权直接抛 [PluginPermissionException]。
///
/// 实现方（[PluginHostImpl]）负责把数据操作转成 AppState 调用；
/// 桥接层只做「JS 参数 → Dart 调用 → JS 结果」的转换。
abstract class PluginHostApi {
  String get pluginId;
  PluginPermissionGuard get guard;

  // ---------- 角色 ----------

  /// 列出全部角色（摘要）。
  Future<List<PluginCharacterInfo>> listCharacters();

  /// 读取单个角色的完整内容。
  Future<PluginCharacterInfo?> getCharacter(String id);

  /// 修改角色字段。返回是否成功。
  Future<bool> updateCharacterField(String id, String field, String value);

  /// 新建角色。
  Future<PluginCharacterInfo?> createCharacter(Map<String, dynamic> data);

  // ---------- 对话 ----------

  /// 读取某角色最近的对话。
  Future<List<PluginChatInfo>> listChats(String characterId);

  /// 读取一段对话的全部消息。
  Future<List<PluginMessageInfo>> getChatMessages(String chatId, {int limit = 50});

  /// 在对话末尾追加一条消息（writeChats 权限）。
  Future<bool> appendChatMessage(String chatId, String role, String content);

  // ---------- 世界书 ----------

  Future<List<PluginWorldInfo>> listWorlds();

  Future<bool> activateWorldEntry(String worldId, String entryId, {bool active = true});

  // ---------- 提示词 / 输出拦截 ----------

  /// 注册提示词处理器：返回修改后的文本。
  ///
  /// [handlerId] 由插件提供，用于后续卸载。处理器在宿主构建提示词时被调用。
  void registerPromptHandler(String handlerId, String jsFunctionName);

  /// 注册 AI 输出处理器。
  void registerOutputHandler(String handlerId, String jsFunctionName);

  // ---------- 斜杠命令 ----------

  void registerCommand(String name, String jsFunctionName);

  // ---------- AI 工具 ----------

  /// 把能力注册成「AI 可调用的工具」（`ai:tools` 权限）。
  ///
  /// 注册后宿主会把 [description] 与 [params] 拼进系统提示词，
  /// 模型在聊天中按约定格式调用，宿主再回调 [jsFunctionName]。
  ///
  /// 工具函数可以**同步返回**结果，也可以返回 `{pending: <slot>}`
  /// 并在异步回调里用 `soulforge.tool.resolve(<slot>, 值)` 回填——
  /// 搜索、抓网页这类需要网络的能力必须用后者。
  void registerTool({
    required String name,
    String description,
    List<PluginToolParam> params,
    required String jsFunctionName,
    List<PluginPermission> requires,
  });

  // ---------- 联网搜索 ----------

  /// 执行一次联网搜索（`network` 权限）。
  ///
  /// HTTP 与 HTML 解析都在宿主侧完成：QuickJS 里没有 DOMParser，
  /// 用正则啃 HTML 的插件改一次就崩一次。插件只负责决定「搜什么」和
  /// 「怎么把结果讲给模型听」。
  Future<PluginSearchResponse> searchWeb(String query, {int limit = 5});

  /// GitHub 搜索（走官方 REST API，不抓网页）。
  ///
  /// [type] 取 `repositories` / `issues` / `users` / `code`；
  /// `code` 必须配 token，GitHub 不接受匿名调用。
  Future<PluginSearchResponse> searchGithub(
    String query, {
    String type = 'repositories',
    int limit = 5,
  });

  // ---------- 网络 ----------

  /// HTTP 请求（network 权限）。返回 `{status, body, headers}`。
  Future<PluginHttpResponse> httpRequest({
    required String url,
    String method = 'GET',
    Map<String, String> headers = const <String, String>{},
    String? body,
    int timeoutMs = 15000,
  });

  // ---------- 存储 ----------

  Future<dynamic> storageGet(String key);

  Future<void> storageSet(String key, dynamic value);

  Future<void> storageRemove(String key);

  Future<List<String>> storageKeys();

  // ---------- 界面 ----------

  /// 显示一条通知（应用内 snackbar 或系统通知）。
  Future<void> notify(String title, String message);

  /// 写入剪贴板。
  Future<void> setClipboard(String text);

  Future<String> getClipboard();

  // ---------- 语音与立绘（预留接口） ----------

  /// 让角色说话（语音输出）。
  ///
  /// 当前是预留接口：实现会走 [SpeechSynthesisService]，未配置 TTS 时
  /// 返回 `{ok: false, reason: 'no_tts_configured'}`，插件应自行降级。
  Future<PluginTtsResult> speak(String text, {String? characterId, String? voice});

  /// 停止语音。
  Future<void> stopSpeaking();

  /// 控制角色立绘（Live2D 式渲染）。
  ///
  /// 预留接口：把表情/动作/位置变化推给立绘渲染器。
  /// 未挂载渲染器时返回 `{ok: false, reason: 'no_sprite_renderer'}`。
  Future<PluginSpriteResult> setSprite({
    required String characterId,
    String? expression,
    String? motion,
    double? x,
    double? y,
    double? scale,
    double? opacity,
    String? layer,
  });

  // ---------- 生图 ----------

  /// 调用配置好的生图模型（`image:gen` 权限）。
  ///
  /// 生成的图片会落到数据目录 `images/generated/`，返回的 [PluginImageResult.path]
  /// 是该文件的相对路径，可直接写进消息的 `extra` 或通过 `http.request` 上传。
  /// 宿主不做「自动插进对话」——那属于插件自己的产品决定。
  Future<PluginImageResult> generateImage({
    required String prompt,
    String negativePrompt = '',
    String size = '',
    int count = 1,
  });

  // ---------- AI 迭代 ----------

  /// 触发一次 AI 自迭代（iteration:run 权限）。
  ///
  /// 宿主会**强制留记录**，插件无法绕过。
  Future<PluginIterationResult> runIteration({
    required String characterId,
    required String instruction,
    List<String> targetFields = const <String>[],
    double creativity = 0.7,
  });

  /// 读取某角色的迭代历史摘要。
  Future<List<PluginIterationSummary>> listIterations(String characterId);

  // ---------- 日志 ----------

  void log(String level, String message);

  // ---------- 生命周期 ----------

  /// 清理插件注册的所有钩子。
  void unregisterAll();
}

/// 角色信息（插件可见的视图）。
class PluginCharacterInfo {
  PluginCharacterInfo({
    required this.id,
    required this.name,
    this.description = '',
    this.personality = '',
    this.scenario = '',
    this.firstMessage = '',
    this.tags = const <String>[],
  });

  final String id;
  final String name;
  final String description;
  final String personality;
  final String scenario;
  final String firstMessage;
  final List<String> tags;

  factory PluginCharacterInfo.fromCard(CharacterCard c) => PluginCharacterInfo(
        id: c.id,
        name: c.name,
        description: c.description,
        personality: c.personality,
        scenario: c.scenario,
        firstMessage: c.firstMessage,
        tags: c.tags,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'description': description,
        'personality': personality,
        'scenario': scenario,
        'firstMessage': firstMessage,
        'tags': tags,
      };
}

/// 对话摘要。
class PluginChatInfo {
  PluginChatInfo({
    required this.id,
    required this.characterId,
    required this.title,
    required this.messageCount,
    required this.updatedAt,
  });

  final String id;
  final String characterId;
  final String title;
  final int messageCount;
  final int updatedAt;

  factory PluginChatInfo.fromSession(ChatSession s) => PluginChatInfo(
        id: s.id,
        characterId: s.characterId,
        title: s.displayTitle,
        messageCount: s.messages.length,
        updatedAt: s.updatedAt,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'characterId': characterId,
        'title': title,
        'messageCount': messageCount,
        'updatedAt': updatedAt,
      };
}

/// 消息视图。
class PluginMessageInfo {
  PluginMessageInfo({
    required this.id,
    required this.role,
    required this.content,
    this.name = '',
    this.sendDate = 0,
    this.hidden = false,
  });

  final String id;
  final String role;
  final String content;
  final String name;
  final int sendDate;
  final bool hidden;

  factory PluginMessageInfo.fromMessage(ChatMessage m) => PluginMessageInfo(
        id: m.id,
        role: m.isUser ? 'user' : 'assistant',
        content: m.content,
        name: m.name,
        sendDate: m.sendDate,
        hidden: m.hidden,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'role': role,
        'content': content,
        'name': name,
        'sendDate': sendDate,
        'hidden': hidden,
      };
}

/// 世界书摘要。
class PluginWorldInfo {
  PluginWorldInfo({
    required this.id,
    required this.name,
    required this.entryCount,
    required this.enabled,
  });

  final String id;
  final String name;
  final int entryCount;
  final bool enabled;

  factory PluginWorldInfo.fromBook(WorldInfoBook b, {bool enabled = false}) => PluginWorldInfo(
        id: b.id,
        name: b.name,
        entryCount: b.entries.length,
        enabled: enabled,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'entryCount': entryCount,
        'enabled': enabled,
      };
}

/// HTTP 响应。
class PluginHttpResponse {
  PluginHttpResponse({
    required this.status,
    required this.body,
    this.headers = const <String, String>{},
    this.error,
  });

  final int status;
  final String body;
  final Map<String, String> headers;
  final String? error;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'status': status,
        'body': body,
        'headers': headers,
        if (error != null) 'error': error,
      };
}

/// 联网搜索结果（插件可见）。
class PluginSearchResponse {
  PluginSearchResponse({
    required this.ok,
    this.query = '',
    this.results = const <PluginSearchHit>[],
    this.error = '',
    this.text = '',
  });

  final bool ok;
  final String query;
  final List<PluginSearchHit> results;
  final String error;

  /// 已经排版好的纯文本，插件可以直接丢给模型。
  final String text;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ok': ok,
        'query': query,
        'results': results.map((h) => h.toJson()).toList(),
        'text': text,
        if (error.isNotEmpty) 'error': error,
      };
}

/// 一条搜索结果（插件可见）。
class PluginSearchHit {
  PluginSearchHit({required this.title, required this.url, this.snippet = ''});

  final String title;
  final String url;
  final String snippet;

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'title': title, 'url': url, 'snippet': snippet};
}

/// 语音合成结果。
class PluginTtsResult {
  PluginTtsResult({required this.ok, this.reason = '', this.durationMs = 0});

  final bool ok;
  final String reason;
  final int durationMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ok': ok,
        if (reason.isNotEmpty) 'reason': reason,
        'durationMs': durationMs,
      };
}

/// 立绘控制结果。
class PluginSpriteResult {
  PluginSpriteResult({required this.ok, this.reason = ''});

  final bool ok;
  final String reason;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ok': ok,
        if (reason.isNotEmpty) 'reason': reason,
      };
}

/// 生图结果。
class PluginImageResult {
  PluginImageResult({
    required this.ok,
    this.path = '',
    this.prompt = '',
    this.width = 0,
    this.height = 0,
    this.error = '',
  });

  final bool ok;

  /// 落盘后的相对路径（`images/generated/img_xxx.png`）。
  final String path;
  final String prompt;
  final int width;
  final int height;
  final String error;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ok': ok,
        'path': path,
        'prompt': prompt,
        'width': width,
        'height': height,
        if (error.isNotEmpty) 'error': error,
      };
}

/// 插件触发的迭代结果。
class PluginIterationResult {
  PluginIterationResult({
    required this.ok,
    this.batchId = '',
    this.changedFields = const <String>[],
    this.reasoning = '',
    this.error = '',
  });

  final bool ok;
  final String batchId;
  final List<String> changedFields;
  final String reasoning;
  final String error;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ok': ok,
        'batchId': batchId,
        'changedFields': changedFields,
        'reasoning': reasoning,
        if (error.isNotEmpty) 'error': error,
      };
}

/// 迭代记录摘要（插件可见）。
class PluginIterationSummary {
  PluginIterationSummary({
    required this.batchId,
    required this.createdAt,
    required this.instruction,
    required this.applied,
    required this.reverted,
    required this.failed,
    required this.source,
  });

  final String batchId;
  final int createdAt;
  final String instruction;
  final bool applied;
  final bool reverted;
  final bool failed;
  final String source;

  factory PluginIterationSummary.fromRecord(IterationRecord r) => PluginIterationSummary(
        batchId: r.batchId,
        createdAt: r.createdAt,
        instruction: r.instruction,
        applied: r.applied,
        reverted: r.reverted,
        failed: r.failed,
        source: r.source.label,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'batchId': batchId,
        'createdAt': createdAt,
        'instruction': instruction,
        'applied': applied,
        'reverted': reverted,
        'failed': failed,
        'source': source,
      };
}
