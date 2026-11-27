import 'dart:convert';

import '../models/character.dart';
import 'iteration_record.dart';

/// AI 自迭代引擎。
///
/// 职责：
/// 1. 把角色当前设定 + 用户指令组装成结构化提示词；
/// 2. 解析 AI 返回的 JSON 提案；
/// 3. 生成可回滚的变更记录。
///
/// 刻意不直接调用 LLM —— 调用方传入已生成的文本，
/// 这样引擎可以独立测试，也便于复用不同的后端。
class IterationEngine {
  IterationEngine();

  /// 构建迭代提示词。
  ///
  /// 要求 AI 输出严格 JSON，便于解析。
  String buildPrompt({
    required CharacterCard character,
    required IterationRequest request,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('你是一位专业的角色设定编辑。请根据用户指令修改角色设定。');
    buffer.writeln();
    buffer.writeln('## 当前角色设定');
    buffer.writeln();

    for (final field in CharacterFields.all) {
      if (request.preserveFields.contains(field)) continue;
      final value = _readField(character, field);
      if (value.trim().isEmpty) continue;
      buffer.writeln('### ${FieldChange.labelFor(field)} (`$field`)');
      buffer.writeln('```');
      buffer.writeln(value);
      buffer.writeln('```');
      buffer.writeln();
    }

    buffer.writeln('## 用户指令');
    buffer.writeln(request.instruction);
    buffer.writeln();

    buffer.writeln('## 修改要求');
    if (request.targetFields.isNotEmpty) {
      final allowed = request.targetFields.map(FieldChange.labelFor).join('、');
      buffer.writeln('- **只允许修改这些字段**：$allowed');
    } else {
      buffer.writeln('- 可以修改任何内容字段，但只改真正需要改的部分');
    }
    if (request.preserveFields.isNotEmpty) {
      final forbidden = request.preserveFields.map(FieldChange.labelFor).join('、');
      buffer.writeln('- **禁止修改**：$forbidden');
    }
    buffer.writeln('- 最多修改 ${request.maxFields} 个字段');
    if (request.creativity < 0.3) {
      buffer.writeln('- 保持克制：只做最小必要改动，保留原有措辞与风格');
    } else if (request.creativity > 0.7) {
      buffer.writeln('- 可以较大幅度改写，让内容更丰满');
    }
    buffer.writeln('- 保持语言一致（中文角色用中文改写）');
    buffer.writeln('- 不要凭空添加与原设定矛盾的内容');
    buffer.writeln();

    buffer.writeln('## 输出格式');
    buffer.writeln('严格输出以下 JSON，不要有任何额外文字或 markdown 代码块标记：');
    buffer.writeln('```json');
    buffer.writeln('{');
    buffer.writeln('  "reasoning": "用一两句话说明你为什么这样改",');
    buffer.writeln('  "changes": [');
    buffer.writeln('    {');
    buffer.writeln('      "field": "字段标识",');
    buffer.writeln('      "after": "修改后的完整内容"');
    buffer.writeln('    }');
    buffer.writeln('  ]');
    buffer.writeln('}');
    buffer.writeln('```');
    buffer.writeln();
    buffer.writeln('`field` 必须是以下之一：${CharacterFields.all.join(', ')}');
    buffer.writeln('`after` 必须是该字段的**完整新内容**，不是增量片段。');
    buffer.writeln('如果没有需要修改的地方，返回空的 changes 数组。');

    return buffer.toString();
  }

  /// 解析 AI 的响应。
  ///
  /// 容错处理：
  /// - 去掉 markdown 代码块标记
  /// - 提取第一个完整的 JSON 对象
  /// - 字段名未知或内容未变时跳过
  IterationProposal parseResponse(String response, CharacterCard character) {
    final jsonText = _extractJson(response);
    if (jsonText == null) {
      return IterationProposal(
        changes: const <FieldChange>[],
        reasoning: '',
        rawResponse: response,
      );
    }

    Map<String, dynamic>? parsed;
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is Map) parsed = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return IterationProposal(
        changes: const <FieldChange>[],
        rawResponse: response,
      );
    }

    if (parsed == null) {
      return IterationProposal(changes: const <FieldChange>[], rawResponse: response);
    }

    final reasoning = (parsed['reasoning'] ?? '').toString();
    final rawChanges = parsed['changes'];
    final changes = <FieldChange>[];

