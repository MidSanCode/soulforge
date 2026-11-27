import 'dart:convert';

import '../api/backend_adapter.dart';
import '../api/llm_client.dart';
import '../models/character.dart';
import '../models/preset.dart';
import '../models/settings.dart';
import '../prompt/prompt_builder.dart';
import 'iteration_engine.dart';
import 'iteration_record.dart';
import 'iteration_service.dart';
import 'iteration_store.dart';

/// 角色锻造服务：用 AI 从零创建角色，或大幅补全现有角色。
///
/// 与 [IterationService] 的分工：
/// - 锻造：从概念到完整角色卡（可能一次生成十几个字段）
/// - 迭代：在已有角色上做定向修改
///
/// 与迭代一样，**每次锻造也留记录**，这样「AI 帮我写的」内容可追溯、
/// 可一键回到生成前的状态。
class CharacterForgeService {
  CharacterForgeService({
    required this.store,
    required this.client,
    CharacterForge? forge,
  }) : forge = forge ?? CharacterForge();

  final IterationStore store;
  final LlmClient client;
  final CharacterForge forge;

  /// 从概念生成一个完整角色卡（不落盘）。
  Future<ForgeOutcome> generate({
    required String concept,
    required ConnectionProfile connection,
    String style = '',
    List<String> tags = const <String>[],
    SamplerSettings? samplers,
  }) async {
    if (concept.trim().isEmpty) {
      return ForgeOutcome.failure('请先描述你想要的角色');
    }

    final prompt = forge.buildCreationPrompt(concept: concept, style: style, tags: tags);
    final raw = await _callModel(
      prompt: prompt,
      connection: connection,
      samplers: samplers,
      maxTokens: 2048,
    );

    if (raw.error != null) {
      return ForgeOutcome.failure(raw.error!);
    }

    final card = forge.parseCreation(raw.text);
    if (card == null) {
      return ForgeOutcome.failure(
        'AI 没有返回可解析的角色 JSON。原始响应片段：\n'
        '${raw.text.length > 400 ? raw.text.substring(0, 400) : raw.text}',
      );
    }

    final score = forge.completeness(card);
    final suggestions = forge.analyze(card);
    return ForgeOutcome(
      ok: true,
      character: card,
      completeness: score,
      suggestions: suggestions,
      rawResponse: raw.text,
      model: connection.model,
      prompt: prompt,
    );
  }

  /// 保存锻造结果并写入一条锻造记录。
  ///
  /// [saveCharacter] 由调用方提供（通常是 `appState.addCharacter`）。
  Future<IterationRecord> saveForged({
    required CharacterCard card,
    required String concept,
    required String model,
    required Future<void> Function(CharacterCard) saveCharacter,
    String prompt = '',
  }) async {
    await saveCharacter(card);

    final now = DateTime.now().millisecondsSinceEpoch;
    final record = IterationRecord(
      id: 'iter_forge_${now}_${now % 997}',
      characterId: card.id,
      characterName: card.name,
      createdAt: now,
      instruction: concept,
      changes: <FieldChange>[
        FieldChange(field: CharacterFields.name, before: '', after: card.name),
        if (card.description.isNotEmpty)
          FieldChange(field: CharacterFields.description, before: '', after: card.description),
        if (card.personality.isNotEmpty)
          FieldChange(field: CharacterFields.personality, before: '', after: card.personality),
        if (card.scenario.isNotEmpty)
          FieldChange(field: CharacterFields.scenario, before: '', after: card.scenario),
        if (card.firstMessage.isNotEmpty)
          FieldChange(field: CharacterFields.firstMessage, before: '', after: card.firstMessage),
        if (card.messageExample.isNotEmpty)
          FieldChange(field: CharacterFields.messageExample, before: '', after: card.messageExample),
      ],
      model: model,
      reasoning: 'AI 从概念「$concept」锻造生成',
      batchId: 'forge_${now}_${now % 997}',
      source: IterationSource.forge,
      applied: true,
      rawResponse: prompt,
      snapshotAfter: card.toV2Json(),
    );
    await store.append(record);
    return record;
  }

