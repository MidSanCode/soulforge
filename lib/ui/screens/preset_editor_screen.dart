import 'package:flutter/material.dart';

import '../../core/models/preset.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 预设编辑器：管理提示词段顺序、内容与采样参数。
class PresetEditorScreen extends StatefulWidget {
  const PresetEditorScreen({super.key, required this.appState, required this.preset});

  final AppState appState;
  final Preset preset;

  @override
  State<PresetEditorScreen> createState() => _PresetEditorScreenState();
}

class _PresetEditorScreenState extends State<PresetEditorScreen> {
  late Preset _preset = widget.preset.copyWith();
  late final TextEditingController _systemPrompt =
      TextEditingController(text: _preset.systemPrompt);
  late final TextEditingController _jailbreak = TextEditingController(text: _preset.jailbreak);
  late final TextEditingController _continueNudge =
      TextEditingController(text: _preset.continueNudge);
  late final TextEditingController _impersonation =
      TextEditingController(text: _preset.impersonationPrompt);
  late final TextEditingController _groupNudge = TextEditingController(text: _preset.groupNudge);
  late final TextEditingController _assistantPrefill =
      TextEditingController(text: _preset.assistantPrefill);
  bool _dirty = false;

  @override
  void dispose() {
    _systemPrompt.dispose();
    _jailbreak.dispose();
    _continueNudge.dispose();
    _impersonation.dispose();
    _groupNudge.dispose();
    _assistantPrefill.dispose();
    super.dispose();
  }