    if (rawChanges is List) {
      for (final item in rawChanges) {
        if (item is! Map) continue;
        final field = (item['field'] ?? '').toString().trim();
        if (field.isEmpty) continue;
        if (!CharacterFields.all.contains(field)) continue;

        final after = (item['after'] ?? '').toString();
        final before = _readField(character, field);
        // 内容没变就跳过
        if (after == before) continue;
        // 空内容视为删除意图，但保护 name 不被清空
        if (after.trim().isEmpty && field == CharacterFields.name) continue;

        changes.add(FieldChange(field: field, before: before, after: after));
      }
    }

    return IterationProposal(
      changes: changes,
      reasoning: reasoning,
      rawResponse: response,
    );
  }

  /// 应用变更到角色（返回新对象，不修改原对象）。
  CharacterCard apply(CharacterCard character, List<FieldChange> changes) {
    var result = character;
    for (final change in changes) {
      result = _writeField(result, change.field, change.after);
    }
    return result;
  }

  /// 回滚一组变更（返回新对象）。
  CharacterCard revert(CharacterCard character, List<FieldChange> changes) {
    var result = character;
    // 反向应用
    for (final change in changes.reversed) {
      result = _writeField(result, change.field, change.before);
    }
    return result;
  }

  /// 检查回滚是否安全：当前内容是否仍等于 after。
  ///
  /// 如果用户在这之后又手动改过，直接回滚会覆盖用户的手动修改，
  /// 需要提示用户。
  List<String> revertConflicts(CharacterCard character, List<FieldChange> changes) {
    final conflicts = <String>[];
    for (final change in changes) {
      final current = _readField(character, change.field);
      if (current != change.after) {
        conflicts.add(change.field);
      }
    }
    return conflicts;
  }

  // ---------- 字段读写 ----------

  String _readField(CharacterCard c, String field) {
    switch (field) {
      case CharacterFields.name:
        return c.name;
      case CharacterFields.description:
        return c.description;
      case CharacterFields.personality:
        return c.personality;
      case CharacterFields.scenario:
        return c.scenario;
      case CharacterFields.firstMessage:
        return c.firstMessage;
      case CharacterFields.messageExample:
        return c.messageExample;
      case CharacterFields.systemPrompt:
        return c.systemPrompt;
      case CharacterFields.postHistoryInstructions:
        return c.postHistoryInstructions;
      case CharacterFields.creatorNotes:
        return c.creatorNotes;
      case CharacterFields.alternateGreetings:
        return c.alternateGreetings.join('\n---\n');
      case CharacterFields.tags:
        return c.tags.join(', ');
      default:
        return '';
    }
  }

  CharacterCard _writeField(CharacterCard c, String field, String value) {
    switch (field) {
      case CharacterFields.name:
        return c.copyWith(name: value.trim());
      case CharacterFields.description:
        return c.copyWith(description: value);
      case CharacterFields.personality:
        return c.copyWith(personality: value);
      case CharacterFields.scenario:
        return c.copyWith(scenario: value);
      case CharacterFields.firstMessage:
        return c.copyWith(firstMessage: value);
      case CharacterFields.messageExample:
        return c.copyWith(messageExample: value);
      case CharacterFields.systemPrompt:
        return c.copyWith(systemPrompt: value);
      case CharacterFields.postHistoryInstructions:
        return c.copyWith(postHistoryInstructions: value);
      case CharacterFields.creatorNotes:
        return c.copyWith(creatorNotes: value);
      case CharacterFields.alternateGreetings:
        return c.copyWith(
          alternateGreetings: value
              .split('\n---\n')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList(),
        );
      case CharacterFields.tags:
        return c.copyWith(
          tags: value
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList(),
        );
      default:
        return c;
    }
  }

  // ---------- JSON 提取 ----------

  /// 从可能包含 markdown 或多余文字的响应中提取 JSON 对象。
  String? _extractJson(String text) {
    var s = text.trim();
    if (s.isEmpty) return null;

    // 去掉 ```json ... ``` 包裹
    final fenceMatch = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(s);
    if (fenceMatch != null) {
      s = fenceMatch.group(1)!.trim();
    }

    // 已经是纯 JSON
    if (s.startsWith('{')) {
      final end = _findMatchingBrace(s);
      if (end > 0) return s.substring(0, end + 1);
      return s;
    }

    // 在文本中找第一个 JSON 对象
    final start = s.indexOf('{');
    if (start < 0) return null;
    final end = _findMatchingBrace(s.substring(start));
    if (end < 0) return null;
    return s.substring(start, start + end + 1);
  }

  /// 找到与首字符 `{` 匹配的 `}` 位置，正确处理字符串与转义。
  int _findMatchingBrace(String s) {
    if (!s.startsWith('{')) return -1;
    var depth = 0;
    var inString = false;
    var escaped = false;

    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }
}

