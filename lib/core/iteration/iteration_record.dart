import 'dart:convert';

/// 一次 AI 自迭代的记录。
///
/// 每次 AI 修改角色设定都会生成一条记录，支持查看、对比与回滚。
/// 记录是不可变的（回滚会产生新记录），这样历史链完整可追溯。
class IterationRecord {
  IterationRecord({
    required this.id,
    required this.characterId,
    required this.createdAt,
    required this.instruction,
    required this.changes,
    this.model = '',
    this.reasoning = '',
    this.applied = false,
    this.reverted = false,
    this.revertedBy,
    this.batchId = '',
    this.characterName = '',
    this.source = IterationSource.manual,
    this.failed = false,
    this.error = '',
    this.rawResponse = '',
    this.snapshotBefore,
    this.snapshotAfter,
  });

  final String id;
  final String characterId;

  /// Unix 毫秒。
  final int createdAt;

  /// 用户给出的迭代指令，例如「让她的性格更冷淡一些」。
  final String instruction;

  /// 具体字段变更列表。
  final List<FieldChange> changes;

  /// 使用的模型名。
  final String model;

  /// AI 给出的修改理由。
  final String reasoning;

  /// 是否已应用到角色。
  bool applied;

  /// 是否已被回滚。
  bool reverted;

  /// 回滚这条记录的记录 id。
  String? revertedBy;

  /// 同一次迭代可能产生多条记录（多字段），用 batchId 关联。
  final String batchId;

  /// 记录时的角色名（角色被删后仍可读）。
  final String characterName;

  /// 迭代来源：手动触发、自动迭代、锻造补全。
  final IterationSource source;

  /// 本次迭代是否失败（失败也要留档，便于排查与重试）。
  bool failed;

  /// 失败原因。
  final String error;

  /// AI 原始响应（保留以便复核解析是否出错）。
  final String rawResponse;

  /// 应用前的完整角色快照（V2 JSON），用于整角色级恢复。
  final Map<String, dynamic>? snapshotBefore;

  /// 应用后的完整角色快照。
  Map<String, dynamic>? snapshotAfter;

  /// 变更的字段名列表。
  List<String> get fieldNames => changes.map((c) => c.field).toList();

  /// 是否有实际变更。
  bool get hasChanges => changes.any((c) => c.hasChange);

  /// 面向用户的简短描述。
  String get summary {
    if (failed) return '失败：${error.isEmpty ? "未知错误" : error}';
    if (changes.isEmpty) return '无变更';
    final fields = fieldNames.map(FieldChange.labelFor).join('、');
    return '$fields（${changes.length} 处）';
  }

  /// 记录产生的时间。
  DateTime get createdAtTime => DateTime.fromMillisecondsSinceEpoch(createdAt);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'characterId': characterId,
        'characterName': characterName,
        'createdAt': createdAt,
        'instruction': instruction,
        'changes': changes.map((e) => e.toJson()).toList(),
        'model': model,
        'reasoning': reasoning,
        'applied': applied,
        'reverted': reverted,
        'revertedBy': revertedBy,
        'batchId': batchId,
        'source': source.name,
        'failed': failed,
        'error': error,
        'rawResponse': rawResponse,
        if (snapshotBefore != null) 'snapshotBefore': snapshotBefore,
        if (snapshotAfter != null) 'snapshotAfter': snapshotAfter,
      };

  factory IterationRecord.fromJson(Map<String, dynamic> json) => IterationRecord(
        id: (json['id'] ?? '').toString(),
        characterId: (json['characterId'] ?? '').toString(),
        characterName: (json['characterName'] ?? '').toString(),
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
        instruction: (json['instruction'] ?? '').toString(),
        changes: (json['changes'] is List)
            ? (json['changes'] as List)
                .whereType<Map>()
                .map((e) => FieldChange.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : <FieldChange>[],
        model: (json['model'] ?? '').toString(),
        reasoning: (json['reasoning'] ?? '').toString(),
        applied: json['applied'] == true,
        reverted: json['reverted'] == true,
        revertedBy: json['revertedBy']?.toString(),
        batchId: (json['batchId'] ?? '').toString(),
        source: IterationSource.values.firstWhere(
          (s) => s.name == (json['source'] ?? '').toString(),
          orElse: () => IterationSource.manual,
        ),
        failed: json['failed'] == true,
        error: (json['error'] ?? '').toString(),
        rawResponse: (json['rawResponse'] ?? '').toString(),
        snapshotBefore: json['snapshotBefore'] is Map
            ? Map<String, dynamic>.from(json['snapshotBefore'] as Map)
            : null,
        snapshotAfter: json['snapshotAfter'] is Map
            ? Map<String, dynamic>.from(json['snapshotAfter'] as Map)
            : null,
      );
}

