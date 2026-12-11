import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/api/llm_client.dart';
import '../../core/iteration/character_forge_service.dart';
import '../../core/iteration/iteration_record.dart';
import '../../core/media/image_transcode.dart';
import '../../core/media/imagegen/avatar_prompt.dart';
import '../../core/media/imagegen/avatar_service.dart';
import '../../core/media/imagegen/image_gen_service.dart';
import '../../core/models/character.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/avatar_gen_dialog.dart';
import '../widgets/common.dart';

/// AI 角色锻造：从一句话概念生成完整角色卡。
///
/// 流程刻意做成「生成 → 预览 → 采纳/放弃」，而不是直接落盘，
/// 因为 AI 生成的角色常常需要人来判断是否合口味。
class CharacterForgeScreen extends StatefulWidget {
  const CharacterForgeScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<CharacterForgeScreen> createState() => _CharacterForgeScreenState();
}

class _CharacterForgeScreenState extends State<CharacterForgeScreen> {
  final TextEditingController _concept = TextEditingController();
  final TextEditingController _style = TextEditingController();
  final TextEditingController _tags = TextEditingController();
  final LlmClient _client = LlmClient();
  late final CharacterForgeService _service;

  bool _busy = false;
  String? _error;
  ForgeOutcome? _outcome;

  /// 生成的形象（跟着角色一起保存）。
  Uint8List? _avatarBytes;
  String _avatarPrompt = '';
  AvatarStyle _avatarStyle = AvatarStyle.anime;

  late final AvatarGenerationService _avatarService = AvatarGenerationService(
    appState: widget.appState,
    imageGen: ImageGenRegistry.instance.service,
  );

  // 生成后可编辑的字段
  final Map<String, TextEditingController> _editors = <String, TextEditingController>{};

  static const List<String> _editableFields = <String>[
    CharacterFields.name,
    CharacterFields.description,
    CharacterFields.personality,
    CharacterFields.scenario,
    CharacterFields.firstMessage,
    CharacterFields.messageExample,
  ];

  @override
  void initState() {
    super.initState();
    _service = CharacterForgeService(
      store: widget.appState.iterations,
      client: _client,
    );
    for (final f in _editableFields) {
      _editors[f] = TextEditingController();
    }
  }

  @override
  void dispose() {
    _concept.dispose();
    _style.dispose();
    _tags.dispose();
    for (final c in _editors.values) {
      c.dispose();
    }
    _client.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final concept = _concept.text.trim();
    if (concept.isEmpty) {
      setState(() => _error = '先描述一下你想要的角色');
      return;
    }
    final connection = widget.appState.activeConnection;
    if (connection == null) {
      setState(() => _error = '尚未配置 API 连接，请先到设置里添加');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _outcome = null;
    });

    try {
      final outcome = await _service.generate(
        concept: concept,
        connection: connection,
        style: _style.text.trim(),
        tags: _tags.text
            .split(RegExp(r'[,，\s]+'))
            .where((e) => e.trim().isNotEmpty)
            .toList(),
      );
      if (!mounted) return;
      if (!outcome.ok || outcome.character == null) {
        setState(() => _error = outcome.error);
      } else {
        _fillEditors(outcome.character!);
        setState(() => _outcome = outcome);
      }
    } catch (e) {
      if (mounted) setState(() => _error = '生成失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _fillEditors(CharacterCard card) {
    _editors[CharacterFields.name]!.text = card.name;
    _editors[CharacterFields.description]!.text = card.description;
    _editors[CharacterFields.personality]!.text = card.personality;
    _editors[CharacterFields.scenario]!.text = card.scenario;
    _editors[CharacterFields.firstMessage]!.text = card.firstMessage;
    _editors[CharacterFields.messageExample]!.text = card.messageExample;
  }

  CharacterCard _buildCard() {
    final base = _outcome!.character!;
    return base.copyWith(
      name: _editors[CharacterFields.name]!.text.trim(),
      description: _editors[CharacterFields.description]!.text,
      personality: _editors[CharacterFields.personality]!.text,
      scenario: _editors[CharacterFields.scenario]!.text,
      firstMessage: _editors[CharacterFields.firstMessage]!.text,
      messageExample: _editors[CharacterFields.messageExample]!.text,
    );
  }

  /// 拿刚生成的设定直接去生图，省得「保存 → 进编辑页 → 再点生成」三步。
  Future<void> _generateAvatar() async {
    final card = _buildCard();
    if (card.name.trim().isEmpty) {
      setState(() => _error = '先给角色起个名字再生成形象');
      return;
    }
    final result = await showDialog<AvatarGenResult>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AvatarGenDialog(
        card: card,
        service: _avatarService,
        initialPrompt: _avatarPrompt,
        initialStyle: _avatarStyle,
      ),
    );
    if (result == null || !mounted) return;

    // 角色卡只能写 PNG，生图接口给的不一定是 PNG，先转一道
    final Uint8List png;
    try {
      png = await ensurePngAvatar(result.bytes);
    } on AvatarImageException catch (e) {
      if (mounted) setState(() => _error = '形象用不了：${e.message}');
      return;
    }
    if (!mounted) return;
    setState(() {
      _avatarBytes = png;
      _avatarPrompt = result.prompt;
      _avatarStyle = result.style;
      _error = null;
    });
  }

