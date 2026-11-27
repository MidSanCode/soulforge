import 'dart:convert';

import '../api/backend_adapter.dart';
import '../api/llm_client.dart';
import '../models/character.dart';
import '../models/preset.dart';
import '../models/settings.dart';
import '../prompt/prompt_builder.dart';
import 'iteration_engine.dart';
import 'iteration_record.dart';
import 'iteration_store.dart';

/// 迭代执行结果。
class IterationOutcome {
  IterationOutcome({
    required this.ok,
    this.proposal,
    this.record,
    this.updatedCharacter,
    this.message = '',
    this.error = '',
  });

  final bool ok;
  final IterationProposal? proposal;
  final IterationRecord? record;

  /// 应用后的新角色（仅 ok 且有变更时非空）。
  final CharacterCard? updatedCharacter;
  final String message;
  final String error;

  bool get hasChanges => proposal != null && !proposal!.isEmpty;

  factory IterationOutcome.failure(String error) =>
      IterationOutcome(ok: false, error: error, message: error);
}

/// AI 自迭代服务。
///
/// 职责边界：
/// - [IterationEngine] 只做提示词组装与解析（纯函数，可单测）
/// - 本服务负责真正调用 LLM、落记录、应用变更、回滚
///
/// **每次迭代都会留记录**，包括失败与无变更的情况：
/// 失败记录带 `failed=true` 与错误原因，方便事后排查与重试。
class IterationService {
  IterationService({
    required this.store,
    required this.client,
    IterationEngine? engine,
  }) : engine = engine ?? IterationEngine();

  final IterationStore store;
  final LlmClient client;
  final IterationEngine engine;

  /// 执行一次迭代（生成提案但不应用）。
  ///
  /// [dryRun] 为 true 时只返回提案，不写记录。
  /// [source] 决定记录里的来源标记（手动 / 自动 / 插件），
  /// 界面靠它区分「我让它改的」和「它自己改的」。
  Future<IterationOutcome> propose({
    required CharacterCard character,
    required IterationRequest request,
    required ConnectionProfile connection,
    SamplerSettings? samplers,
    bool dryRun = false,
    IterationSource source = IterationSource.manual,
  }) async {
    final prompt = engine.buildPrompt(character: character, request: request);
    final raw = await _callModel(
      prompt: prompt,
      connection: connection,
      samplers: samplers,
    );

    if (raw.error != null) {
      final record = _failureRecord(
        character: character,
        instruction: request.instruction,
        model: connection.model,
        error: raw.error!,
        source: source,
      );
      if (!dryRun) await store.append(record);
      return IterationOutcome(ok: false, record: record, error: raw.error!, message: raw.error!);
    }

    final proposal = engine.parseResponse(raw.text, character);
    if (proposal.isEmpty) {
      // 无变更也记录：说明这次指令没有产生效果
      final record = _failureRecord(
        character: character,
        instruction: request.instruction,
        model: connection.model,
        error: 'AI 未返回有效变更（原始响应可能不是 JSON）',
        source: source,
        rawResponse: raw.text,
        failed: false,
      );
      if (!dryRun) await store.append(record);
      return IterationOutcome(
        ok: true,
        proposal: proposal,
        record: record,
        message: '没有需要修改的内容',
      );
    }

    final record = proposal.toRecord(
      characterId: character.id,
      characterName: character.name,
      instruction: request.instruction,
      model: connection.model,
      source: source,
      snapshotBefore: character.toV2Json(),
    );

    if (!dryRun) await store.append(record);

    return IterationOutcome(
      ok: true,
      proposal: proposal,
      record: record,
      message: '生成了 ${proposal.changes.length} 处修改',
    );
  }

  /// 执行一次迭代并立即应用（记录标记为已应用）。
  Future<IterationOutcome> run({
    required CharacterCard character,
    required IterationRequest request,
    required ConnectionProfile connection,
    SamplerSettings? samplers,
    IterationSource source = IterationSource.manual,
  }) async {
    final proposed = await propose(
      character: character,
      request: request,
      connection: connection,
      samplers: samplers,
      source: source,
    );

    if (!proposed.ok || proposed.proposal == null || proposed.proposal!.isEmpty) {
      return proposed;
    }

    return applyRecord(
      character: character,
      record: proposed.record!,
    );
  }