/// 角色完善建议。
class RefinementSuggestion {
  RefinementSuggestion({
    required this.field,
    required this.reason,
    this.priority = 1,
    this.sample,
  });

  /// 需要完善的字段。
  final String field;

  /// 为什么建议完善。
  final String reason;

  /// 优先级 1-3（1 最高）。
  final int priority;

  /// 示例内容（AI 生成的建议稿）。
  final String? sample;

  String get fieldLabel => FieldChange.labelFor(field);
}

/// 角色锻造助手：分析角色完整性并给出建议。
///
/// 与 [IterationEngine] 的分工：
/// - 锻造助手：从零开始或大幅补全（「帮我完善这个角色」）
/// - 迭代引擎：在现有基础上做定向修改（「让她更冷淡」）
class CharacterForge {
  CharacterForge();

  /// 分析角色缺什么（纯本地规则，不调用 AI）。
  ///
  /// 返回按优先级排序的建议列表。
  List<RefinementSuggestion> analyze(CharacterCard character) {
    final suggestions = <RefinementSuggestion>[];

    void check(
      String field,
      String value,
      String reason, {
      int priority = 2,
      int minLength = 20,
    }) {
      if (value.trim().length < minLength) {
        suggestions.add(RefinementSuggestion(
          field: field,
          reason: reason,
          priority: priority,
        ));
      }
    }

    // 角色名是必需的
    if (character.name.trim().isEmpty || character.name.trim() == '新角色') {
      suggestions.add(RefinementSuggestion(
        field: CharacterFields.name,
        reason: '还没有名字',
        priority: 1,
      ));
    }

    check(
      CharacterFields.description,
      character.description,
      '缺少角色描述 —— 这是模型理解角色最重要的信息',
      priority: 1,
      minLength: 50,
    );
    check(
      CharacterFields.firstMessage,
      character.firstMessage,
      '缺少开场白 —— 新对话时没有内容可显示',
      priority: 1,
      minLength: 10,
    );
    check(
      CharacterFields.personality,
      character.personality,
      '缺少性格描述 —— 角色行为会缺少一致性',
      priority: 2,
      minLength: 10,
    );
    check(
      CharacterFields.scenario,
      character.scenario,
      '缺少场景设定 —— 对话缺少环境锚点',
      priority: 2,
      minLength: 10,
    );
    check(
      CharacterFields.messageExample,
      character.messageExample,
      '缺少对话示例 —— 模型难以模仿角色的说话风格',
      priority: 3,
      minLength: 30,
    );

    if (character.alternateGreetings.isEmpty) {
      suggestions.add(RefinementSuggestion(
        field: CharacterFields.alternateGreetings,
        reason: '只有一个开场白 —— 添加备用开场白可增加重玩价值',
        priority: 3,
      ));
    }

    if (character.tags.isEmpty) {
      suggestions.add(RefinementSuggestion(
        field: CharacterFields.tags,
        reason: '没有标签 —— 标签有助于在角色库中检索',
        priority: 3,
      ));
    }

    // 常见质量问题检测
    if (character.description.contains('{{user}}') &&
        !character.description.contains('{{char}}')) {
      suggestions.add(RefinementSuggestion(
        field: CharacterFields.description,
        reason: '描述里只提到 {{user}} 没提到 {{char}} —— 检查是否写反了',
        priority: 2,
      ));
    }

    // 描述过长（超出常见上下文预算）
    if (character.description.length > 6000) {
      suggestions.add(RefinementSuggestion(
        field: CharacterFields.description,
        reason: '描述超过 6000 字 —— 会挤占对话历史空间，建议精简',
        priority: 2,
      ));
    }

    suggestions.sort((a, b) => a.priority.compareTo(b.priority));
    return suggestions;
  }