  Future<void> _save() async {
    final card = _buildCard();
    if (card.name.trim().isEmpty) {
      setState(() => _error = '角色名不能为空');
      return;
    }

    setState(() => _busy = true);
    try {
      await _service.saveForged(
        card: card,
        concept: _concept.text.trim(),
        model: _outcome?.model ?? '',
        prompt: _outcome?.prompt ?? '',
        saveCharacter: (c) {
          if (_avatarPrompt.isNotEmpty) {
            c.extensions['avatarPrompt'] = _avatarPrompt;
            c.extensions['avatarStyle'] = _avatarStyle.id;
          }
          return widget.appState.addCharacter(c, avatarBytes: _avatarBytes);
        },
      );
      if (!mounted) return;
      showSnack(context, '已创建角色「${card.name}」');
      Navigator.of(context).pop(card);
    } catch (e) {
      if (mounted) setState(() => _error = '保存失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('AI 锻造角色')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: <Widget>[
          const Text(
            '用一句话描述你想要的角色，AI 会生成完整的角色卡。\n'
            '生成后可以逐字段修改，确认满意再保存。',
            style: TextStyle(fontSize: 12, color: SoulForgeTheme.ash, height: 1.6),
          ),
          const SizedBox(height: 14),
          SectionHeader('角色概念'),
          TextField(
            controller: _concept,
            minLines: 3,
            maxLines: 6,
            enabled: !_busy,
            decoration: const InputDecoration(
              hintText: '例如：一个在废土世界经营旧书店的少女，'
                  '说话带着旧时代的礼貌，对电子设备一窍不通但对纸质书极其珍视',
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _style,
                  enabled: !_busy,
                  decoration: const InputDecoration(
                    labelText: '风格（可选）',
                    hintText: '如：克制、意识流、轻小说',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _tags,
                  enabled: !_busy,
                  decoration: const InputDecoration(
                    labelText: '标签（可选）',
                    hintText: '用逗号分隔',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              ElevatedButton.icon(
                onPressed: _busy ? null : _generate,
                icon: _busy
                    ? const SizedBox(
                        width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.auto_awesome, size: 16),
                label: Text(_busy ? '锻造中…' : '生成角色'),
              ),
              const SizedBox(width: 10),
              if (_outcome != null)
                TextButton(
                  onPressed: _busy ? null : () => setState(() => _outcome = null),
                  child: const Text('重新开始'),
                ),
            ],
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            _box(_error!, isError: true),
          ],
          if (_outcome != null) ...<Widget>[
            const SizedBox(height: 18),
            SectionHeader(
              '生成结果',
              trailing: _scoreBadge(_outcome!.completeness),
            ),
            for (final field in _editableFields) _fieldEditor(field),
            if (_outcome!.suggestions.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              SectionHeader('还可以完善'),
              for (final s in _outcome!.suggestions.take(5))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        s.priority == 1 ? Icons.priority_high : Icons.lightbulb_outline,
                        size: 13,
                        color: s.priority == 1 ? SoulForgeTheme.blood : SoulForgeTheme.ember,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${s.fieldLabel}：${s.reason}',
                          style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash, height: 1.5),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 16),
            // 生成完得让用户看见那张图：以前只把按钮文字从「生成形象」
            // 改成「已生成形象」，图长什么样完全不知道，等于白生成。
            if (_avatarBytes != null) ...<Widget>[
              Row(
                children: <Widget>[
                  CharacterAvatar(bytes: _avatarBytes, name: _buildCard().name, size: 64),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      '形象已生成，保存角色时会一起写入',
                      style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash, height: 1.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ],
            Row(
              children: <Widget>[
                ElevatedButton.icon(
                  onPressed: _busy ? null : _save,
                  icon: const Icon(Icons.save_outlined, size: 16),
                  label: const Text('保存角色'),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _generateAvatar,
                  icon: Icon(
                    _avatarBytes == null ? Icons.auto_awesome : Icons.check_circle_outline,
                    size: 16,
                  ),
                  label: Text(_avatarBytes == null ? '生成形象' : '已生成形象'),
                ),
                const SizedBox(width: 10),
                TextButton(
                  onPressed: _busy ? null : _generate,
                  child: const Text('再生成一版'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _scoreBadge(int score) {
    final color = score >= 80
        ? SoulForgeTheme.mint
        : score >= 50
            ? SoulForgeTheme.ember
            : SoulForgeTheme.blood;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text('完整度 $score/100',
          style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w600)),
    );
  }

  Widget _fieldEditor(String field) {
    final label = FieldChange.labelFor(field);
    final controller = _editors[field]!;
    final isLong = field != CharacterFields.name;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const Spacer(),
              Text('${controller.text.length} 字',
                  style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash)),
            ],
          ),
          const SizedBox(height: 4),
          TextField(
            controller: controller,
            minLines: isLong ? 2 : 1,
            maxLines: isLong ? 8 : 1,
            enabled: !_busy,
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
    );
  }

  Widget _box(String text, {required bool isError}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isError
            ? SoulForgeTheme.blood.withValues(alpha: 0.12)
            : SoulForgeTheme.mint.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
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
}