  void _markDirty() => setState(() => _dirty = true);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: <Widget>[
            const Text('预设'),
            const SizedBox(width: 8),
            Text(_preset.name,
                style: const TextStyle(fontSize: 13, color: SoulForgeTheme.ash)),
          ],
        ),
        actions: <Widget>[
          TextButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined, size: 16),
            label: const Text('保存'),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: _handleMenu,
            itemBuilder: (ctx) => <PopupMenuEntry<String>>[
              const PopupMenuItem(value: 'duplicate', child: Text('另存为副本')),
              const PopupMenuItem(value: 'export', child: Text('导出 JSON')),
              if (!_preset.builtin)
                const PopupMenuItem(value: 'delete', child: Text('删除预设')),
            ],
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: <Widget>[
          // 预设选择
          _PresetPicker(
            presets: widget.appState.presetList,
            currentId: _preset.id,
            onSelected: (p) async {
              if (_dirty) {
                final ok = await confirmDialog(context,
                    title: '放弃修改？', message: '当前预设的修改尚未保存，切换后会丢失。');
                if (!ok) return;
              }
              setState(() {
                _preset = p.copyWith();
                _syncControllers();
                _dirty = false;
              });
            },
          ),
          const SizedBox(height: 16),

          SectionHeader('核心提示词', trailing: Text('支持 {{char}} {{user}} 等宏',
              style: TextStyle(fontSize: 10, color: SoulForgeTheme.ash))),
          LabeledField(
            label: 'System Prompt',
            hint: '主提示词',
            description: '角色卡自带 system_prompt 时会被覆盖。',
            child: CodeField(controller: _systemPrompt, minLines: 5),
          ),
          LabeledField(
            label: 'Jailbreak / Post-History',
            hint: '历史之后的指令',
            child: CodeField(controller: _jailbreak, minLines: 3),
          ),
          LabeledField(
            label: '继续生成提示',
            child: CodeField(controller: _continueNudge, minLines: 2),
          ),
          LabeledField(
            label: '替我说话提示',
            child: CodeField(controller: _impersonation, minLines: 2),
          ),
          LabeledField(
            label: '群聊提示',
            child: CodeField(controller: _groupNudge, minLines: 2),
          ),
          LabeledField(
            label: 'Assistant Prefill',
            hint: '预填充',
            description: '让模型从指定前缀开始续写，留空则禁用。',
            child: CodeField(controller: _assistantPrefill, minLines: 2),
          ),

          SectionHeader('上下文与格式'),
          LabeledField(
            label: '上下文窗口',
            hint: 'tokens',
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Slider(
                    value: _preset.maxContextTokens.toDouble().clamp(1024, 200000),
                    min: 1024,
                    max: 200000,
                    divisions: 199,
                    onChanged: (v) {
                      _preset.maxContextTokens = v.round();
                      _markDirty();
                    },
                  ),
                ),
                SizedBox(
                  width: 84,
                  child: Text('${_preset.maxContextTokens}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          LabeledField(
            label: '回复长度上限',
            hint: 'tokens',
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Slider(
                    value: _preset.maxResponseTokens.toDouble().clamp(64, 8192),
                    min: 64,
                    max: 8192,
                    divisions: 127,
                    onChanged: (v) {
                      _preset.maxResponseTokens = v.round();
                      _markDirty();
                    },
                  ),
                ),
                SizedBox(
                  width: 84,
                  child: Text('${_preset.maxResponseTokens}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('在消息前加上说话者名字', style: TextStyle(fontSize: 13)),
            subtitle: const Text('例如「Alice: 你好」，有助于区分多角色',
                style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
            value: _preset.includeNames,
            onChanged: (v) {
              _preset.includeNames = v;
              _markDirty();
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('使用停止字符串', style: TextStyle(fontSize: 13)),
            subtitle: const Text('自动在角色名处截断，防止模型替你说话',
                style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
            value: _preset.useStopStrings,
            onChanged: (v) {
              _preset.useStopStrings = v;
              _markDirty();
            },
          ),

          SectionHeader('采样参数'),
          SliderRow(
            label: 'Temperature',
            value: _preset.samplers.temperature,
            min: 0,
            max: 2,
            decimals: 2,
            onChanged: (v) {
              _preset.samplers.temperature = v;
              _markDirty();
            },
          ),
          SliderRow(
            label: 'Top P',
            value: _preset.samplers.topP,
            min: 0,
            max: 1,
            decimals: 2,
            onChanged: (v) {
              _preset.samplers.topP = v;
              _markDirty();
            },
          ),
          SliderRow(
            label: 'Top K',
            value: _preset.samplers.topK.toDouble(),
            min: 0,
            max: 200,
            decimals: 0,
            onChanged: (v) {
              _preset.samplers.topK = v.round();
              _markDirty();
            },
          ),
          SliderRow(
            label: 'Frequency Pen.',
            value: _preset.samplers.frequencyPenalty,
            min: -2,
            max: 2,
            decimals: 2,
            onChanged: (v) {
              _preset.samplers.frequencyPenalty = v;
              _markDirty();
            },
          ),
          SliderRow(
            label: 'Presence Pen.',
            value: _preset.samplers.presencePenalty,
            min: -2,
            max: 2,
            decimals: 2,
            onChanged: (v) {
              _preset.samplers.presencePenalty = v;
              _markDirty();
            },
          ),
          SliderRow(
            label: 'Repetition Pen.',
            value: _preset.samplers.repetitionPenalty,
            min: 0.5,
            max: 2,
            decimals: 2,
            onChanged: (v) {
              _preset.samplers.repetitionPenalty = v;
              _markDirty();
            },
          ),

          SectionHeader('提示词段顺序'),
          Text(
            '拖动调整顺序；开关控制是否启用。Marker 类型的内容由角色卡动态填充。',
            style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash.withValues(alpha: 0.9)),
          ),
          const SizedBox(height: 10),
          _PromptListEditor(
            prompts: _preset.prompts,
            onChanged: (list) {
              _preset.prompts = list;
              _markDirty();
            },
          ),
        ],
      ),
    );
  }

  void _syncControllers() {
    _systemPrompt.text = _preset.systemPrompt;
    _jailbreak.text = _preset.jailbreak;
    _continueNudge.text = _preset.continueNudge;
    _impersonation.text = _preset.impersonationPrompt;
    _groupNudge.text = _preset.groupNudge;
    _assistantPrefill.text = _preset.assistantPrefill;
  }

  Future<void> _save() async {
    _preset.systemPrompt = _systemPrompt.text;
    _preset.jailbreak = _jailbreak.text;
    _preset.continueNudge = _continueNudge.text;
    _preset.impersonationPrompt = _impersonation.text;
    _preset.groupNudge = _groupNudge.text;
    _preset.assistantPrefill = _assistantPrefill.text;
    await widget.appState.savePreset(_preset);
    if (!mounted) return;
    setState(() => _dirty = false);
    showSnack(context, '预设已保存');
  }

  Future<void> _handleMenu(String value) async {
    switch (value) {
      case 'duplicate':
        final copy = _preset.copyWith(
          id: 'preset_${DateTime.now().microsecondsSinceEpoch}',
          name: '${_preset.name} 副本',
        );
        copy.builtin = false;
        await widget.appState.savePreset(copy);
        if (!mounted) return;
        setState(() {
          _preset = copy;
          _dirty = false;
        });
        showSnack(context, '已创建副本');
        break;
      case 'export':
        final path = await saveFileWithDialog(
          suggestedName: '${_preset.name}.json',
          bytes: _preset.toJsonString().codeUnits,
          extensions: <String>['json'],
        );
        if (mounted && path != null) showSnack(context, '已导出到 $path');
        break;
      case 'delete':
        final ok = await confirmDialog(context,
            title: '删除预设',
            message: '确定删除「${_preset.name}」吗？',
            confirmLabel: '删除',
            destructive: true);
        if (!ok) return;
        await widget.appState.deletePreset(_preset.id);
        if (mounted) Navigator.pop(context);
        break;
    }
  }
}

class _PresetPicker extends StatelessWidget {
  const _PresetPicker({
    required this.presets,
    required this.currentId,
    required this.onSelected,
  });