  /// 把一条记录里的变更应用到角色，并更新记录状态。
  Future<IterationOutcome> applyRecord({
    required CharacterCard character,
    required IterationRecord record,
  }) async {
    final updated = engine.apply(character, record.changes);
    record
      ..applied = true
      ..snapshotAfter = updated.toV2Json();
    await store.update(record);
    return IterationOutcome(
      ok: true,
      proposal: IterationProposal(
        changes: record.changes,
        reasoning: record.reasoning,
        rawResponse: record.rawResponse,
      ),
      record: record,
      updatedCharacter: updated,
      message: '已应用 ${record.changes.length} 处修改',
    );
  }

  /// 回滚一条记录。
  ///
  /// 若角色在记录之后被手动改过，[force] 为 false 时返回冲突而不覆盖。
  Future<RevertOutcome> revert({
    required CharacterCard character,
    required IterationRecord record,
    bool force = false,
  }) async {
    if (!record.applied) {
      return RevertOutcome.failure('这条记录尚未应用，无法回滚');
    }
    if (record.reverted) {
      return RevertOutcome.failure('这条记录已经回滚过了');
    }

    final conflicts = engine.revertConflicts(character, record.changes);
    if (conflicts.isNotEmpty && !force) {
      return RevertOutcome(
        ok: false,
        conflicts: conflicts,
        message: '这些字段在迭代后又被修改过：'
            '${conflicts.map(FieldChange.labelFor).join("、")}。'
            '继续回滚会覆盖你的手动修改。',
      );
    }

    final reverted = engine.revert(character, record.changes);

    // 回滚本身也留记录，保证历史链完整
    final now = DateTime.now().millisecondsSinceEpoch;
    final revertRecord = IterationRecord(
      id: 'iter_revert_${now}_${now % 997}',
      characterId: character.id,
      characterName: character.name,
      createdAt: now,
      instruction: '回滚：${record.instruction}',
      changes: record.changes
          .map((c) => FieldChange(field: c.field, before: c.after, after: c.before))
          .toList(),
      model: record.model,
      reasoning: '用户回滚了批次 ${record.batchId}',
      batchId: 'revert_${record.batchId}',
      source: IterationSource.revert,
      applied: true,
      snapshotBefore: character.toV2Json(),
      snapshotAfter: reverted.toV2Json(),
    );

    record
      ..reverted = true
      ..revertedBy = revertRecord.id;

    await store.update(record);
    await store.append(revertRecord);

    return RevertOutcome(
      ok: true,
      updatedCharacter: reverted,
      revertRecord: revertRecord,
      message: '已回滚 ${record.changes.length} 处修改',
    );
  }

  /// 从整角色快照恢复（比字段级回滚更彻底）。
  Future<IterationOutcome> restoreSnapshot({
    required CharacterCard current,
    required IterationRecord record,
    bool useAfter = false,
  }) async {
    final snapshot = useAfter ? record.snapshotAfter : record.snapshotBefore;
    if (snapshot == null) {
      return IterationOutcome.failure('这条记录没有保存角色快照，无法整角色恢复');
    }
    final restored = CharacterCard.fromJson(
      Map<String, dynamic>.from(snapshot),
      id: current.id,
      avatarFile: current.avatarFile,
    );

    final now = DateTime.now().millisecondsSinceEpoch;
    final restoreRecord = IterationRecord(
      id: 'iter_restore_${now}_${now % 997}',
      characterId: current.id,
      characterName: current.name,
      createdAt: now,
      instruction: '整角色恢复：${useAfter ? "迭代后" : "迭代前"}状态（${record.batchId}）',
      changes: <FieldChange>[],
      model: record.model,
      reasoning: '从快照恢复',
      batchId: 'restore_$now',
      source: IterationSource.revert,
      applied: true,
      snapshotBefore: current.toV2Json(),
      snapshotAfter: restored.toV2Json(),
    );
    await store.append(restoreRecord);

    return IterationOutcome(
      ok: true,
      record: restoreRecord,
      updatedCharacter: restored,
      message: '已恢复到快照状态',
    );
  }

