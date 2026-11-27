import 'dart:convert';

import 'world_info.dart';

/// Character Card V2 / V3 兼容模型。
///
/// 参考规格：https://github.com/malfoyslastname/character-card-spec-v2
class CharacterCard {
  CharacterCard({
    required this.id,
    this.name = '',
    this.description = '',
    this.personality = '',
    this.scenario = '',
    this.firstMessage = '',
    this.messageExample = '',
    this.creatorNotes = '',
    this.systemPrompt = '',
    this.postHistoryInstructions = '',
    List<String>? alternateGreetings,
    List<String>? tags,
    this.creator = '',
    this.characterVersion = '',
    Map<String, dynamic>? extensions,
    this.characterBook,
    this.avatarFile,
    this.spec = 'chara_card_v2',
    this.specVersion = '2.0',
    this.createDate,
    this.talkativeness = 0.5,
    this.fav = false,
    this.depthPrompt,
    this.creatorNotesMultilingual,
    this.groupOnlyGreetings = false,
  })  : alternateGreetings = alternateGreetings ?? <String>[],
        tags = tags ?? <String>[],
        extensions = extensions ?? <String, dynamic>{};

  /// 内部稳定 id（不使用角色名，避免重名覆盖）。
  String id;

  String name;
  String description;
  String personality;
  String scenario;
  String firstMessage;
  String messageExample;

  /// 给人类看的备注，默认不进提示词。
  String creatorNotes;
  String systemPrompt;
  String postHistoryInstructions;

  List<String> alternateGreetings;
  List<String> tags;
  String creator;
  String characterVersion;
  Map<String, dynamic> extensions;

  /// 角色卡内嵌世界书（character_book）。
  WorldInfoBook? characterBook;

  /// 头像 PNG 相对路径（头像本身同时承载内嵌角色卡数据）。
  String? avatarFile;

  String spec;
  String specVersion;
  DateTime? createDate;
  double talkativeness;
  bool fav;
  String? depthPrompt;
  Map<String, String>? creatorNotesMultilingual;
  bool groupOnlyGreetings;

  /// 所有开场白（first_mes + alternate_greetings）。
  List<String> get allGreetings => <String>[
        if (firstMessage.trim().isNotEmpty) firstMessage,
        ...alternateGreetings.where((g) => g.trim().isNotEmpty),
      ];

  /// 用于列表展示的简短描述。
  String get summary {
    final source = description.trim().isNotEmpty ? description : personality;
    final flat = source.replaceAll(RegExp(r'\s+'), ' ').trim();
    return flat.length > 120 ? '${flat.substring(0, 120)}…' : flat;
  }

  CharacterCard copyWith({
    String? id,
    String? name,
    String? description,
    String? personality,
    String? scenario,
    String? firstMessage,
    String? messageExample,
    String? creatorNotes,
    String? systemPrompt,
    String? postHistoryInstructions,
    List<String>? alternateGreetings,
    List<String>? tags,
    Map<String, dynamic>? extensions,
    WorldInfoBook? characterBook,
    String? avatarFile,
  }) {
    return CharacterCard(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      personality: personality ?? this.personality,
      scenario: scenario ?? this.scenario,
      firstMessage: firstMessage ?? this.firstMessage,
      messageExample: messageExample ?? this.messageExample,
      creatorNotes: creatorNotes ?? this.creatorNotes,
      systemPrompt: systemPrompt ?? this.systemPrompt,
      postHistoryInstructions: postHistoryInstructions ?? this.postHistoryInstructions,
      alternateGreetings: alternateGreetings ?? List<String>.from(this.alternateGreetings),
      tags: tags ?? List<String>.from(this.tags),
      creator: creator,
      characterVersion: characterVersion,
      extensions: extensions ?? Map<String, dynamic>.from(this.extensions),
      characterBook: characterBook ?? this.characterBook,
      avatarFile: avatarFile ?? this.avatarFile,
      spec: spec,
      specVersion: specVersion,
      createDate: createDate,
      talkativeness: talkativeness,
      fav: fav,
      depthPrompt: depthPrompt,
      creatorNotesMultilingual: creatorNotesMultilingual,
      groupOnlyGreetings: groupOnlyGreetings,
    );
  }

  /// 序列化为 V2 规范的 `data` 载荷。
  Map<String, dynamic> toV2Data() {
    return <String, dynamic>{
      'name': name,
      'description': description,
      'personality': personality,
      'scenario': scenario,
      'first_mes': firstMessage,
      'mes_example': messageExample,
      'creator_notes': creatorNotes,
      'system_prompt': systemPrompt,
      'post_history_instructions': postHistoryInstructions,
      'alternate_greetings': alternateGreetings,
      'character_book': characterBook?.toJson(),
      'tags': tags,
      'creator': creator,
      'character_version': characterVersion,
      'extensions': extensions,
    };
  }

  Map<String, dynamic> toV2Json() => <String, dynamic>{
        'spec': 'chara_card_v2',
        'spec_version': '2.0',
        'data': toV2Data(),
      };

