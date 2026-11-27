import 'dart:convert';

/// 提示词各组成部分的标识，与 ST 的 prompt manager 标识符对齐。
class PromptIds {
  static const String main = 'main';
  static const String worldInfoBefore = 'worldInfoBefore';
  static const String worldInfoAfter = 'worldInfoAfter';
  static const String charDescription = 'charDescription';
  static const String charPersonality = 'charPersonality';
  static const String scenario = 'scenario';
  static const String enhanceDefinitions = 'enhanceDefinitions';
  static const String personaDescription = 'personaDescription';
  static const String dialogueExamples = 'dialogueExamples';
  static const String chatHistory = 'chatHistory';
  static const String jailbreak = 'jailbreak';
  static const String nsfw = 'nsfw';
  static const String nsfwEnhance = 'nsfwEnhance';
}

/// 提示词构建位置。
enum PromptPosition {
  /// 相对提示词列表的绝对位置（按 order 排序）
  relative,

  /// 相对聊天记录的深度插入
  inChat,

  /// 相对聊天记录深度插入，位于消息之前
  beforeChat,
}

/// 一条可配置的提示词段。
class PromptTemplate {
  PromptTemplate({
    required this.id,
    this.name = '',
    this.content = '',
    this.role = 'system',
    this.systemPrompt = false,
    this.marker = false,
    this.enabled = true,
    this.injectionPosition = 0,
    this.injectionDepth = 4,
    this.injectionOrder = 100,
    this.forbidOverrides = false,
    this.injectionTrigger = const <String>[],
    this.markerId = '',
  });

  String id;
  String name;
  String content;

  /// system / user / assistant
  String role;

  /// 是否作为系统提示词段
  bool systemPrompt;

  /// 是否为占位标记（如 chatHistory）
  bool marker;
  bool enabled;
  int injectionPosition;
  int injectionDepth;
  int injectionOrder;
  bool forbidOverrides;
  List<String> injectionTrigger;

  /// marker 类型（对应 PromptIds 常量）。
  String markerId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'content': content,
        'role': role,
        'system_prompt': systemPrompt,
        'marker': marker,
        'enabled': enabled,
        'injection_position': injectionPosition,
        'injection_depth': injectionDepth,
        'injection_order': injectionOrder,
        'forbid_overrides': forbidOverrides,
        'injection_trigger': injectionTrigger,
        'markerId': markerId,
      };

  factory PromptTemplate.fromJson(Map<String, dynamic> json) => PromptTemplate(
        id: (json['id'] ?? json['identifier'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        content: (json['content'] ?? '').toString(),
        role: (json['role'] ?? 'system').toString(),
        systemPrompt: json['system_prompt'] == true,
        marker: json['marker'] == true,
        enabled: json['enabled'] != false,
        injectionPosition: (json['injection_position'] as num?)?.toInt() ?? 0,
        injectionDepth: (json['injection_depth'] as num?)?.toInt() ?? 4,
        injectionOrder: (json['injection_order'] as num?)?.toInt() ?? 100,
        forbidOverrides: json['forbid_overrides'] == true,
        injectionTrigger: (json['injection_trigger'] is List)
            ? (json['injection_trigger'] as List).map((e) => e.toString()).toList()
            : <String>[],
        markerId: (json['markerId'] ?? '').toString(),
      );

  PromptTemplate copyWith({
    String? id,
    String? name,
    String? content,
    String? role,
    bool? systemPrompt,
    bool? enabled,
    int? injectionPosition,
    int? injectionDepth,
    int? injectionOrder,
  }) {
    return PromptTemplate(
      id: id ?? this.id,
      name: name ?? this.name,
      content: content ?? this.content,
      role: role ?? this.role,
      systemPrompt: systemPrompt ?? this.systemPrompt,
      marker: marker,
      enabled: enabled ?? this.enabled,
      injectionPosition: injectionPosition ?? this.injectionPosition,
      injectionDepth: injectionDepth ?? this.injectionDepth,
      injectionOrder: injectionOrder ?? this.injectionOrder,
      forbidOverrides: forbidOverrides,
      injectionTrigger: injectionTrigger,
      markerId: markerId,
    );
  }
}

/// 采样参数。
class SamplerSettings {
  SamplerSettings({
    this.temperature = 0.9,
    this.topP = 1.0,
    this.topK = 0,
    this.frequencyPenalty = 0.0,
    this.presencePenalty = 0.0,
    this.repetitionPenalty = 1.0,
    this.minP = 0.0,
    this.topA = 0.0,
    this.maxTokens = 0,
    this.stopStrings = const <String>[],
    this.seed = -1,
  });

  double temperature;
  double topP;
  int topK;
  double frequencyPenalty;
  double presencePenalty;
  double repetitionPenalty;
  double minP;
  double topA;

  /// 0 = 不限制（交给服务端默认）。
  int maxTokens;
  List<String> stopStrings;
  int seed;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'temperature': temperature,
        'top_p': topP,
        'top_k': topK,
        'frequency_penalty': frequencyPenalty,
        'presence_penalty': presencePenalty,
        'repetition_penalty': repetitionPenalty,
        'min_p': minP,
        'top_a': topA,
        'max_tokens': maxTokens,
        'stop': stopStrings,
        'seed': seed,
      };

  factory SamplerSettings.fromJson(Map<String, dynamic> json) => SamplerSettings(
        temperature: (json['temperature'] as num?)?.toDouble() ?? 0.9,
        topP: (json['top_p'] as num?)?.toDouble() ?? 1.0,
        topK: (json['top_k'] as num?)?.toInt() ?? 0,
        frequencyPenalty: (json['frequency_penalty'] as num?)?.toDouble() ?? 0.0,
        presencePenalty: (json['presence_penalty'] as num?)?.toDouble() ?? 0.0,
        repetitionPenalty: (json['repetition_penalty'] as num?)?.toDouble() ?? 1.0,
        minP: (json['min_p'] as num?)?.toDouble() ?? 0.0,
        topA: (json['top_a'] as num?)?.toDouble() ?? 0.0,
        maxTokens: (json['max_tokens'] as num?)?.toInt() ?? 0,
        stopStrings: (json['stop'] is List)
            ? (json['stop'] as List).map((e) => e.toString()).toList()
            : <String>[],
        seed: (json['seed'] as num?)?.toInt() ?? -1,
      );

  SamplerSettings copy() => SamplerSettings.fromJson(toJson());
}

