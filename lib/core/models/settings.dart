import 'dart:convert';

/// 后端 API 类型。
enum ApiBackend {
  openai, // OpenAI 兼容 /chat/completions
  openaiResponses, // OpenAI Responses API /responses
  claude, // Anthropic Messages API
  gemini, // Google Generative Language API
  ollama, // Ollama /api/chat
  kobold, // KoboldCpp /api/v1/generate
  textgen, // Text Generation WebUI /api/v1/chat/completions (OpenAI 兼容)
  custom, // 自定义模板
}

extension ApiBackendLabel on ApiBackend {
  String get label {
    switch (this) {
      case ApiBackend.openai:
        return 'OpenAI 兼容';
      case ApiBackend.openaiResponses:
        return 'OpenAI Responses';
      case ApiBackend.claude:
        return 'Anthropic Claude';
      case ApiBackend.gemini:
        return 'Google Gemini';
      case ApiBackend.ollama:
        return 'Ollama';
      case ApiBackend.kobold:
        return 'KoboldCpp';
      case ApiBackend.textgen:
        return 'Text Generation WebUI';
      case ApiBackend.custom:
        return '自定义';
    }
  }

  String get defaultBaseUrl {
    switch (this) {
      case ApiBackend.openai:
        return 'https://api.openai.com/v1';
      case ApiBackend.openaiResponses:
        return 'https://api.openai.com/v1';
      case ApiBackend.claude:
        return 'https://api.anthropic.com/v1';
      case ApiBackend.gemini:
        return 'https://generativelanguage.googleapis.com/v1beta';
      case ApiBackend.ollama:
        return 'http://localhost:11434';
      case ApiBackend.kobold:
        return 'http://localhost:5001';
      case ApiBackend.textgen:
        return 'http://localhost:5000/v1';
      case ApiBackend.custom:
        return 'http://localhost:8080/v1';
    }
  }

  String get defaultModel {
    switch (this) {
      case ApiBackend.openai:
        return 'gpt-4o-mini';
      case ApiBackend.openaiResponses:
        return 'gpt-4.1-mini';
      case ApiBackend.claude:
        return 'claude-sonnet-4-20250514';
      case ApiBackend.gemini:
        return 'gemini-2.0-flash';
      case ApiBackend.ollama:
        return 'llama3.1';
      case ApiBackend.kobold:
        return 'koboldcpp';
      case ApiBackend.textgen:
        return 'local-model';
      case ApiBackend.custom:
        return 'default';
    }
  }

  bool get supportsStreaming => this != ApiBackend.kobold;

  bool get needsApiKey =>
      this == ApiBackend.openai ||
      this == ApiBackend.openaiResponses ||
      this == ApiBackend.claude ||
      this == ApiBackend.gemini;
}

/// 一个后端连接配置。
class ConnectionProfile {
  ConnectionProfile({
    required this.id,
    required this.name,
    this.backend = ApiBackend.openai,
    String? baseUrl,
    String? model,
    this.apiKey = '',
    this.maxContextTokens = 8192,
    this.maxResponseTokens = 512,
    this.streaming = true,
    this.extraHeaders = const <String, String>{},
    this.extraBody = const <String, dynamic>{},
    this.isDefault = false,
    this.proxyUrl = '',
    this.httpProxy = '',
    this.skipSslVerify = false,
    this.requestTimeoutSeconds = 180,
    bool? supportsVision,
  })  : baseUrl = baseUrl ?? backend.defaultBaseUrl,
        model = model ?? backend.defaultModel,
        supportsVision = supportsVision ??
            (backend == ApiBackend.claude ||
                backend == ApiBackend.gemini ||
                backend == ApiBackend.openaiResponses);

  String id;
  String name;
  ApiBackend backend;
  String baseUrl;
  String model;
  String apiKey;
  int maxContextTokens;
  int maxResponseTokens;
  bool streaming;
  Map<String, String> extraHeaders;
  Map<String, dynamic> extraBody;
  bool isDefault;