  // ---------- 内部 ----------

  Future<_ModelResult> _callModel({
    required String prompt,
    required ConnectionProfile connection,
    SamplerSettings? samplers,
  }) async {
    try {
      final request = GenerationRequest(
        messages: <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'system', content: '你是一个严谨的 JSON 生成器，只输出要求的 JSON。'),
          BuiltPromptMessage(role: 'user', content: prompt, source: 'iteration'),
        ],
        connection: connection,
        samplers: samplers ?? SamplerSettings(),
        maxTokens: connection.maxResponseTokens < 1024 ? 1024 : connection.maxResponseTokens,
        stream: false,
      );
      final text = await client.complete(request);
      return _ModelResult(text: text);
    } catch (e) {
      return _ModelResult(error: '调用模型失败：$e');
    }
  }

  IterationRecord _failureRecord({
    required CharacterCard character,
    required String instruction,
    required String model,
    required String error,
    required IterationSource source,
    String rawResponse = '',
    bool failed = true,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return IterationRecord(
      id: 'iter_${now}_${now % 997}',
      characterId: character.id,
      characterName: character.name,
      createdAt: now,
      instruction: instruction,
      changes: const <FieldChange>[],
      model: model,
      batchId: 'batch_${now}_${now % 997}',
      source: source,
      failed: failed,
      error: error,
      rawResponse: rawResponse,
      snapshotBefore: character.toV2Json(),
    );
  }
}

class _ModelResult {
  _ModelResult({this.text = '', this.error});
  final String text;
  final String? error;
}

/// 回滚结果。
class RevertOutcome {
  RevertOutcome({
    required this.ok,
    this.updatedCharacter,
    this.revertRecord,
    this.conflicts = const <String>[],
    this.message = '',
  });

  final bool ok;
  final CharacterCard? updatedCharacter;
  final IterationRecord? revertRecord;

  /// 冲突字段（迭代后又被手动修改过）。
  final List<String> conflicts;
  final String message;

  bool get hasConflicts => conflicts.isNotEmpty;

  factory RevertOutcome.failure(String message) => RevertOutcome(ok: false, message: message);
}

/// 把迭代历史导出为便于人阅读的文本（用于「导出记录」功能）。
String exportIterationLog(IterationHistory history, {String characterName = ''}) {
  final buffer = StringBuffer();
  buffer.writeln('# 迭代记录${characterName.isEmpty ? "" : " - $characterName"}');
  buffer.writeln();
  buffer.writeln('共 ${history.count} 条记录，'
      '其中失败 ${history.failed.length} 条。');
  buffer.writeln();
  for (final r in history.all) {
    buffer.writeln('## ${_fmtTime(r.createdAt)} · ${r.source.label}'
        '${r.failed ? " · 失败" : ""}${r.reverted ? " · 已回滚" : ""}');
    buffer.writeln();
    buffer.writeln('- 指令：${r.instruction}');
    if (r.model.isNotEmpty) buffer.writeln('- 模型：${r.model}');
    if (r.reasoning.isNotEmpty) buffer.writeln('- 理由：${r.reasoning}');
    if (r.failed && r.error.isNotEmpty) buffer.writeln('- 错误：${r.error}');
    if (r.changes.isNotEmpty) {
      buffer.writeln('- 变更：');
      for (final c in r.changes) {
        buffer.writeln('  - ${FieldChange.labelFor(c.field)}：'
            '${_short(c.before)} → ${_short(c.after)}');
      }
    }
    buffer.writeln();
  }
  return buffer.toString();
}

String _fmtTime(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

String _short(String s) {
  final flat = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > 60 ? '${flat.substring(0, 60)}…' : (flat.isEmpty ? '（空）' : flat);
}

/// 把记录序列化成可导入的 JSON（备份/迁移用）。
String exportIterationJson(IterationHistory history) =>
    const JsonEncoder.withIndent('  ').convert(history.toJson());