  /// 角色完整度评分 0-100。
  int completeness(CharacterCard character) {
    var score = 0;

    // 名字 15 分
    if (character.name.trim().isNotEmpty && character.name.trim() != '新角色') {
      score += 15;
    }
    // 描述 30 分（按长度给分）
    final descLen = character.description.trim().length;
    if (descLen > 0) score += (descLen / 50).clamp(0, 1).toInt() * 10 + 20;
    // 开场白 20 分
    if (character.firstMessage.trim().length > 10) score += 20;
    // 性格 12 分
    if (character.personality.trim().isNotEmpty) score += 12;
    // 场景 10 分
    if (character.scenario.trim().isNotEmpty) score += 10;
    // 示例 8 分
    if (character.messageExample.trim().isNotEmpty) score += 8;
    // 备用开场 3 分
    if (character.alternateGreetings.isNotEmpty) score += 3;
    // 标签 2 分
    if (character.tags.isNotEmpty) score += 2;

    return score.clamp(0, 100);
  }

  /// 构建「从零生成角色」的提示词。
  String buildCreationPrompt({
    required String concept,
    String style = '',
    List<String> tags = const <String>[],
  }) {
    final buffer = StringBuffer();
    buffer.writeln('你是一位专业的角色设计师。请根据用户的概念设计一个完整的角色卡。');
    buffer.writeln();
    buffer.writeln('## 用户的概念');
    buffer.writeln(concept);
    buffer.writeln();
    if (style.trim().isNotEmpty) {
      buffer.writeln('## 风格要求');
      buffer.writeln(style);
      buffer.writeln();
    }
    if (tags.isNotEmpty) {
      buffer.writeln('## 标签');
      buffer.writeln(tags.join(', '));
      buffer.writeln();
    }
    buffer.writeln('## 设计要求');
    buffer.writeln('- 角色要立体：有欲望、有缺陷、有说话习惯');
    buffer.writeln('- 描述控制在 200-500 字，包含外貌、身份、背景、关键细节');
    buffer.writeln('- 开场白要有画面感，能直接引导对话');
    buffer.writeln('- 对话示例用 <START> 分隔多组，展示说话风格');
    buffer.writeln('- 不要写空泛的形容词堆砌，用具体细节塑造人物');
    buffer.writeln();
    buffer.writeln('## 输出格式');
    buffer.writeln('严格输出以下 JSON，不要有任何额外文字：');
    buffer.writeln('```json');
    buffer.writeln('{');
    buffer.writeln('  "name": "角色名",');
    buffer.writeln('  "description": "角色描述",');
    buffer.writeln('  "personality": "性格特征",');
    buffer.writeln('  "scenario": "场景设定",');
    buffer.writeln('  "firstMessage": "开场白",');
    buffer.writeln('  "messageExample": "对话示例，用 <START> 分隔",');
    buffer.writeln('  "alternateGreetings": ["备用开场白"],');
    buffer.writeln('  "tags": ["标签1", "标签2"]');
    buffer.writeln('}');
    buffer.writeln('```');
    return buffer.toString();
  }

  /// 解析角色生成响应。
  CharacterCard? parseCreation(String response, {String? id}) {
    final jsonText = _extractJson(response);
    if (jsonText == null) return null;

    Map<String, dynamic>? parsed;
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is Map) parsed = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
    if (parsed == null) return null;

    String pick(String key) => (parsed![key] ?? '').toString();
    List<String> pickList(String key) {
      final v = parsed![key];
      if (v is List) {
        return v.map((e) => e.toString()).where((e) => e.trim().isNotEmpty).toList();
      }
      if (v is String && v.trim().isNotEmpty) return <String>[v];
      return <String>[];
    }

    final name = pick('name').trim();
    if (name.isEmpty) return null;

    return CharacterCard(
      id: id ?? '${DateTime.now().microsecondsSinceEpoch}_${DateTime.now().microsecond % 1000}',
      name: name,
      description: pick('description'),
      personality: pick('personality'),
      scenario: pick('scenario'),
      firstMessage: pick('firstMessage'),
      messageExample: pick('messageExample'),
      alternateGreetings: pickList('alternateGreetings'),
      tags: pickList('tags'),
    );
  }

  String? _extractJson(String text) {
    var s = text.trim();
    if (s.isEmpty) return null;
    final fenceMatch = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(s);
    if (fenceMatch != null) s = fenceMatch.group(1)!.trim();
    final start = s.indexOf('{');
    if (start < 0) return null;
    final sub = s.substring(start);
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = 0; i < sub.length; i++) {
      final ch = sub[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) return sub.substring(0, i + 1);
      }
    }
    return null;
  }
}