/// 对话补全预设（ST 的 preset 概念）。
class Preset {
  Preset({
    required this.id,
    required this.name,
    this.description = '',
    List<PromptTemplate>? prompts,
    SamplerSettings? samplers,
    this.systemPrompt = '',
    this.jailbreak = '',
    this.impersonationPrompt = '',
    this.newChatPrompt = '',
    this.newGroupChatPrompt = '',
    this.newExampleChatPrompt = '',
    this.continuePrompt = '',
    this.continueNudge = '',
    this.groupNudge = '',
    this.assistantPrefill = '',
    this.quietPrompt = '',
    this.scenarioOverride = '',
    this.personalityOverride = '',
    this.maxContextTokens = 8192,
    this.maxResponseTokens = 512,
    this.insertMeta = true,
    this.stripExamples = false,
    this.useStopStrings = true,
    this.includeNames = true,
    this.wrapInQuotes = false,
    this.isDefault = false,
    this.builtin = false,
  })  : prompts = prompts ?? <PromptTemplate>[],
        samplers = samplers ?? SamplerSettings();

  String id;
  String name;
  String description;
  List<PromptTemplate> prompts;
  SamplerSettings samplers;

  String systemPrompt;
  String jailbreak;
  String impersonationPrompt;
  String newChatPrompt;
  String newGroupChatPrompt;
  String newExampleChatPrompt;
  String continuePrompt;
  String continueNudge;
  String groupNudge;
  String assistantPrefill;
  String quietPrompt;
  String scenarioOverride;
  String personalityOverride;

  int maxContextTokens;
  int maxResponseTokens;
  bool insertMeta;
  bool stripExamples;
  bool useStopStrings;
  bool includeNames;
  bool wrapInQuotes;
  bool isDefault;
  bool builtin;

  Preset copyWith({String? id, String? name, List<PromptTemplate>? prompts}) => Preset(
        id: id ?? this.id,
        name: name ?? this.name,
        description: description,
        prompts: prompts ?? this.prompts.map((p) => PromptTemplate.fromJson(p.toJson())).toList(),
        samplers: samplers.copy(),
        systemPrompt: systemPrompt,
        jailbreak: jailbreak,
        impersonationPrompt: impersonationPrompt,
        newChatPrompt: newChatPrompt,
        newGroupChatPrompt: newGroupChatPrompt,
        newExampleChatPrompt: newExampleChatPrompt,
        continuePrompt: continuePrompt,
        continueNudge: continueNudge,
        groupNudge: groupNudge,
        assistantPrefill: assistantPrefill,
        quietPrompt: quietPrompt,
        scenarioOverride: scenarioOverride,
        personalityOverride: personalityOverride,
        maxContextTokens: maxContextTokens,
        maxResponseTokens: maxResponseTokens,
        insertMeta: insertMeta,
        stripExamples: stripExamples,
        useStopStrings: useStopStrings,
        includeNames: includeNames,
        wrapInQuotes: wrapInQuotes,
        isDefault: isDefault,
        builtin: builtin,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'description': description,
        'prompts': prompts.map((p) => p.toJson()).toList(),
        'samplers': samplers.toJson(),
        'system_prompt': systemPrompt,
        'jailbreak': jailbreak,
        'impersonation_prompt': impersonationPrompt,
        'new_chat_prompt': newChatPrompt,
        'new_group_chat_prompt': newGroupChatPrompt,
        'new_example_chat_prompt': newExampleChatPrompt,
        'continue_prompt': continuePrompt,
        'continue_nudge_prompt': continueNudge,
        'group_nudge_prompt': groupNudge,
        'assistant_prefill': assistantPrefill,
        'quiet_prompt': quietPrompt,
        'scenario_override': scenarioOverride,
        'personality_override': personalityOverride,
        'max_context_tokens': maxContextTokens,
        'max_response_tokens': maxResponseTokens,
        'insert_meta': insertMeta,
        'strip_examples': stripExamples,
        'use_stop_strings': useStopStrings,
        'include_names': includeNames,
        'wrap_in_quotes': wrapInQuotes,
      };