  /// 跨域代理（网页版用）：把请求地址改写成转发服务的地址。
  ///
  /// 这是「URL 重写」，不是真正的网络代理——桌面端不需要它。
  String proxyUrl;

  /// 真实 HTTP 代理（桌面 / 移动端用），例如 `127.0.0.1:7890`。
  ///
  /// 走 `HttpClient.findProxy`，HTTPS 目标由客户端自己发 CONNECT 隧道。
  /// 支持 `user:pass@host:port` 形式的认证；SOCKS 暂不支持。
  String httpProxy;

  /// 不校验 TLS 证书。
  ///
  /// 给自签证书的自建服务、会做 MITM 的公司代理用。默认关——关掉它
  /// 意味着这条渠道上的流量不再能防中间人，界面上要说清楚。
  bool skipSslVerify;

  /// 单次请求的超时（秒）。流式输出按「多久没新数据」算。
  int requestTimeoutSeconds;

  /// 这个连接背后的模型是否支持图片输入。
  ///
  /// 只是「提示性」开关：关掉也会照常把图发出去（有人用的模型支持视觉
  /// 但忘了勾），界面据此给一句提醒，不做硬拦截。
  bool supportsVision;

  String get effectiveBaseUrl {
    var url = baseUrl.trim();
    if (url.isEmpty) url = backend.defaultBaseUrl;
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  ConnectionProfile copyWith({
    String? name,
    ApiBackend? backend,
    String? baseUrl,
    String? model,
    String? apiKey,
    int? maxContextTokens,
    int? maxResponseTokens,
    bool? streaming,
    Map<String, String>? extraHeaders,
    Map<String, dynamic>? extraBody,
    bool? isDefault,
    String? proxyUrl,
    String? httpProxy,
    bool? skipSslVerify,
    int? requestTimeoutSeconds,
    bool? supportsVision,
  }) {
    return ConnectionProfile(
      id: id,
      name: name ?? this.name,
      backend: backend ?? this.backend,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
      apiKey: apiKey ?? this.apiKey,
      maxContextTokens: maxContextTokens ?? this.maxContextTokens,
      maxResponseTokens: maxResponseTokens ?? this.maxResponseTokens,
      streaming: streaming ?? this.streaming,
      extraHeaders: extraHeaders ?? this.extraHeaders,
      extraBody: extraBody ?? this.extraBody,
      isDefault: isDefault ?? this.isDefault,
      proxyUrl: proxyUrl ?? this.proxyUrl,
      httpProxy: httpProxy ?? this.httpProxy,
      skipSslVerify: skipSslVerify ?? this.skipSslVerify,
      requestTimeoutSeconds: requestTimeoutSeconds ?? this.requestTimeoutSeconds,
      supportsVision: supportsVision ?? this.supportsVision,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'backend': backend.name,
        'baseUrl': baseUrl,
        'model': model,
        'apiKey': apiKey,
        'maxContextTokens': maxContextTokens,
        'maxResponseTokens': maxResponseTokens,
        'streaming': streaming,
        'extraHeaders': extraHeaders,
        'extraBody': extraBody,
        'isDefault': isDefault,
        'proxyUrl': proxyUrl,
        'httpProxy': httpProxy,
        'skipSslVerify': skipSslVerify,
        'requestTimeoutSeconds': requestTimeoutSeconds,
        'supportsVision': supportsVision,
      };

  factory ConnectionProfile.fromJson(Map<String, dynamic> json) {
    final backend = ApiBackend.values.firstWhere(
      (e) => e.name == (json['backend'] ?? '').toString(),
      orElse: () => ApiBackend.openai,
    );
    return ConnectionProfile(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Connection').toString(),
      backend: backend,
      baseUrl: (json['baseUrl'] ?? backend.defaultBaseUrl).toString(),
      model: (json['model'] ?? backend.defaultModel).toString(),
      apiKey: (json['apiKey'] ?? '').toString(),
      maxContextTokens: (json['maxContextTokens'] as num?)?.toInt() ?? 8192,
      maxResponseTokens: (json['maxResponseTokens'] as num?)?.toInt() ?? 512,
      streaming: json['streaming'] != false,
      extraHeaders: (json['extraHeaders'] is Map)
          ? (json['extraHeaders'] as Map).map((k, v) => MapEntry(k.toString(), v.toString()))
          : <String, String>{},
      extraBody: json['extraBody'] is Map
          ? Map<String, dynamic>.from(json['extraBody'] as Map)
          : <String, dynamic>{},
      isDefault: json['isDefault'] == true,
      proxyUrl: (json['proxyUrl'] ?? '').toString(),
      httpProxy: (json['httpProxy'] ?? '').toString(),
      skipSslVerify: json['skipSslVerify'] == true,
      requestTimeoutSeconds: (json['requestTimeoutSeconds'] as num?)?.toInt() ?? 180,
      supportsVision: json['supportsVision'] is bool
          ? json['supportsVision'] as bool
          : null,
    );
  }
}

/// 把「一行一个请求头」的文本解析成 Map。
///
/// 支持三种写法，都是为了让人能直接从文档里复制粘贴：
///
/// ```
/// X-Title: SillyTavern          ← 冒号
/// HTTP-Referer=https://a.com    ← 等号（OpenRouter 文档里就长这样）
/// {"X-Title": "SillyTavern"}    ← 整段 JSON（从别处抄配置时最常见）
/// ```
///
/// 空行和 `#` 开头的行忽略；键名里的空格会被去掉（`Content-Type : x`
/// 这种手滑很常见），值保持原样——有的签名头对空格敏感。
Map<String, String> parseHeaderLines(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return <String, String>{};

  if (text.startsWith('{')) {
    try {
      final json = jsonDecode(text);
      if (json is Map) {
        return <String, String>{
          for (final e in json.entries)
            e.key.toString().trim(): e.value.toString(),
        }..removeWhere((k, _) => k.isEmpty);
      }
    } catch (_) {
      // 不是合法 JSON，退回按行解析
    }
  }

  final out = <String, String>{};
  for (final line in const LineSplitter().convert(text)) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final colon = trimmed.indexOf(':');
    final equals = trimmed.indexOf('=');
    int split;
    if (colon > 0 && (equals < 0 || colon < equals)) {
      split = colon;
    } else if (equals > 0) {
      split = equals;
    } else {
      continue;
    }
    final key = trimmed.substring(0, split).trim();
    final value = trimmed.substring(split + 1).trim();
    if (key.isEmpty) continue;
    out[key] = value;
  }
  return out;
}

/// 把请求头 Map 还原成「一行一个」的文本，用于编辑框回填。
String formatHeaderLines(Map<String, String> headers) =>
    headers.entries.map((e) => '${e.key}: ${e.value}').join('\n');

/// 应用级全局设置。
/// 模型单价，单位「美元 / 每百万 token」。
///
/// 为什么不写死一张价格表：各家价格变得比版本还快，写死必然会过期并给出
/// 错误的花费数字。让用户按自己的渠道填，没填就只统计 token。
class ModelPricing {
  const ModelPricing({this.inputPerMillion = 0, this.outputPerMillion = 0});