/// 迭代触发来源。
enum IterationSource {
  /// 用户在界面上手动下达指令。
  manual,

  /// AI 自主迭代（自动完善循环）。
  auto,

  /// 从零锻造角色。
  forge,

  /// 回滚操作本身产生的记录。
  revert,
}

extension IterationSourceLabel on IterationSource {
  String get label {
    switch (this) {
      case IterationSource.manual:
        return '手动迭代';
      case IterationSource.auto:
        return '自动迭代';
      case IterationSource.forge:
        return 'AI 锻造';
      case IterationSource.revert:
        return '回滚';
    }
  }
}

/// 单个字段的变更。
class FieldChange {
  FieldChange({
    required this.field,
    required this.before,
    required this.after,
  });

  /// 字段标识，对应 [CharacterFields] 中的常量。
  final String field;
  final String before;
  final String after;

  bool get hasChange => before != after;

  /// 简化的行级 diff，用于界面展示。
  List<DiffLine> diff() {
    if (before == after) return <DiffLine>[];
    final beforeLines = before.split('\n');
    final afterLines = after.split('\n');

    // 简单的 LCS diff
    final lcs = _lcs(beforeLines, afterLines);
    final result = <DiffLine>[];
    var i = 0;
    var j = 0;
    var k = 0;
    while (i < beforeLines.length || j < afterLines.length) {
      if (k < lcs.length &&
          i < beforeLines.length &&
          j < afterLines.length &&
          beforeLines[i] == lcs[k] &&
          afterLines[j] == lcs[k]) {
        result.add(DiffLine(DiffType.context, beforeLines[i]));
        i++;
        j++;
        k++;
      } else {
        // 找出被删除与被新增的
        while (i < beforeLines.length && (k >= lcs.length || beforeLines[i] != lcs[k])) {
          result.add(DiffLine(DiffType.removed, beforeLines[i]));
          i++;
        }
        while (j < afterLines.length && (k >= lcs.length || afterLines[j] != lcs[k])) {
          result.add(DiffLine(DiffType.added, afterLines[j]));
          j++;
        }
      }
    }
    return result;
  }

  static List<String> _lcs(List<String> a, List<String> b) {
    final m = a.length;
    final n = b.length;
    // 长文本退化为逐行比较，避免 O(mn) 内存爆炸
    if (m * n > 250000) {
      final common = <String>[];
      for (var i = 0; i < m && i < n; i++) {
        if (a[i] == b[i]) common.add(a[i]);
      }
      return common;
    }
    final dp = List<List<int>>.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
    for (var i = m - 1; i >= 0; i--) {
      for (var j = n - 1; j >= 0; j--) {
        dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1 : (dp[i + 1][j] > dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1]);
      }
    }
    final result = <String>[];
    var i = 0;
    var j = 0;
    while (i < m && j < n) {
      if (a[i] == b[j]) {
        result.add(a[i]);
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        i++;
      } else {
        j++;
      }
    }
    return result;
  }

  static String labelFor(String field) {
    switch (field) {
      case CharacterFields.name:
        return '角色名';
      case CharacterFields.description:
        return '角色描述';
      case CharacterFields.personality:
        return '性格';
      case CharacterFields.scenario:
        return '场景';
      case CharacterFields.firstMessage:
        return '开场白';
      case CharacterFields.messageExample:
        return '对话示例';
      case CharacterFields.systemPrompt:
        return '系统提示词';
      case CharacterFields.postHistoryInstructions:
        return '历史后指令';
      case CharacterFields.creatorNotes:
        return '创作者备注';
      case CharacterFields.alternateGreetings:
        return '备用开场白';
      case CharacterFields.tags:
        return '标签';
      default:
        return field;
    }
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'field': field,
        'before': before,
        'after': after,
      };

  factory FieldChange.fromJson(Map<String, dynamic> json) => FieldChange(
        field: (json['field'] ?? '').toString(),
        before: (json['before'] ?? '').toString(),
        after: (json['after'] ?? '').toString(),
      );
}

enum DiffType { context, added, removed }