  final List<Preset> presets;
  final String currentId;
  final ValueChanged<Preset> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: SoulForgeTheme.coalLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF2A3040)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: presets.any((p) => p.id == currentId) ? currentId : null,
          isExpanded: true,
          hint: const Text('选择预设'),
          items: presets
              .map((p) => DropdownMenuItem<String>(
                    value: p.id,
                    child: Row(
                      children: <Widget>[
                        Text(p.name),
                        if (p.builtin) ...<Widget>[
                          const SizedBox(width: 8),
                          const Icon(Icons.lock_outline, size: 12, color: SoulForgeTheme.ash),
                        ],
                      ],
                    ),
                  ))
              .toList(),
          onChanged: (id) {
            if (id == null) return;
            final preset = presets.firstWhere((p) => p.id == id);
            onSelected(preset);
          },
        ),
      ),
    );
  }
}

class _PromptListEditor extends StatelessWidget {
  const _PromptListEditor({required this.prompts, required this.onChanged});

  final List<PromptTemplate> prompts;
  final ValueChanged<List<PromptTemplate>> onChanged;

  @override
  Widget build(BuildContext context) {
    // 同 quick_replies_screen：ReorderableListView 注册的自定义无障碍动作
    // 会踩到引擎 Windows 无障碍桥的状态不同步（flutter#103808），
    // 表现是一串 `Failed to update ui::AXTree, error: 50`。
    return ExcludeSemantics(
      child: ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: prompts.length,
      onReorderItem: (oldIndex, newIndex) {
        final list = List<PromptTemplate>.from(prompts);
        if (newIndex > oldIndex) newIndex -= 1;
        final item = list.removeAt(oldIndex);
        list.insert(newIndex, item);
        onChanged(list);
      },
      itemBuilder: (context, i) {
        final p = prompts[i];
        return Container(
          key: ValueKey(p.id),
          margin: const EdgeInsets.only(bottom: 6),
          decoration: BoxDecoration(
            color: SoulForgeTheme.coalLight,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF2A3040)),
          ),
          child: Row(
            children: <Widget>[
              ReorderableDragStartListener(
                index: i,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                  child: Icon(Icons.drag_indicator, size: 16, color: SoulForgeTheme.ash),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(p.name.isEmpty ? p.id : p.name,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                    Text(
                      p.marker
                          ? 'Marker · ${p.role} · 由角色卡填充'
                          : '${p.role} · ${p.content.length} 字符',
                      style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                    ),
                  ],
                ),
              ),
              Switch(
                value: p.enabled,
                onChanged: (v) {
                  final list = List<PromptTemplate>.from(prompts);
                  list[i] = PromptTemplate.fromJson(p.toJson())
                    ..enabled = v;
                  onChanged(list);
                },
              ),
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 16),
                onPressed: () async {
                  final result = await showDialog<PromptTemplate>(
                    context: context,
                    builder: (ctx) => _PromptEditDialog(prompt: p),
                  );
                  if (result != null) {
                    final list = List<PromptTemplate>.from(prompts);
                    list[i] = result;
                    onChanged(list);
                  }
                },
              ),
            ],
          ),
        );
      },
      ),
    );
  }
}

class _PromptEditDialog extends StatefulWidget {
  const _PromptEditDialog({required this.prompt});

  final PromptTemplate prompt;

  @override
  State<_PromptEditDialog> createState() => _PromptEditDialogState();
}

class _PromptEditDialogState extends State<_PromptEditDialog> {
  late final TextEditingController _content =
      TextEditingController(text: widget.prompt.content);
  late final TextEditingController _name = TextEditingController(text: widget.prompt.name);
  late String _role = widget.prompt.role;
  late int _order = widget.prompt.injectionOrder;

  @override
  void dispose() {
    _content.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.prompt.marker ? 'Marker: ${widget.prompt.id}' : '编辑提示词段'),
      content: SizedBox(
        width: dialogWidth(context, 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: DropdownButtonFormField<String>(
   isExpanded: true,
                    initialValue: _role,
                    decoration: const InputDecoration(labelText: '角色'),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(value: 'system', child: Text('system')),
                      DropdownMenuItem(value: 'user', child: Text('user')),
                      DropdownMenuItem(value: 'assistant', child: Text('assistant')),
                    ],
                    onChanged: (v) => setState(() => _role = v ?? 'system'),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 120,
                  child: TextFormField(
                    initialValue: _order.toString(),
                    decoration: const InputDecoration(labelText: '顺序'),
                    keyboardType: TextInputType.number,
                    onChanged: (v) => _order = int.tryParse(v) ?? _order,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _content,
              minLines: 8,
              maxLines: 16,
              style: const TextStyle(fontSize: 12, height: 1.5, fontFamily: 'Consolas'),
              decoration: const InputDecoration(
                hintText: '支持 {{char}} {{user}} {{description}} 等宏',
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        ElevatedButton(
          onPressed: () {
            final updated = PromptTemplate.fromJson(widget.prompt.toJson())
              ..name = _name.text
              ..content = _content.text
              ..role = _role
              ..injectionOrder = _order;
            Navigator.pop(context, updated);
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
