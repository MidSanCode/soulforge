import 'dart:convert';

/// 世界书条目的触发位置。
enum WorldInfoPosition {
  /// 插入到角色定义之前（ST: before_char）
  beforeChar,

  /// 插入到角色定义之后（ST: after_char）
  afterChar,

  /// 作为 AN 深度注入（depth）
  atDepth,
}

/// 世界书条目的选择性逻辑（ST 语义）。
enum WorldInfoLogic {
  /// 任一次关键词命中即可
  any,

  /// 所有关键词都必须命中
  all,

  /// 关键词与次关键词都不能命中（NOT）
  notAll,

  /// 次关键词都命中且关键词未命中
  notAny,
}

/// 单条世界书条目，字段与 SillyTavern 的 world_info entries 对齐。
class WorldInfoEntry {
  WorldInfoEntry({
    required this.id,
    this.comment = '',
    List<String>? keys,
    List<String>? secondaryKeys,
    this.content = '',
    this.constant = false,
    this.selective = true,
    this.selectiveLogic = WorldInfoLogic.any,
    this.order = 100,
    this.position = WorldInfoPosition.beforeChar,
    this.depth = 4,
    this.probability = 100,
    this.useProbability = false,
    this.includeNames = false,
    this.caseSensitive = false,
    this.matchWholeWords = false,
    this.scanDepth,
    this.group = '',
    this.vectorized = false,
    this.disable = false,
    this.automationId = '',
    this.role = 0,
    this.excludeRecursion = false,
    this.preventRecursion = false,
    this.delayUntilRecursion = false,
    this.sticky = 0,
    this.cooldown = 0,
    this.delay = 0,
    this.extensions = const <String, dynamic>{},
  })  : keys = keys ?? <String>[],
        secondaryKeys = secondaryKeys ?? <String>[];

  String id;

  /// 条目标题（人类可读，也用于搜索）。
  String comment;
  List<String> keys;
  List<String> secondaryKeys;
  String content;

  /// 常驻条目：不需要关键词命中，总是注入。
  bool constant;
  bool selective;
  WorldInfoLogic selectiveLogic;

  /// 插入优先级，数字越大越靠前（ST 语义）。
  int order;
  WorldInfoPosition position;

  /// atDepth 时使用的深度。
  int depth;

  /// 触发概率（0-100）。
  int probability;
  bool useProbability;

  /// 是否把角色名/人格名当作可匹配关键词。
  bool includeNames;
  bool caseSensitive;
  bool matchWholeWords;

  /// 只在最近 N 条消息中扫描；null 表示用全局设置。
  int? scanDepth;

  /// 条目分组（同组只允许一条命中）。
  String group;

  bool vectorized;
  bool disable;
  String automationId;

  /// 插入角色：0=system, 1=user, 2=assistant。
  int role;

  bool excludeRecursion;
  bool preventRecursion;
  bool delayUntilRecursion;

  /// 粘性：命中后保持 N 轮。
  int sticky;

  /// 冷却：命中后 N 轮内不再触发。
  int cooldown;

  /// 延迟：至少 N 轮之后才可能触发。
  int delay;

  Map<String, dynamic> extensions;

  bool get enabled => !disable;
  bool get hasContent => content.trim().isNotEmpty;
  bool get hasKeys => keys.any((k) => k.trim().isNotEmpty);

  /// 用于界面显示的标题。
  String get title => comment.trim().isNotEmpty
      ? comment
      : (keys.isNotEmpty ? keys.first : '(未命名条目)');