class DiffLine {
  DiffLine(this.type, this.text);
  final DiffType type;
  final String text;
}

/// 角色可迭代的字段标识。
class CharacterFields {
  CharacterFields._();

  static const String name = 'name';
  static const String description = 'description';
  static const String personality = 'personality';
  static const String scenario = 'scenario';
  static const String firstMessage = 'firstMessage';
  static const String messageExample = 'messageExample';
  static const String systemPrompt = 'systemPrompt';
  static const String postHistoryInstructions = 'postHistoryInstructions';
  static const String creatorNotes = 'creatorNotes';
  static const String alternateGreetings = 'alternateGreetings';
  static const String tags = 'tags';

  /// 全部可迭代字段。
  static const List<String> all = <String>[
    name,
    description,
    personality,
    scenario,
    firstMessage,
    messageExample,
    systemPrompt,
    postHistoryInstructions,
    creatorNotes,
    alternateGreetings,
    tags,
  ];

  /// 建议参与「完善」的字段（排除元数据）。
  static const List<String> contentFields = <String>[
    description,
    personality,
    scenario,
    firstMessage,
    messageExample,
    alternateGreetings,
  ];
}

/// 一次 AI 迭代请求。
class IterationRequest {
  IterationRequest({
    required this.instruction,
    this.targetFields = const <String>[],
    this.preserveFields = const <String>[],
    this.creativity = 0.7,
    this.maxFields = 5,
  });

  /// 自然语言指令。
  final String instruction;

  /// 只改这些字段；为空则让 AI 自行决定。
  final List<String> targetFields;

  /// 不允许改动的字段。
  final List<String> preserveFields;

  /// 改写幅度 0-1。
  final double creativity;

  /// 最多改几个字段。
  final int maxFields;
}

/// AI 返回的迭代提案（尚未应用）。
class IterationProposal {
  IterationProposal({
    required this.changes,
    this.reasoning = '',
    this.rawResponse = '',
  });

  final List<FieldChange> changes;
  final String reasoning;
  final String rawResponse;

  bool get isEmpty => changes.isEmpty || !changes.any((c) => c.hasChange);

  /// 转成待应用记录。
  IterationRecord toRecord({
    required String characterId,
    required String instruction,
    required String model,
    String characterName = '',
    IterationSource source = IterationSource.manual,
    Map<String, dynamic>? snapshotBefore,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return IterationRecord(
      id: 'iter_${now}_${now % 997}',
      characterId: characterId,
      characterName: characterName,
      createdAt: now,
      instruction: instruction,
      changes: changes,
      model: model,
      reasoning: reasoning,
      rawResponse: rawResponse,
      batchId: 'batch_${now}_${now % 997}',
      source: source,
      snapshotBefore: snapshotBefore,
    );
  }
}

/// 迭代历史（按角色存储）。
class IterationHistory {
  IterationHistory({List<IterationRecord>? records})
      : records = records ?? <IterationRecord>[];

  final List<IterationRecord> records;

  /// 按时间倒序的已应用记录。
  List<IterationRecord> get applied =>
      records.where((r) => r.applied && !r.reverted).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  /// 全部记录（倒序）。
  List<IterationRecord> get all =>
      List<IterationRecord>.from(records)
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  /// 失败记录（倒序）。
  List<IterationRecord> get failed =>
      records.where((r) => r.failed).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  bool get isEmpty => records.isEmpty;

  int get count => records.length;

  void add(IterationRecord record) {
    records.add(record);
  }

  void remove(String id) {
    records.removeWhere((r) => r.id == id);
  }

  IterationRecord? byId(String id) {
    for (final r in records) {
      if (r.id == id) return r;
    }
    return null;
  }

  IterationRecord? byBatchId(String batchId) {
    for (final r in records) {
      if (r.batchId == batchId) return r;
    }
    return null;
  }

  /// 可以回滚的记录（已应用且未回滚）。
  bool canRevert(String id) {
    final r = byId(id);
    return r != null && r.applied && !r.reverted;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'version': 1,
        'records': records.map((e) => e.toJson()).toList(),
      };

  String toJsonString() => const JsonEncoder.withIndent('\t').convert(toJson());

  factory IterationHistory.fromJson(Map<String, dynamic> json) => IterationHistory(
        records: (json['records'] is List)
            ? (json['records'] as List)
                .whereType<Map>()
                .map((e) => IterationRecord.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : <IterationRecord>[],
      );
}