  /// 分析角色缺什么，并为每个缺口生成建议稿（需要 AI）。
  ///
  /// 返回的建议带 `sample` 字段，用户可以逐条采纳。
  Future<List<RefinementSuggestion>> suggestImprovements({
    required CharacterCard character,
    required ConnectionProfile connection,
    int maxSuggestions = 3,
    SamplerSettings? samplers,
  }) async {
    final local = forge.analyze(character);
    if (local.isEmpty) return local;

    final targets = local.take(maxSuggestions).toList();
    final prompt = _buildSuggestionPrompt(character, targets);
    final raw = await _callModel(
      prompt: prompt,
      connection: connection,
      samplers: samplers,
      maxTokens: 1536,
    );

    if (raw.error != null) {
      // AI 失败时仍返回本地分析（不带样例）
      return targets;
    }

    final samples = _parseSuggestionSamples(raw.text);
    return targets
        .map((s) => RefinementSuggestion(
              field: s.field,
              reason: s.reason,
              priority: s.priority,
              sample: samples[s.field],
            ))
        .toList();
  }

  String _buildSuggestionPrompt(CharacterCard character, List<RefinementSuggestion> targets) {
    final buffer = StringBuffer();
    buffer.writeln('你在帮用户完善一个角色卡。下面是角色当前已有内容，以及需要补充的字段。');
    buffer.writeln();
    buffer.writeln('## 角色名');
    buffer.writeln(character.name);
    buffer.writeln();
    if (character.description.trim().isNotEmpty) {
      buffer.writeln('## 现有描述');
      buffer.writeln(character.description);
      buffer.writeln();
    }
    if (character.personality.trim().isNotEmpty) {
      buffer.writeln('## 现有性格');
      buffer.writeln(character.personality);
      buffer.writeln();
    }
    buffer.writeln('## 需要补充的字段');
    for (final t in targets) {
      buffer.writeln('- `${t.field}`（${t.fieldLabel}）：${t.reason}');
    }
    buffer.writeln();
    buffer.writeln('## 要求');
    buffer.writeln('- 与现有内容保持一致的语气与世界观');
    buffer.writeln('- 具体、有画面感，不要空泛形容词');
    buffer.writeln('- 中文角色用中文写');
    buffer.writeln();
    buffer.writeln('## 输出格式');
    buffer.writeln('严格输出 JSON，键是字段标识，值是完整内容：');
    buffer.writeln('```json');
    buffer.writeln('{');
    buffer.writeln('  "字段标识": "完整内容"');
    buffer.writeln('}');
    buffer.writeln('```');
    return buffer.toString();
  }

  Map<String, String> _parseSuggestionSamples(String response) {
    final result = <String, String>{};
    var text = response.trim();
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(text);
    if (fence != null) text = fence.group(1)!.trim();
    final start = text.indexOf('{');
    if (start < 0) return result;
    final end = _matchingBrace(text.substring(start));
    if (end < 0) return result;
    try {
      final decoded = jsonDecode(text.substring(start, start + end + 1));
      if (decoded is Map) {
        decoded.forEach((key, value) {
          if (value is String && value.trim().isNotEmpty) {
            result[key.toString()] = value;
          }
        });
      }
    } catch (_) {}
    return result;
  }

  int _matchingBrace(String s) {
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

  Future<_ModelResult> _callModel({
    required String prompt,
    required ConnectionProfile connection,
    SamplerSettings? samplers,
    int maxTokens = 2048,
  }) async {
    try {
      final request = GenerationRequest(
        messages: <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'system', content: '你是一个严谨的 JSON 生成器，只输出要求的 JSON。'),
          BuiltPromptMessage(role: 'user', content: prompt, source: 'forge'),
        ],
        connection: connection,
        samplers: samplers ?? SamplerSettings(),
        maxTokens: maxTokens,
        stream: false,
      );
      final text = await client.complete(request);
      return _ModelResult(text: text);
    } catch (e) {
      return _ModelResult(error: '调用模型失败：$e');
    }
  }
}

class _ModelResult {
  _ModelResult({this.text = '', this.error});
  final String text;
  final String? error;
}

/// 锻造结果。
class ForgeOutcome {
  ForgeOutcome({
    required this.ok,
    this.character,
    this.completeness = 0,
    this.suggestions = const <RefinementSuggestion>[],
    this.rawResponse = '',
    this.model = '',
    this.prompt = '',
    this.error = '',
  });

  final bool ok;
  final CharacterCard? character;

  /// 完整度评分 0-100。
  final int completeness;
  final List<RefinementSuggestion> suggestions;
  final String rawResponse;
  final String model;
  final String prompt;
  final String error;

  factory ForgeOutcome.failure(String error) => ForgeOutcome(ok: false, error: error);
}