  WorldInfoEntry copyWith({
    String? id,
    String? comment,
    List<String>? keys,
    List<String>? secondaryKeys,
    String? content,
    bool? constant,
    bool? selective,
    WorldInfoLogic? selectiveLogic,
    int? order,
    WorldInfoPosition? position,
    int? depth,
    int? probability,
    bool? useProbability,
    bool? includeNames,
    bool? caseSensitive,
    bool? matchWholeWords,
    int? scanDepth,
    String? group,
    bool? disable,
    int? role,
    int? sticky,
    int? cooldown,
    int? delay,
    Map<String, dynamic>? extensions,
  }) {
    return WorldInfoEntry(
      id: id ?? this.id,
      comment: comment ?? this.comment,
      keys: keys ?? List<String>.from(this.keys),
      secondaryKeys: secondaryKeys ?? List<String>.from(this.secondaryKeys),
      content: content ?? this.content,
      constant: constant ?? this.constant,
      selective: selective ?? this.selective,
      selectiveLogic: selectiveLogic ?? this.selectiveLogic,
      order: order ?? this.order,
      position: position ?? this.position,
      depth: depth ?? this.depth,
      probability: probability ?? this.probability,
      useProbability: useProbability ?? this.useProbability,
      includeNames: includeNames ?? this.includeNames,
      caseSensitive: caseSensitive ?? this.caseSensitive,
      matchWholeWords: matchWholeWords ?? this.matchWholeWords,
      scanDepth: scanDepth ?? this.scanDepth,
      group: group ?? this.group,
      vectorized: vectorized,
      disable: disable ?? this.disable,
      automationId: automationId,
      role: role ?? this.role,
      excludeRecursion: excludeRecursion,
      preventRecursion: preventRecursion,
      delayUntilRecursion: delayUntilRecursion,
      sticky: sticky ?? this.sticky,
      cooldown: cooldown ?? this.cooldown,
      delay: delay ?? this.delay,
      extensions: extensions ?? Map<String, dynamic>.from(this.extensions),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'uid': id,
        'comment': comment,
        'key': keys,
        'keysecondary': secondaryKeys,
        'content': content,
        'constant': constant,
        'selective': selective,
        'selectiveLogic': selectiveLogic.index,
        'order': order,
        'position': position == WorldInfoPosition.beforeChar ? 0 : (position == WorldInfoPosition.afterChar ? 1 : 4),
        'depth': depth,
        'probability': probability,
        'useProbability': useProbability,
        'matchWholeWords': matchWholeWords,
        'caseSensitive': caseSensitive,
        'scanDepth': scanDepth,
        'group': group,
        'vectorized': vectorized,
        'disable': disable,
        'automationId': automationId,
        'role': role,
        'excludeRecursion': excludeRecursion,
        'preventRecursion': preventRecursion,
        'delayUntilRecursion': delayUntilRecursion,
        'sticky': sticky,
        'cooldown': cooldown,
        'delay': delay,
        'extensions': extensions,
      };

  factory WorldInfoEntry.fromJson(Map<String, dynamic> json, {String? fallbackId}) {
    List<String> list(String a, [String? b]) {
      final v = json[a] ?? (b != null ? json[b] : null);
      if (v is List) return v.map((e) => e.toString()).toList();
      if (v is String && v.trim().isNotEmpty) return <String>[v];
      return <String>[];
    }

    int intOf(String key, int fallback) {
      final v = json[key];
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v) ?? fallback;
      return fallback;
    }

    bool boolOf(String key, bool fallback) {
      final v = json[key];
      if (v is bool) return v;
      if (v is num) return v != 0;
      if (v is String) return v.toLowerCase() == 'true';
      return fallback;
    }

    final posRaw = json['position'];
    WorldInfoPosition pos;
    if (posRaw is String) {
      switch (posRaw) {
        case 'after_char':
        case 'afterChar':
          pos = WorldInfoPosition.afterChar;
          break;
        case 'at_depth':
        case 'atDepth':
          pos = WorldInfoPosition.atDepth;
          break;
        default:
          pos = WorldInfoPosition.beforeChar;
      }
    } else {
      final n = posRaw is num ? posRaw.toInt() : 0;
      // ST 里 0=before_char, 1=after_char, 4=at_depth（2/3 为作者注位置）
      if (n == 1 || n == 3) {
        pos = WorldInfoPosition.afterChar;
      } else if (n == 4 || n == 2) {
        pos = WorldInfoPosition.atDepth;
      } else {
        pos = WorldInfoPosition.beforeChar;
      }
    }

    final logicRaw = json['selectiveLogic'];
    WorldInfoLogic logic = WorldInfoLogic.any;
    if (logicRaw is num) {
      logic = WorldInfoLogic.values[logicRaw.toInt().clamp(0, WorldInfoLogic.values.length - 1)];
    } else if (logicRaw is String) {
      logic = WorldInfoLogic.values.firstWhere(
        (e) => e.name.toLowerCase() == logicRaw.toLowerCase(),
        orElse: () => WorldInfoLogic.any,
      );
    }

    final ext = json['extensions'];

    return WorldInfoEntry(
      id: (json['uid'] ?? json['id'] ?? fallbackId ?? '').toString(),
      comment: (json['comment'] ?? json['name'] ?? json['title'] ?? '').toString(),
      keys: list('key', 'keys'),
      secondaryKeys: list('keysecondary', 'secondary_keys'),
      content: (json['content'] ?? json['entry'] ?? '').toString(),
      constant: boolOf('constant', false),
      selective: boolOf('selective', true),
      selectiveLogic: logic,
      order: intOf('order', 100),
      position: pos,
      depth: intOf('depth', 4),
      probability: intOf('probability', 100),
      useProbability: boolOf('useProbability', false),
      includeNames: boolOf('matchPersonaDescription', false) || boolOf('includeNames', false),
      caseSensitive: boolOf('caseSensitive', false),
      matchWholeWords: boolOf('matchWholeWords', false),
      scanDepth: json['scanDepth'] == null ? null : intOf('scanDepth', 4),
      group: (json['group'] ?? '').toString(),
      vectorized: boolOf('vectorized', false),
      disable: boolOf('disable', false),
      automationId: (json['automationId'] ?? '').toString(),
      role: intOf('role', 0),
      excludeRecursion: boolOf('excludeRecursion', false),
      preventRecursion: boolOf('preventRecursion', false),
      delayUntilRecursion: boolOf('delayUntilRecursion', false),
      sticky: intOf('sticky', 0),
      cooldown: intOf('cooldown', 0),
      delay: intOf('delay', 0),
      extensions: ext is Map ? Map<String, dynamic>.from(ext) : <String, dynamic>{},
    );
  }
}

