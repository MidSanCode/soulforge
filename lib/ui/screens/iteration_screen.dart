import 'package:flutter/material.dart';

import '../../core/api/llm_client.dart';
import '../../core/iteration/iteration_engine.dart';
import '../../core/iteration/iteration_record.dart';
import '../../core/iteration/iteration_service.dart';
import '../../core/models/character.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// AI 迭代与历史面板。
///
/// 一个界面解决三件事：
/// 1. 下达迭代指令，预览 AI 提案；
/// 2. 查看全部历史记录（含失败记录）；
/// 3. 回滚 / 整角色恢复。
class IterationScreen extends StatefulWidget {
  const IterationScreen({
    super.key,
    required this.appState,
    required this.character,
  });

  final AppState appState;
  final CharacterCard character;

  @override
  State<IterationScreen> createState() => _IterationScreenState();
}

class _IterationScreenState extends State<IterationScreen> {
  late final TextEditingController _instruction;
  late final IterationService _service;
  final LlmClient _client = LlmClient();
  final IterationEngine _engine = IterationEngine();

  IterationHistory _history = IterationHistory();
  bool _busy = false;
  bool _loadingHistory = true;
  String? _error;
  String _message = '';
  IterationProposal? _proposal;

  double _creativity = 0.5;
  int _maxFields = 5;
  final Set<String> _targetFields = <String>{};
  bool _advanced = false;

  @override
  void initState() {
    super.initState();
    _instruction = TextEditingController();
    _service = IterationService(store: widget.appState.iterations, client: _client);
    _loadHistory();
  }

  @override
  void dispose() {
    _instruction.dispose();
    _client.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    setState(() => _loadingHistory = true);
    final history = await widget.appState.iterationHistoryFor(widget.character.id);
    if (!mounted) return;
    setState(() {
      _history = history;
      _loadingHistory = false;
    });
  }

  Future<void> _propose() async {
    final text = _instruction.text.trim();
    if (text.isEmpty) {
      setState(() => _error = '请先写下你想要的修改');
      return;
    }
    final connection = widget.appState.activeConnection;
    if (connection == null) {
      setState(() => _error = '尚未配置 API 连接');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _message = '';
      _proposal = null;
    });