  final double inputPerMillion;
  final double outputPerMillion;

  bool get isEmpty => inputPerMillion <= 0 && outputPerMillion <= 0;

  /// 算出这次调用的费用，单位微美元（1e-6 美元）。
  int costMicros({required int promptTokens, required int completionTokens}) {
    if (isEmpty) return 0;
    final usd = promptTokens / 1000000 * inputPerMillion +
        completionTokens / 1000000 * outputPerMillion;
    if (usd <= 0) return 0;
    return (usd * 1000000).round();
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'in': inputPerMillion,
        'out': outputPerMillion,
      };

  factory ModelPricing.fromJson(Map<String, dynamic> json) => ModelPricing(
        inputPerMillion: (json['in'] as num?)?.toDouble() ?? 0,
        outputPerMillion: (json['out'] as num?)?.toDouble() ?? 0,
      );
}

class AppSettings {
  AppSettings({
    this.userName = 'User',
    this.activePersonaId,
    this.activePresetId,
    this.activeConnectionId,
    this.enabledWorldIds = const <String>[],
    this.uiTheme = 'dark',
    this.fontScale = 1.0,
    this.autoScroll = true,
    this.sendOnEnter = true,
    this.streaming = true,
    this.autoContinue = false,
    this.autoContinueCount = 0,
    this.showTokenCounts = true,
    this.worldInfoScanDepth = 4,
    this.worldInfoTokenBudget = 2048,
    this.worldInfoRecursive = false,
    this.quickReplyIds = const <String>[],
    this.activeRegexIds = const <String>[],
    this.regexGlobalEnabled = true,
    this.ttsEnabled = false,
    this.ttsProvider = 'system',
    this.imageGenEnabled = false,
    this.imageGenProvider = '',
    Map<String, dynamic>? extensionSettings,
    this.lastOpenedChatId,
    this.language = 'zh',
    this.notificationEnabled = false,
    this.autoIterationEnabled = false,
    this.autoIterationEveryTurns = 10,
    this.autoIterationInstruction = '',
    this.autoIterationMaxPerDay = 5,
    this.autoIterationDayKey = '',
    this.autoIterationDayCount = 0,
    this.iterationKeepSnapshots = true,
    this.ttsVoiceId = '',
    this.ttsRate = 1.0,
    this.spriteEnabled = false,
    this.quotaEnabled = false,
    this.quotaPeriod = 'daily',
    this.quotaLimitTokens = 0,
    this.quotaWarnRatio = 0.8,
    this.modelQuotas = const <String, int>{},
    this.modelPrices = const <String, ModelPricing>{},
    this.chatSplitReplies = true,
  }) : extensionSettings = extensionSettings ?? <String, dynamic>{};