  factory Preset.fromJson(Map<String, dynamic> json) => Preset(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? 'Preset').toString(),
        description: (json['description'] ?? '').toString(),
        prompts: (json['prompts'] is List)
            ? (json['prompts'] as List)
                .whereType<Map>()
                .map((e) => PromptTemplate.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : <PromptTemplate>[],
        samplers: json['samplers'] is Map
            ? SamplerSettings.fromJson(Map<String, dynamic>.from(json['samplers'] as Map))
            : SamplerSettings(),
        systemPrompt: (json['system_prompt'] ?? '').toString(),
        jailbreak: (json['jailbreak'] ?? '').toString(),
        impersonationPrompt: (json['impersonation_prompt'] ?? '').toString(),
        newChatPrompt: (json['new_chat_prompt'] ?? '').toString(),
        newGroupChatPrompt: (json['new_group_chat_prompt'] ?? '').toString(),
        newExampleChatPrompt: (json['new_example_chat_prompt'] ?? '').toString(),
        continuePrompt: (json['continue_prompt'] ?? '').toString(),
        continueNudge: (json['continue_nudge_prompt'] ?? '').toString(),
        groupNudge: (json['group_nudge_prompt'] ?? '').toString(),
        assistantPrefill: (json['assistant_prefill'] ?? '').toString(),
        quietPrompt: (json['quiet_prompt'] ?? '').toString(),
        scenarioOverride: (json['scenario_override'] ?? '').toString(),
        personalityOverride: (json['personality_override'] ?? '').toString(),
        maxContextTokens: (json['max_context_tokens'] as num?)?.toInt() ?? 8192,
        maxResponseTokens: (json['max_response_tokens'] as num?)?.toInt() ?? 512,
        insertMeta: json['insert_meta'] != false,
        stripExamples: json['strip_examples'] == true,
        useStopStrings: json['use_stop_strings'] != false,
        includeNames: json['include_names'] != false,
        wrapInQuotes: json['wrap_in_quotes'] == true,
      );

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());
}

