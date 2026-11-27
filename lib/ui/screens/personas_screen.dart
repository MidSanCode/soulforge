import 'package:flutter/material.dart';

import '../../core/models/preset.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/common.dart';

/// 用户人格管理。
class PersonasScreen extends StatefulWidget {
  const PersonasScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<PersonasScreen> createState() => _PersonasScreenState();
}

class _PersonasScreenState extends State<PersonasScreen> {
  AppState get app => widget.appState;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('用户人格'),
        actions: <Widget>[
          IconButton(
            tooltip: '新建人格',
            icon: const Icon(Icons.add),
            onPressed: () => _edit(null),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: app.personaList.isEmpty
          ? EmptyState(
              icon: Icons.person_outline,
              title: '还没有人格',
              message: '人格定义了「你」是谁：名字与描述会以 {{user}} 注入提示词。',
              actionLabel: '创建人格',
              onAction: () => _edit(null),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: app.personaList.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final persona = app.personaList[i];
                final isActive = app.settings.activePersonaId == persona.id;
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                    child: Row(
                      children: <Widget>[
                        PersonaAvatar(
                          name: persona.name,
                          size: 42,
                          color: isActive ? SoulForgeTheme.mint : SoulForgeTheme.soul,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Text(persona.name,
                                      style: const TextStyle(
                                          fontSize: 14, fontWeight: FontWeight.w600)),
                                  if (isActive) ...<Widget>[
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: SoulForgeTheme.mint.withValues(alpha: 0.18),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text('当前',
                                          style: TextStyle(
                                              fontSize: 9, color: SoulForgeTheme.mint)),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                persona.description.trim().isEmpty
                                    ? '（无描述）'
                                    : persona.description,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 11, color: SoulForgeTheme.ash),
                              ),
                            ],
                          ),
                        ),
                        if (!isActive)
                          IconButton(
                            tooltip: '设为当前',
                            icon: const Icon(Icons.check_circle_outline, size: 18),
                            onPressed: () async {
                              app.settings.activePersonaId = persona.id;
                              app.settings.userName = persona.name;
                              await app.saveSettings();
                              setState(() {});
                            },
                          ),
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: () => _edit(persona),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () async {
                            if (app.personaList.length <= 1) {
                              showSnack(context, '至少保留一个人格', error: true);
                              return;
                            }
                            final ok = await confirmDialog(context,
                                title: '删除人格',
                                message: '确定删除「${persona.name}」吗？',
                                confirmLabel: '删除',
                                destructive: true);
                            if (!ok) return;
                            await app.deletePersona(persona.id);
                            setState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  Future<void> _edit(Persona? existing) async {
    final persona = existing ??
        Persona(id: 'persona_${DateTime.now().microsecondsSinceEpoch}', name: '新人格');
    final nameCtrl = TextEditingController(text: persona.name);
    final descCtrl = TextEditingController(text: persona.description);
    final depthCtrl = TextEditingController(text: persona.depthPrompt);

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? '新建人格' : '编辑人格'),
        content: SizedBox(
          width: dialogWidth(context, 520),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                LabeledField(
                  label: '名字',
                  child: TextField(controller: nameCtrl, autofocus: true),
                ),
                LabeledField(
                  label: '描述',
                  hint: '注入为 {{user}}',
                  description: '你的外貌、身份、能力。留空则不注入。',
                  child: TextField(
                    controller: descCtrl,
                    minLines: 6,
                    maxLines: 14,
                    style: const TextStyle(fontSize: 13, height: 1.5),
                  ),
                ),
                LabeledField(
                  label: '深度提示',
                  hint: '可选',
                  description: '以指定深度注入的人格强化描述。',
                  child: TextField(controller: depthCtrl, minLines: 2, maxLines: 6),
                ),
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            onPressed: () async {
              persona
                ..name = nameCtrl.text.trim().isEmpty ? 'User' : nameCtrl.text.trim()
                ..description = descCtrl.text
                ..depthPrompt = depthCtrl.text;
              await app.savePersona(persona);
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) setState(() {});
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}