    try {
      final outcome = await _service.propose(
        character: widget.character,
        request: IterationRequest(
          instruction: text,
          targetFields: _targetFields.toList(),
          creativity: _creativity,
          maxFields: _maxFields,
        ),
        connection: connection,
      );
      if (!mounted) return;
      setState(() {
        _proposal = outcome.proposal;
        _message = outcome.message;
        _error = outcome.ok ? null : outcome.error;
      });
      await _loadHistory();
    } catch (e) {
      if (mounted) setState(() => _error = '迭代失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _applyProposal() async {
    final proposal = _proposal;
    if (proposal == null || proposal.isEmpty) return;

    setState(() => _busy = true);
    try {
      final connection = widget.appState.activeConnection;
      final record = proposal.toRecord(
        characterId: widget.character.id,
        characterName: widget.character.name,
        instruction: _instruction.text.trim(),
        model: connection?.model ?? '',
        snapshotBefore: widget.character.toV2Json(),
      );
      final outcome = await _service.applyRecord(
        character: widget.character,
        record: record,
      );
      if (!mounted) return;
      if (outcome.ok && outcome.updatedCharacter != null) {
        await widget.appState.updateCharacter(outcome.updatedCharacter!);
        setState(() {
          _proposal = null;
          _message = outcome.message;
          _instruction.clear();
        });
        await _loadHistory();
      } else {
        setState(() => _error = outcome.error.isEmpty ? outcome.message : outcome.error);
      }
    } catch (e) {
      if (mounted) setState(() => _error = '应用失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revert(IterationRecord record) async {
    final conflicts = _engine.revertConflicts(widget.character, record.changes);
    if (conflicts.isNotEmpty) {
      final ok = await confirmDialog(
        context,
        title: '检测到手动修改',
        message: '这些字段在迭代后又被改过：\n'
            '${conflicts.map(FieldChange.labelFor).join("、")}\n\n'
            '继续回滚会覆盖你的手动修改。确定继续？',
        confirmLabel: '强制回滚',
        destructive: true,
      );
      if (!ok) return;
    }

    setState(() => _busy = true);
    try {
      final outcome = await _service.revert(
        character: widget.character,
        record: record,
        force: true,
      );
      if (!mounted) return;
      if (outcome.ok && outcome.updatedCharacter != null) {
        await widget.appState.updateCharacter(outcome.updatedCharacter!);
        setState(() => _message = outcome.message);
        await _loadHistory();
      } else {
        setState(() => _error = outcome.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = '回滚失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreSnapshot(IterationRecord record, {required bool useAfter}) async {
    final ok = await confirmDialog(
      context,
      title: '整角色恢复',
      message: '这会把整个角色卡恢复到「${useAfter ? "迭代后" : "迭代前"}」的完整状态，\n'
          '当前内容会被覆盖。确定继续？',
      confirmLabel: '恢复',
      destructive: true,
    );
    if (!ok) return;

    setState(() => _busy = true);
    try {
      final outcome = await _service.restoreSnapshot(
        current: widget.character,
        record: record,
        useAfter: useAfter,
      );
      if (!mounted) return;
      if (outcome.ok && outcome.updatedCharacter != null) {
        await widget.appState.updateCharacter(outcome.updatedCharacter!);
        setState(() => _message = outcome.message);
        await _loadHistory();
      } else {
        setState(() => _error = outcome.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 迭代'),
        actions: <Widget>[
          IconButton(
            tooltip: '刷新记录',
            onPressed: _busy ? null : _loadHistory,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: <Widget>[
          _characterCard(),
          const SizedBox(height: 14),
          SectionHeader('下达指令'),
          TextField(
            controller: _instruction,
            minLines: 2,
            maxLines: 4,
            enabled: !_busy,
            decoration: const InputDecoration(
              hintText: '例如：让她的性格更冷淡一些，说话更简短；\n'
                  '或者：把开场白改写成雨夜相遇的场景',
            ),
          ),
          const SizedBox(height: 8),
          _advancedPanel(),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              ElevatedButton.icon(
                onPressed: _busy ? null : _propose,
                icon: _busy
                    ? const SizedBox(
                        width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.auto_fix_high, size: 16),
                label: Text(_busy ? '思考中…' : '生成提案'),
              ),
              const SizedBox(width: 10),
              if (_proposal != null && !_proposal!.isEmpty)
                ElevatedButton.icon(
                  onPressed: _busy ? null : _applyProposal,
                  icon: const Icon(Icons.check, size: 16),
                  label: Text('应用 ${_proposal!.changes.length} 处修改'),
                ),
            ],
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 10),
            _messageBox(_error!, isError: true),
          ],
          if (_message.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            _messageBox(_message, isError: false),
          ],
          if (_proposal != null && !_proposal!.isEmpty) ...<Widget>[
            const SizedBox(height: 14),
            SectionHeader('提案预览'),
            if (_proposal!.reasoning.trim().isNotEmpty)
              _messageBox('AI 的理由：${_proposal!.reasoning}', isError: false),
            const SizedBox(height: 8),
            for (final change in _proposal!.changes) _diffCard(change),
          ],
          const SizedBox(height: 18),
          SectionHeader('迭代记录（${_history.count} 条）'),
          if (_loadingHistory)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_history.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text(
                '还没有迭代记录。每次 AI 修改（包括失败）都会自动留档，可随时回滚。',
                style: TextStyle(fontSize: 12, color: SoulForgeTheme.ash, height: 1.6),
              ),
            )
          else
            for (final record in _history.all) _recordTile(record),
        ],
      ),
    );
  }

  Widget _characterCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: SoulForgeTheme.coalLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF2A3040)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(widget.character.name,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(
                  '完整度 ${CharacterForge().completeness(widget.character)}/100 · '
                  '${widget.character.description.length} 字描述',
                  style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
                ),
              ],
            ),
          ),
          Text('${_history.count} 次迭代',
              style: const TextStyle(fontSize: 11, color: SoulForgeTheme.soulSoft)),
        ],
      ),
    );
  }

  Widget _advancedPanel() {
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        title: const Text('高级选项', style: TextStyle(fontSize: 12)),
        initiallyExpanded: _advanced,
        onExpansionChanged: (v) => setState(() => _advanced = v),
        children: <Widget>[
          SliderRow(
            label: '改写幅度',
            value: _creativity,
            min: 0,
            max: 1,
            divisions: 10,
            onChanged: _busy ? (_) {} : (v) => setState(() => _creativity = v),
          ),
          SliderRow(
            label: '最多改字段',
            value: _maxFields.toDouble(),
            min: 1,
            max: 11,
            divisions: 10,
            decimals: 0,
            onChanged: _busy ? (_) {} : (v) => setState(() => _maxFields = v.round()),
          ),
          const SizedBox(height: 6),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text('限定可修改字段（不选则让 AI 决定）',
                style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: CharacterFields.contentFields.map((f) {
              final selected = _targetFields.contains(f);
              return FilterChip(
                label: Text(FieldChange.labelFor(f), style: const TextStyle(fontSize: 11)),
                selected: selected,
                onSelected: _busy
                    ? null
                    : (v) => setState(() {
                          if (v) {
                            _targetFields.add(f);
                          } else {
                            _targetFields.remove(f);
                          }
                        }),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _messageBox(String text, {required bool isError}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isError
            ? SoulForgeTheme.blood.withValues(alpha: 0.12)
            : SoulForgeTheme.mint.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isError
              ? SoulForgeTheme.blood.withValues(alpha: 0.4)
              : SoulForgeTheme.mint.withValues(alpha: 0.3),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          height: 1.5,
          color: isError ? SoulForgeTheme.blood : SoulForgeTheme.mint,
        ),
      ),
    );
  }

  Widget _diffCard(FieldChange change) {
    final lines = change.diff();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: SoulForgeTheme.coalLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF2A3040)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: <Widget>[
                Text(FieldChange.labelFor(change.field),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const Spacer(),
                Text('${change.before.length} → ${change.after.length} 字',
                    style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash)),
              ],
            ),
          ),
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 260),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  for (final line in lines.take(120))
                    Text(
                      '${line.type == DiffType.added ? "+" : line.type == DiffType.removed ? "-" : " "} ${line.text}',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.45,
                        fontFamily: 'Consolas',
                        color: line.type == DiffType.added
                            ? SoulForgeTheme.mint
                            : line.type == DiffType.removed
                                ? SoulForgeTheme.blood
                                : SoulForgeTheme.ash,
                      ),
                    ),
                  if (lines.length > 120)
                    const Text('…（diff 过长，已截断）',
                        style: TextStyle(fontSize: 10, color: SoulForgeTheme.ash)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _recordTile(IterationRecord record) {
    final t = record.createdAtTime;
    final time = '${t.month}/${t.day} '
        '${t.hour.toString().padLeft(2, "0")}:${t.minute.toString().padLeft(2, "0")}';

    Color statusColor;
    String statusLabel;
    if (record.failed) {
      statusColor = SoulForgeTheme.blood;
      statusLabel = '失败';
    } else if (record.reverted) {
      statusColor = SoulForgeTheme.ash;
      statusLabel = '已回滚';
    } else if (record.applied) {
      statusColor = SoulForgeTheme.mint;
      statusLabel = '已应用';
    } else {
      statusColor = SoulForgeTheme.ember;
      statusLabel = '未应用';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: SoulForgeTheme.coalLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF2A3040)),
      ),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 12),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        title: Row(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(statusLabel,
                  style: TextStyle(fontSize: 9, color: statusColor, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 6),
            Text(record.source.label,
                style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash)),
            const Spacer(),
            Text(time, style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash)),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            record.instruction.isEmpty ? '（无指令）' : record.instruction,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, height: 1.4),
          ),
        ),
        children: <Widget>[
          if (record.reasoning.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Text('理由：${record.reasoning}',
                  style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash, height: 1.5)),
            ),
          if (record.failed && record.error.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Text('错误：${record.error}',
                  style: const TextStyle(fontSize: 11, color: SoulForgeTheme.blood, height: 1.5)),
            ),
          if (record.model.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Text('模型：${record.model}',
                  style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash)),
            ),
          if (record.changes.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            for (final c in record.changes)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '· ${FieldChange.labelFor(c.field)}：'
                    '${_shorten(c.before)} → ${_shorten(c.after)}',
                    style: const TextStyle(fontSize: 11, height: 1.4, color: SoulForgeTheme.ash),
                  ),
                ),
              ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: <Widget>[
              if (record.applied && !record.reverted)
                TextButton.icon(
                  onPressed: _busy ? null : () => _revert(record),
                  icon: const Icon(Icons.undo, size: 14),
                  label: const Text('回滚', style: TextStyle(fontSize: 11)),
                ),
              if (record.snapshotBefore != null)
                TextButton.icon(
                  onPressed: _busy ? null : () => _restoreSnapshot(record, useAfter: false),
                  icon: const Icon(Icons.history, size: 14),
                  label: const Text('恢复到迭代前', style: TextStyle(fontSize: 11)),
                ),
              if (record.snapshotAfter != null)
                TextButton.icon(
                  onPressed: _busy ? null : () => _restoreSnapshot(record, useAfter: true),
                  icon: const Icon(Icons.redo, size: 14),
                  label: const Text('恢复到迭代后', style: TextStyle(fontSize: 11)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _shorten(String s) {
    final flat = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.isEmpty) return '（空）';
    return flat.length > 40 ? '${flat.substring(0, 40)}…' : flat;
  }
}