/// 一本世界书（SillyTavern world info file）。
class WorldInfoBook {
  WorldInfoBook({
    required this.id,
    required this.name,
    List<WorldInfoEntry>? entries,
    this.scanDepth = 4,
    this.tokenBudget = 2048,
    this.recursive = false,
    this.caseSensitive = false,
    this.matchWholeWords = false,
    this.description = '',
    this.source = 'local',
  }) : entries = entries ?? <WorldInfoEntry>[];

  String id;
  String name;
  List<WorldInfoEntry> entries;

  /// 扫描最近 N 条消息。
  int scanDepth;

  /// 世界书注入的 token 预算（近似字符预算）。
  int tokenBudget;

  bool recursive;
  bool caseSensitive;
  bool matchWholeWords;
  String description;

  /// local / character / imported
  String source;

  int get enabledCount => entries.where((e) => e.enabled).length;

  /// ST 的世界书文件是「文件名 -> 条目字典」的扁平 JSON。
  /// 这里同时支持导出为 ST 格式与自有格式。
  Map<String, dynamic> toStFormat() {
    final map = <String, dynamic>{};
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      final uid = e.id.isEmpty ? i.toString() : e.id;
      map[uid] = e.toJson();
    }
    return map;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'scanDepth': scanDepth,
        'tokenBudget': tokenBudget,
        'recursive': recursive,
        'caseSensitive': caseSensitive,
        'matchWholeWords': matchWholeWords,
        'description': description,
        'source': source,
        'entries': entries.map((e) => e.toJson()).toList(),
      };

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory WorldInfoBook.fromJson(Map<String, dynamic> json, {String? id, String? name}) {
    // 自有格式
    if (json['entries'] is List) {
      return WorldInfoBook(
        id: id ?? (json['id'] ?? '').toString(),
        name: name ?? (json['name'] ?? 'World').toString(),
        entries: (json['entries'] as List)
            .whereType<Map>()
            .map((e) => WorldInfoEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        scanDepth: (json['scanDepth'] as num?)?.toInt() ?? 4,
        tokenBudget: (json['tokenBudget'] as num?)?.toInt() ?? 2048,
        recursive: json['recursive'] == true,
        caseSensitive: json['caseSensitive'] == true,
        matchWholeWords: json['matchWholeWords'] == true,
        description: (json['description'] ?? '').toString(),
        source: (json['source'] ?? 'local').toString(),
      );
    }

    // ST 扁平格式：{ "0": {...}, "1": {...} } 或 {"entries": {...}}
    final container = json['entries'] is Map ? Map<String, dynamic>.from(json['entries'] as Map) : json;
    final entries = <WorldInfoEntry>[];
    container.forEach((key, value) {
      if (value is Map) {
        entries.add(WorldInfoEntry.fromJson(Map<String, dynamic>.from(value), fallbackId: key));
      }
    });
    return WorldInfoBook(
      id: id ?? '',
      name: name ?? 'World',
      entries: entries,
    );
  }
}