  /// 兼容 V1 扁平结构的导出（老客户端可读）。
  Map<String, dynamic> toV1Json() => <String, dynamic>{
        'name': name,
        'description': description,
        'personality': personality,
        'scenario': scenario,
        'first_mes': firstMessage,
        'mes_example': messageExample,
      };

  String toV2JsonString({bool pretty = true}) =>
      pretty ? const JsonEncoder.withIndent('  ').convert(toV2Json()) : jsonEncode(toV2Json());

  /// 从任意版本的卡片 JSON 解析（V1 扁平 / V2 / V3）。
  factory CharacterCard.fromJson(Map<String, dynamic> json, {String? id, String? avatarFile}) {
    // V2/V3 包了一层 data
    final data = (json['data'] is Map<String, dynamic>)
        ? json['data'] as Map<String, dynamic>
        : json;

    String str(String key, [String fallback = '']) {
      final v = data[key];
      if (v == null) return fallback;
      if (v is String) return v;
      return v.toString();
    }

    List<String> strList(String key) {
      final v = data[key];
      if (v is List) return v.map((e) => e?.toString() ?? '').toList();
      if (v is String && v.trim().isNotEmpty) return <String>[v];
      return <String>[];
    }

    final bookRaw = data['character_book'];
    WorldInfoBook? book;
    if (bookRaw is Map<String, dynamic>) {
      book = WorldInfoBook.fromJson(bookRaw);
    } else if (bookRaw is Map) {
      book = WorldInfoBook.fromJson(Map<String, dynamic>.from(bookRaw));
    }

    final ext = data['extensions'];
    final depthPromptRaw = (ext is Map) ? ext['depth_prompt'] : null;

    return CharacterCard(
      id: id ?? str('name').toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_'),
      name: str('name', 'Unnamed'),
      description: str('description'),
      personality: str('personality'),
      scenario: str('scenario'),
      firstMessage: str('first_mes'),
      messageExample: str('mes_example'),
      creatorNotes: str('creator_notes').isNotEmpty ? str('creator_notes') : str('creatorcomment'),
      systemPrompt: str('system_prompt'),
      postHistoryInstructions: str('post_history_instructions'),
      alternateGreetings: strList('alternate_greetings'),
      tags: strList('tags'),
      creator: str('creator'),
      characterVersion: str('character_version'),
      extensions: ext is Map ? Map<String, dynamic>.from(ext) : <String, dynamic>{},
      characterBook: book,
      avatarFile: avatarFile,
      spec: json['spec']?.toString() ?? 'chara_card_v2',
      specVersion: json['spec_version']?.toString() ?? '2.0',
      depthPrompt: depthPromptRaw is Map ? depthPromptRaw['prompt']?.toString() : null,
    );
  }

  /// 兼容 TavernAI / CAI 的松散 JSON（字段名各不相同）。
  factory CharacterCard.fromLooseJson(Map<String, dynamic> json, {String? id}) {
    String pick(List<String> keys) {
      for (final k in keys) {
        final v = json[k];
        if (v is String && v.trim().isNotEmpty) return v;
      }
      return '';
    }

    final name = pick(<String>['name', 'char_name', 'character_name', 'charName']);
    final greetings = <String>[];
    final rawGreets = json['alternate_greetings'] ?? json['alternateGreetings'] ?? json['greetings'];
    if (rawGreets is List) {
      greetings.addAll(rawGreets.map((e) => e?.toString() ?? '').where((e) => e.trim().isNotEmpty));
    }
    final rawTags = json['tags'] ?? json['topics'];
    final tags = rawTags is List ? rawTags.map((e) => e.toString()).toList() : <String>[];

    return CharacterCard(
      id: id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.isEmpty ? 'Unnamed' : name,
      description: pick(<String>['description', 'char_persona', 'charPersona', 'persona', 'desc']),
      personality: pick(<String>['personality', 'char_personality']),
      scenario: pick(<String>['scenario', 'world_scenario', 'worldScenario']),
      firstMessage: pick(<String>['first_mes', 'first_message', 'char_greeting', 'greeting', 'firstMessage']),
      messageExample: pick(<String>['mes_example', 'example_dialogue', 'exampleMessage', 'example_messages']),
      creatorNotes: pick(<String>['creator_notes', 'creatorcomment', 'creator_notes_multilingual']),
      systemPrompt: pick(<String>['system_prompt']),
      postHistoryInstructions: pick(<String>['post_history_instructions', 'jailbreak']),
      alternateGreetings: greetings,
      tags: tags,
      creator: pick(<String>['creator', 'created_by']),
      characterVersion: pick(<String>['character_version', 'version']),
    );
  }

  /// 卡片是否携带可用内容。
  bool get hasContent =>
      name.trim().isNotEmpty ||
      description.trim().isNotEmpty ||
      firstMessage.trim().isNotEmpty;
}