/// 内置默认预设（贴近 ST 的 Default 预设）。
Preset buildDefaultPreset({String id = 'default'}) {
  return Preset(
    id: id,
    name: 'Default',
    isDefault: true,
    builtin: true,
    systemPrompt:
        "Write {{char}}'s next reply in a fictional roleplay between {{char}} and {{user}}. "
        'Write in a vivid, detailed, and engaging style. Stay in character at all times.',
    jailbreak: "[Write {{char}}'s next reply in a fictional roleplay between {{char}} and {{user}}.]",
    continueNudge: '[Continue the scene, writing as {{char}}.]',
    impersonationPrompt: '[Write your next reply from the point of view of {{user}}.]',
    newChatPrompt: '[Start a new chat]',
    newGroupChatPrompt: '[Start a new group chat. Group members: {{group}}]',
    newExampleChatPrompt: '[Example Chat]',
    continuePrompt: 'Continue',
    groupNudge: 'Write {{char}}\'s next reply. {{char}} is the narrator and will write the thoughts, '
        'dialogue, and actions of one character at a time.',
    prompts: <PromptTemplate>[
      PromptTemplate(
        id: PromptIds.main,
        name: 'Main Prompt',
        content:
            "Write {{char}}'s next reply in a fictional roleplay between {{char}} and {{user}}. "
            'Write in a vivid, detailed, and engaging style. Stay in character at all times.',
        role: 'system',
        systemPrompt: true,
        marker: true,
      ),
      PromptTemplate(
        id: PromptIds.worldInfoBefore,
        name: 'World Info (before)',
        content: '',
        role: 'system',
        systemPrompt: true,
        marker: true,
      ),
      PromptTemplate(
        id: PromptIds.charDescription,
        name: 'Char Description',
        content: '{{description}}',
        role: 'system',
        systemPrompt: true,
        marker: true,
      ),
      PromptTemplate(
        id: PromptIds.charPersonality,
        name: 'Char Personality',
        content: '{{personality}}',
        role: 'system',
        systemPrompt: true,
        marker: true,
      ),
      PromptTemplate(
        id: PromptIds.scenario,
        name: 'Scenario',
        content: '{{scenario}}',
        role: 'system',
        systemPrompt: true,
        marker: true,
      ),
      PromptTemplate(
        id: PromptIds.personaDescription,
        name: 'Persona Description',
        content: '{{persona}}',
        role: 'system',
        systemPrompt: true,
        marker: true,
      ),
      PromptTemplate(
        id: PromptIds.worldInfoAfter,
        name: 'World Info (after)',
        content: '',
        role: 'system',
        systemPrompt: true,
        marker: true,
      ),
      PromptTemplate(
        id: PromptIds.dialogueExamples,
        name: 'Chat Examples',
        content: '{{mesExamples}}',
        role: 'system',
        systemPrompt: true,
        marker: true,
      ),
      PromptTemplate(
        id: PromptIds.chatHistory,
        name: 'Chat History',
        content: '',
        role: 'system',
        systemPrompt: true,
        marker: true,
      ),
      PromptTemplate(
        id: PromptIds.jailbreak,
        name: 'Jailbreak',
        content: "[Write {{char}}'s next reply in a fictional roleplay between {{char}} and {{user}}.]",
        role: 'system',
        systemPrompt: true,
        marker: true,
      ),
    ],
  );
}

/// 用户人格（Persona）。
class Persona {
  Persona({
    required this.id,
    required this.name,
    this.description = '',
    this.avatarFile,
    this.isDefault = false,
    this.connections = const <String>[],
    this.title = '',
    this.depthPrompt = '',
    this.depthPromptPosition = 0,
    this.depthPromptRole = 0,
    this.depthPromptDepth = 4,
    this.depthPromptScan = false,
    Map<String, dynamic>? metadata,
  }) : metadata = metadata ?? <String, dynamic>{};

  String id;
  String name;
  String description;
  String? avatarFile;
  bool isDefault;

  /// 绑定的角色 id（仅对这些角色生效）；空表示全局。
  List<String> connections;
  String title;
  String depthPrompt;
  int depthPromptPosition;
  int depthPromptRole;
  int depthPromptDepth;
  bool depthPromptScan;
  Map<String, dynamic> metadata;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'description': description,
        'avatarFile': avatarFile,
        'isDefault': isDefault,
        'connections': connections,
        'title': title,
        'depthPrompt': depthPrompt,
        'depthPromptPosition': depthPromptPosition,
        'depthPromptRole': depthPromptRole,
        'depthPromptDepth': depthPromptDepth,
        'depthPromptScan': depthPromptScan,
        'metadata': metadata,
      };

  factory Persona.fromJson(Map<String, dynamic> json) => Persona(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? 'User').toString(),
        description: (json['description'] ?? '').toString(),
        avatarFile: json['avatarFile']?.toString(),
        isDefault: json['isDefault'] == true,
        connections: (json['connections'] is List)
            ? (json['connections'] as List).map((e) => e.toString()).toList()
            : <String>[],
        title: (json['title'] ?? '').toString(),
        depthPrompt: (json['depthPrompt'] ?? '').toString(),
        depthPromptPosition: (json['depthPromptPosition'] as num?)?.toInt() ?? 0,
        depthPromptRole: (json['depthPromptRole'] as num?)?.toInt() ?? 0,
        depthPromptDepth: (json['depthPromptDepth'] as num?)?.toInt() ?? 4,
        depthPromptScan: json['depthPromptScan'] == true,
        metadata: json['metadata'] is Map
            ? Map<String, dynamic>.from(json['metadata'] as Map)
            : <String, dynamic>{},
      );

  Persona copyWith({String? id, String? name, String? description, bool? isDefault}) => Persona(
        id: id ?? this.id,
        name: name ?? this.name,
        description: description ?? this.description,
        avatarFile: avatarFile,
        isDefault: isDefault ?? this.isDefault,
        connections: connections,
        title: title,
        depthPrompt: depthPrompt,
        depthPromptPosition: depthPromptPosition,
        depthPromptRole: depthPromptRole,
        depthPromptDepth: depthPromptDepth,
        depthPromptScan: depthPromptScan,
        metadata: metadata,
      );
}
