import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/media/image_transcode.dart';
import '../../core/media/imagegen/avatar_prompt.dart';
import '../../core/media/imagegen/avatar_service.dart';
import '../../core/media/imagegen/image_gen_service.dart';
import '../../core/models/character.dart';
import '../../core/models/world_info.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/avatar_gen_dialog.dart';
import '../widgets/common.dart';
import 'world_editor_screen.dart';

/// 角色编辑器。
class CharacterEditScreen extends StatefulWidget {
  const CharacterEditScreen({
    super.key,
    required this.appState,
    required this.character,
    this.isNew = false,
  });

  final AppState appState;
  final CharacterCard character;
  final bool isNew;

  @override
  State<CharacterEditScreen> createState() => _CharacterEditScreenState();
}

class _CharacterEditScreenState extends State<CharacterEditScreen>
    with SingleTickerProviderStateMixin {
  late final CharacterCard _card = widget.character;
  late final TabController _tabs = TabController(length: 4, vsync: this);

  late final TextEditingController _name = TextEditingController(text: _card.name);
  late final TextEditingController _description =
      TextEditingController(text: _card.description);
  late final TextEditingController _personality =
      TextEditingController(text: _card.personality);
  late final TextEditingController _scenario = TextEditingController(text: _card.scenario);
  late final TextEditingController _firstMessage =
      TextEditingController(text: _card.firstMessage);
  late final TextEditingController _examples =
      TextEditingController(text: _card.messageExample);
  late final TextEditingController _systemPrompt =
      TextEditingController(text: _card.systemPrompt);
  late final TextEditingController _postHistory =
      TextEditingController(text: _card.postHistoryInstructions);
  late final TextEditingController _creatorNotes =
      TextEditingController(text: _card.creatorNotes);
  late final TextEditingController _tags = TextEditingController(text: _card.tags.join(', '));
  late final TextEditingController _creator = TextEditingController(text: _card.creator);
  late final TextEditingController _version =
      TextEditingController(text: _card.characterVersion);

  List<String> _greetings = <String>[];
  Uint8List? _avatarBytes;

  /// 正在等生图返回。
  bool _avatarGenerating = false;

  /// 上一次用的提示词。再生成时预填，省得每次重写。
  late String _avatarPrompt =
      (_card.extensions['avatarPrompt'] ?? '').toString();

  late final AvatarGenerationService _avatarService = AvatarGenerationService(
    appState: widget.appState,
    imageGen: ImageGenRegistry.instance.service,
  );

  @override
  void initState() {
    super.initState();
    _greetings = List<String>.from(_card.alternateGreetings);
    _loadAvatar();
  }

  @override
  void dispose() {
    _tabs.dispose();
    for (final c in <TextEditingController>[
      _name,
      _description,
      _personality,
      _scenario,
      _firstMessage,
      _examples,
      _systemPrompt,
      _postHistory,
      _creatorNotes,
      _tags,
      _creator,
      _version,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadAvatar() async {
    if (widget.isNew) return;
    final bytes = await widget.appState.characters.readAvatar(_card.id);
    if (!mounted) return;
    setState(() => _avatarBytes = bytes);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? '创建角色' : '编辑角色'),
        actions: <Widget>[
          TextButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined, size: 16),
            label: const Text('保存'),
          ),
          const SizedBox(width: 8),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelColor: SoulForgeTheme.ember,
          unselectedLabelColor: SoulForgeTheme.ash,
          indicatorColor: SoulForgeTheme.ember,
          tabs: const <Widget>[
            Tab(text: '基本'),
            Tab(text: '提示词'),
            Tab(text: '开场白'),
            Tab(text: '元数据'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: <Widget>[
          _basicTab(),
          _promptTab(),
          _greetingsTab(),
          _metaTab(),
        ],
      ),
    );
  }

  Widget _basicTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
      children: <Widget>[
        Row(
          children: <Widget>[
            GestureDetector(
              onTap: _pickAvatar,
              child: Stack(
                children: <Widget>[
                  CharacterAvatar(
                    // 直接给字节：选图/生成之后 _avatarBytes 一换，预览立刻跟着换。
                    // 以前这里传的是 loader + name，组件只在「改名」时才重读，
                    // 换头像反而纹丝不动。
                    bytes: _avatarBytes,
                    name: _name.text,
                    size: 88,
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(
                        color: SoulForgeTheme.coalLighter,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.photo_camera_outlined,
                          size: 13, color: SoulForgeTheme.ember),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  LabeledField(
                    label: '角色名',
                    child: TextField(
                      controller: _name,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(hintText: '例如：艾莉娅'),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: <Widget>[
                      OutlinedButton.icon(
                        onPressed: _avatarGenerating ? null : _generateAvatar,
                        icon: _avatarGenerating
                            ? const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.auto_awesome, size: 15),
                        label: Text(_avatarGenerating ? '生成中…' : 'AI 生成形象'),
                      ),
                      TextButton.icon(
                        onPressed: _pickAvatar,
                        icon: const Icon(Icons.upload_file, size: 15),
                        label: const Text('从文件选'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        LabeledField(
          label: '角色描述',
          hint: 'description',
          description: '角色是谁、外貌、背景。这是最重要的字段，会被注入到提示词。',
          child: CodeField(
            controller: _description,
            minLines: 8,
            maxLines: 20,
            hintText: '艾莉娅是一位…',
          ),
        ),
        LabeledField(
          label: '性格',
          hint: 'personality',
          description: '性格特质的简要总结，可与描述合并使用。',
          child: CodeField(controller: _personality, minLines: 3),
        ),
        LabeledField(
          label: '场景',
          hint: 'scenario',
          description: '对话发生的环境与情境。',
          child: CodeField(controller: _scenario, minLines: 3),
        ),
        LabeledField(
          label: '对话示例',
          hint: 'mes_example',
          description: '用 <START> 分隔多组示例，让模型学习说话风格。',
          child: CodeField(
            controller: _examples,
            minLines: 6,
            maxLines: 18,
            hintText: '<START>\n{{user}}: 你好\n{{char}}: 嗯…你来了。',
          ),
        ),
      ],
    );
  }

  Widget _promptTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
      children: <Widget>[
        LabeledField(
          label: '角色系统提示词',
          hint: 'system_prompt',
          description: '留空则使用预设的主提示词。填写后覆盖预设。',
          child: CodeField(controller: _systemPrompt, minLines: 4),
        ),
        LabeledField(
          label: '历史后指令',
          hint: 'post_history_instructions',
          description: '插入在聊天记录之后，常用来强调「保持角色」「不要替用户说话」。',
          child: CodeField(controller: _postHistory, minLines: 4),
        ),
        const Divider(height: 32),
        SectionHeader('内嵌世界书', trailing: TextButton.icon(
          onPressed: _editCharacterBook,
          icon: const Icon(Icons.edit_outlined, size: 14),
          label: Text(_card.characterBook == null
              ? '添加'
              : '${_card.characterBook!.entries.length} 条条目'),
        )),
        Text(
          '内嵌世界书随角色卡一起导出（character_book 字段），导入到 SillyTavern 时也会保留。',
          style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash.withValues(alpha: 0.9)),
        ),
        if (_card.characterBook != null) ...<Widget>[
          const SizedBox(height: 12),
          for (final entry in _card.characterBook!.entries.take(20))
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: SoulForgeTheme.coalLight,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF2A3040)),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(entry.title,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        Text(
                          entry.keys.join(', '),
                          style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                        ),
                      ],
                    ),
                  ),
                  Text('${entry.content.length} 字',
                      style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash)),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _greetingsTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
      children: <Widget>[
        LabeledField(
          label: '主开场白',
          hint: 'first_mes',
          description: '新建对话时默认显示的第一条消息。支持 {{char}} {{user}} 宏。',
          child: CodeField(controller: _firstMessage, minLines: 6, maxLines: 16),
        ),
        SectionHeader(
          '备用开场白 (${_greetings.length})',
          trailing: TextButton.icon(
            onPressed: () {
              setState(() => _greetings.add(''));
            },
            icon: const Icon(Icons.add, size: 14),
            label: const Text('添加'),
          ),
        ),
        if (_greetings.isEmpty)
          Text('备用开场白让同一角色可以有多个开局，新建对话时选择。',
              style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash.withValues(alpha: 0.9)))
        else
          for (var i = 0; i < _greetings.length; i++)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: SoulForgeTheme.coalLight,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF2A3040)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text('开场白 ${i + 1}',
                          style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ember)),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 15),
                        onPressed: () => setState(() => _greetings.removeAt(i)),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                  TextFormField(
                    initialValue: _greetings[i],
                    minLines: 3,
                    maxLines: 10,
                    style: const TextStyle(fontSize: 12, height: 1.5),
                    onChanged: (v) => _greetings[i] = v,
                    decoration: const InputDecoration(hintText: '另一段开场白…'),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _metaTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
      children: <Widget>[
        LabeledField(
          label: '标签',
          hint: '逗号分隔',
          child: TextField(controller: _tags),
        ),
        Row(
          children: <Widget>[
            Expanded(
              child: LabeledField(
                label: '作者',
                child: TextField(controller: _creator),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: LabeledField(
                label: '版本',
                child: TextField(controller: _version),
              ),
            ),
          ],
        ),
        LabeledField(
          label: '创作者备注',
          hint: 'creator_notes',
          description: '给人看的备注，不会进入提示词。',
          child: CodeField(controller: _creatorNotes, minLines: 4),
        ),
        SectionHeader('技术信息'),
        _infoRow('角色 ID', _card.id),
        _infoRow('规格', '${_card.spec} ${_card.specVersion}'),
        _infoRow('头像文件', _card.avatarFile ?? '(未设置)'),
        _infoRow('头像字节', _avatarBytes == null ? '(无)' : '${_avatarBytes!.lengthInBytes} bytes'),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: SoulForgeTheme.coalLighter,
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('导出兼容性',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              SizedBox(height: 6),
              Text(
                '保存时会同时写入 PNG（tEXt chunk: chara）与 JSON 备份，\n'
                '可直接被 SillyTavern / TavernAI / RisuAI 等客户端导入。',
                style: TextStyle(fontSize: 11, height: 1.5, color: SoulForgeTheme.ash),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 90,
            child: Text(label,
                style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
          ),
          Expanded(
            child: SelectableText(value, style: const TextStyle(fontSize: 11)),
          ),
        ],
      ),
    );
  }

  /// 一键生成角色形象。
  ///
  /// 会把当前表单里**还没保存**的内容临时写进角色卡再生成——用户往往是
  /// 先写设定、再顺手点生成形象，如果只读已保存的旧设定，出来的图会和
  /// 刚写的描述对不上。
  Future<void> _generateAvatar() async {
    if (_avatarGenerating) return;
    setState(() => _avatarGenerating = true);
    try {
      final snapshot = _card.copyWith(
        name: _name.text.trim().isEmpty ? _card.name : _name.text.trim(),
        description: _description.text,
        personality: _personality.text,
        scenario: _scenario.text,
      );

      final result = await showDialog<AvatarGenResult>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AvatarGenDialog(
          card: snapshot,
          service: _avatarService,
          initialPrompt: _avatarPrompt,
          initialStyle: AvatarStyleInfo.parse(
            _card.extensions['avatarStyle']?.toString(),
          ),
        ),
      );
      if (result == null || !mounted) return;
      // 生图接口不保证给 PNG（自定义接口常见 jpg/webp），而角色卡只能
      // 写进 PNG。这里先转码，转不了就明确告诉用户，别等保存时才炸。
      final Uint8List png;
      try {
        png = await ensurePngAvatar(result.bytes);
      } on AvatarImageException catch (e) {
        if (mounted) showSnack(context, '这张图用不了：${e.message}', error: true);
        return;
      }
      if (!mounted) return;
      setState(() {
        _avatarBytes = png;
        _avatarPrompt = result.prompt;
        // 提示词存进角色卡的 extensions：导出/导入都跟着走，
        // 下次打开还能接着改，而不是从零再猜一遍。
        _card.extensions['avatarPrompt'] = result.prompt;
        _card.extensions['avatarStyle'] = result.style.id;
      });
      showSnack(context, '形象已生成，记得点保存');
    } finally {
      if (mounted) setState(() => _avatarGenerating = false);
    }
  }

  Future<void> _pickAvatar() async {
    final result = await pickFileBytes(extensions: <String>['png', 'jpg', 'jpeg', 'webp']);
    if (result == null || !mounted) return;

    final Uint8List png;
    try {
      png = await ensurePngAvatar(result.bytes);
    } on AvatarImageException catch (e) {
      if (mounted) {
        showSnack(context, '「${result.name}」读不了：${e.message}', error: true);
      }
      return;
    }
    if (!mounted) return;
    setState(() => _avatarBytes = png);
  }

  Future<void> _editCharacterBook() async {
    final book = _card.characterBook ??
        WorldInfoBook(
          id: 'book_${_card.id}',
          name: '${_card.name} 的世界书',
          source: 'character',
        );

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WorldEditorScreen(appState: widget.appState, book: book),
      ),
    );
    setState(() => _card.characterBook = book);
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      showSnack(context, '角色名不能为空', error: true);
      return;
    }

    _card
      ..name = _name.text.trim()
      ..description = _description.text
      ..personality = _personality.text
      ..scenario = _scenario.text
      ..firstMessage = _firstMessage.text
      ..messageExample = _examples.text
      ..systemPrompt = _systemPrompt.text
      ..postHistoryInstructions = _postHistory.text
      ..creatorNotes = _creatorNotes.text
      ..tags = _tags.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList()
      ..creator = _creator.text.trim()
      ..characterVersion = _version.text.trim()
      ..alternateGreetings =
          _greetings.where((g) => g.trim().isNotEmpty).toList();

    if (widget.isNew) {
      await _persist(() => widget.appState.addCharacter(_card, avatarBytes: _avatarBytes));
    } else {
      await _persist(() => widget.appState.updateCharacter(_card, avatarBytes: _avatarBytes));
    }
  }

  /// 落盘，失败留在本页并说明原因。
  ///
  /// 以前这里是裸 await：头像字节不是 PNG（用户选了 jpg、生图接口返回 webp）
  /// 时 `PngCardCodec.encode` 抛异常，页面既不提示也不关闭，用户看到的就是
  /// 「设置了头像但什么都没发生」。
  Future<void> _persist(Future<void> Function() write) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      await write();
    } catch (e) {
      if (!mounted) return;
      showSnack(context, '保存失败：$e', error: true);
      return;
    }
    if (!mounted) return;
    // 先关页面再弹提示：SnackBar 挂在 ScaffoldMessenger 上，页面被 pop 之后
    // 它会换一个 Scaffold 承载，语义树里那批节点跟着搬家，Windows 的无障碍桥
    // 容易在这一帧报「Nodes left pending」。顺序反过来就没这回事。
    navigator.pop();
    showSnackOn(messenger, '已保存 ${_card.name}');
  }
}