  String userName;
  String? activePersonaId;
  String? activePresetId;
  String? activeConnectionId;
  List<String> enabledWorldIds;
  String uiTheme;
  double fontScale;
  bool autoScroll;
  bool sendOnEnter;
  bool streaming;
  bool autoContinue;
  int autoContinueCount;
  bool showTokenCounts;
  int worldInfoScanDepth;
  int worldInfoTokenBudget;
  bool worldInfoRecursive;
  List<String> quickReplyIds;
  List<String> activeRegexIds;
  bool regexGlobalEnabled;
  bool ttsEnabled;
  String ttsProvider;
  bool imageGenEnabled;
  String imageGenProvider;
  Map<String, dynamic> extensionSettings;
  String? lastOpenedChatId;
  String language;
  bool notificationEnabled;

  /// AI 自动迭代：AI 在对话若干轮后自行完善角色。
  ///
  /// 无论手动还是自动，每次迭代都会写入可回滚的记录。
  bool autoIterationEnabled;

  /// 每多少轮对话触发一次自动迭代。
  int autoIterationEveryTurns;

  /// 自动迭代的固定指令（为空则让 AI 自行判断需要完善什么）。
  String autoIterationInstruction;

  /// 每天最多自动迭代多少次（防止额度失控）。
  int autoIterationMaxPerDay;

  /// 自动迭代额度计数所属的日期（`yyyy-MM-dd`）。
  ///
  /// 与 [autoIterationDayCount] 一起构成「今日已迭代几次」。
  /// 跨天后由 ChatRuntime 自动归零，不需要定时任务。
  String autoIterationDayKey;

  /// 今天已经自动迭代了几次。
  int autoIterationDayCount;

  /// 是否保存角色快照（便于整角色恢复，代价是磁盘占用）。
  bool iterationKeepSnapshots;

  /// 语音输出：音色 id。
  String ttsVoiceId;

  /// 语音输出：语速倍率。
  double ttsRate;

  /// 动态立绘：是否启用（需要已注册渲染器）。
  bool spriteEnabled;

  // ---------- 额度控制 ----------

  /// 是否启用额度限制。默认关，避免新用户一上来就被拦住。
  bool quotaEnabled;

  /// 额度周期：`daily` / `monthly`。
  String quotaPeriod;

  /// 全局限额（周期内所有模型合计的 token 数），0 表示不限。
  int quotaLimitTokens;

  /// 用到多少比例开始提醒（0~1）。
  double quotaWarnRatio;

  /// 分模型限额：模型名 -> 周期内 token 上限。0 或缺省表示不限。
  Map<String, int> modelQuotas;

  /// 分模型单价（美元 / 每百万 token），用于估算费用。没配就只统计 token。
  Map<String, ModelPricing> modelPrices;

  /// 是否把一条回复按分隔符拆成几个气泡显示。
  ///
  /// 只影响展示：存储里仍然是一条消息，重新生成 / 切换 swipes / 删除
  /// 都还挂在同一条上，不会因为「拆成三条」而各自为政。
  bool chatSplitReplies;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'userName': userName,
        'activePersonaId': activePersonaId,
        'activePresetId': activePresetId,
        'activeConnectionId': activeConnectionId,
        'enabledWorldIds': enabledWorldIds,
        'uiTheme': uiTheme,
        'fontScale': fontScale,
        'autoScroll': autoScroll,
        'sendOnEnter': sendOnEnter,
        'streaming': streaming,
        'autoContinue': autoContinue,
        'autoContinueCount': autoContinueCount,
        'showTokenCounts': showTokenCounts,
        'worldInfoScanDepth': worldInfoScanDepth,
        'worldInfoTokenBudget': worldInfoTokenBudget,
        'worldInfoRecursive': worldInfoRecursive,
        'quickReplyIds': quickReplyIds,
        'activeRegexIds': activeRegexIds,
        'regexGlobalEnabled': regexGlobalEnabled,
        'ttsEnabled': ttsEnabled,
        'ttsProvider': ttsProvider,
        'imageGenEnabled': imageGenEnabled,
        'imageGenProvider': imageGenProvider,
        'extensionSettings': extensionSettings,
        'lastOpenedChatId': lastOpenedChatId,
        'language': language,
        'notificationEnabled': notificationEnabled,
        'autoIterationEnabled': autoIterationEnabled,
        'autoIterationEveryTurns': autoIterationEveryTurns,
        'autoIterationInstruction': autoIterationInstruction,
        'autoIterationMaxPerDay': autoIterationMaxPerDay,
        'autoIterationDayKey': autoIterationDayKey,
        'autoIterationDayCount': autoIterationDayCount,
        'iterationKeepSnapshots': iterationKeepSnapshots,
        'ttsVoiceId': ttsVoiceId,
        'ttsRate': ttsRate,
        'spriteEnabled': spriteEnabled,
        'quotaEnabled': quotaEnabled,
        'quotaPeriod': quotaPeriod,
        'quotaLimitTokens': quotaLimitTokens,
        'quotaWarnRatio': quotaWarnRatio,
        'modelQuotas': modelQuotas,
        'modelPrices': modelPrices.map(
          (key, value) => MapEntry<String, dynamic>(key, value.toJson()),
        ),
        'chatSplitReplies': chatSplitReplies,
      };

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
        userName: (json['userName'] ?? 'User').toString(),
        activePersonaId: json['activePersonaId']?.toString(),
        activePresetId: json['activePresetId']?.toString(),
        activeConnectionId: json['activeConnectionId']?.toString(),
        enabledWorldIds: (json['enabledWorldIds'] is List)
            ? (json['enabledWorldIds'] as List).map((e) => e.toString()).toList()
            : <String>[],
        uiTheme: (json['uiTheme'] ?? 'dark').toString(),
        fontScale: (json['fontScale'] as num?)?.toDouble() ?? 1.0,
        autoScroll: json['autoScroll'] != false,
        sendOnEnter: json['sendOnEnter'] != false,
        streaming: json['streaming'] != false,
        autoContinue: json['autoContinue'] == true,
        autoContinueCount: (json['autoContinueCount'] as num?)?.toInt() ?? 0,
        showTokenCounts: json['showTokenCounts'] != false,
        worldInfoScanDepth: (json['worldInfoScanDepth'] as num?)?.toInt() ?? 4,
        worldInfoTokenBudget: (json['worldInfoTokenBudget'] as num?)?.toInt() ?? 2048,
        worldInfoRecursive: json['worldInfoRecursive'] == true,
        quickReplyIds: (json['quickReplyIds'] is List)
            ? (json['quickReplyIds'] as List).map((e) => e.toString()).toList()
            : <String>[],
        activeRegexIds: (json['activeRegexIds'] is List)
            ? (json['activeRegexIds'] as List).map((e) => e.toString()).toList()
            : <String>[],
        regexGlobalEnabled: json['regexGlobalEnabled'] != false,
        ttsEnabled: json['ttsEnabled'] == true,
        ttsProvider: (json['ttsProvider'] ?? 'system').toString(),
        imageGenEnabled: json['imageGenEnabled'] == true,
        imageGenProvider: (json['imageGenProvider'] ?? '').toString(),
        extensionSettings: json['extensionSettings'] is Map
            ? Map<String, dynamic>.from(json['extensionSettings'] as Map)
            : <String, dynamic>{},
        lastOpenedChatId: json['lastOpenedChatId']?.toString(),
        language: (json['language'] ?? 'zh').toString(),
        notificationEnabled: json['notificationEnabled'] == true,
        autoIterationEnabled: json['autoIterationEnabled'] == true,
        autoIterationEveryTurns: (json['autoIterationEveryTurns'] as num?)?.toInt() ?? 10,
        autoIterationInstruction: (json['autoIterationInstruction'] ?? '').toString(),
        autoIterationMaxPerDay: (json['autoIterationMaxPerDay'] as num?)?.toInt() ?? 5,
        autoIterationDayKey: (json['autoIterationDayKey'] ?? '').toString(),
        autoIterationDayCount: (json['autoIterationDayCount'] as num?)?.toInt() ?? 0,
        iterationKeepSnapshots: json['iterationKeepSnapshots'] != false,
        ttsVoiceId: (json['ttsVoiceId'] ?? '').toString(),
        ttsRate: (json['ttsRate'] as num?)?.toDouble() ?? 1.0,
        spriteEnabled: json['spriteEnabled'] == true,
        quotaEnabled: json['quotaEnabled'] == true,
        quotaPeriod: (json['quotaPeriod'] ?? 'daily').toString(),
        quotaLimitTokens: (json['quotaLimitTokens'] as num?)?.toInt() ?? 0,
        quotaWarnRatio: (json['quotaWarnRatio'] as num?)?.toDouble() ?? 0.8,
        modelQuotas: _intMap(json['modelQuotas']),
        modelPrices: _priceMap(json['modelPrices']),
        chatSplitReplies: json['chatSplitReplies'] != false,
      );

  static Map<String, int> _intMap(dynamic raw) {
    if (raw is! Map) return <String, int>{};
    final result = <String, int>{};
    raw.forEach((key, value) {
      final parsed = (value as num?)?.toInt();
      if (parsed != null) result[key.toString()] = parsed;
    });
    return result;
  }

  static Map<String, ModelPricing> _priceMap(dynamic raw) {
    if (raw is! Map) return <String, ModelPricing>{};
    final result = <String, ModelPricing>{};
    raw.forEach((key, value) {
      if (value is Map) {
        result[key.toString()] = ModelPricing.fromJson(Map<String, dynamic>.from(value));
      }
    });
    return result;
  }
}
