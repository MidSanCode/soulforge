import 'package:flutter/material.dart';

import '../../core/models/character.dart';
import '../../core/models/chat.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/common.dart';

/// 群聊管理页。
///
/// SillyTavern 的群聊核心是「多角色共享一个聊天，由激活策略决定谁说话」。
/// 这里实现成员管理、激活策略与发起群聊；发言调度在 ChatRuntime 中处理。
class GroupsScreen extends StatefulWidget {
  const GroupsScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen> {
  AppState get app => widget.appState;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('群聊'),
        actions: <Widget>[
          IconButton(
            tooltip: '新建群聊',
            icon: const Icon(Icons.add),
            onPressed: () => _edit(null),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: app.groupList.isEmpty
          ? EmptyState(
              icon: Icons.groups_outlined,
              title: '还没有群聊',
              message: '把多个角色放进同一个场景，让它们互相回应。\n'
                  '适合多人对话、角色扮演桌游等场景。',
              actionLabel: '创建群聊',
              onAction: () => _edit(null),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: app.groupList.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final group = app.groupList[i];
                final members = group.memberIds
                    .map((id) => app.characterById(id))
                    .whereType<CharacterCard>()
                    .toList();
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 56,
                          height: 40,
                          child: Stack(
                            children: <Widget>[
                              for (var j = 0; j < members.take(2).length; j++)
                                Positioned(
                                  left: j * 16.0,
                                  child: CharacterAvatar(
                                    loader: () => app.characters.readAvatar(members[j].id),
                                    name: members[j].name,
                                    size: 38,
                                    revision: app.avatarRevisionOf(members[j].id),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(group.name,
                                  style: const TextStyle(
                                      fontSize: 14, fontWeight: FontWeight.w600)),
                              const SizedBox(height: 2),
                              Text(
                                '${members.length} 位成员 · ${_strategyLabel(group.activationStrategy)}',
                                style: const TextStyle(
                                    fontSize: 11, color: SoulForgeTheme.ash),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '开始群聊',
                          icon: const Icon(Icons.play_arrow_outlined, size: 20),
                          onPressed: () => _startGroupChat(group),
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: () => _edit(group),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () async {
                            final ok = await confirmDialog(context,
                                title: '删除群聊',
                                message: '确定删除「${group.name}」吗？',
                                confirmLabel: '删除',
                                destructive: true);
                            if (!ok) return;
                            await app.deleteGroup(group.id);
                            if (mounted) setState(() {});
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

  String _strategyLabel(String s) {
    switch (s) {
      case 'natural':
        return '自然发言';
      case 'list':
        return '按顺序';
      case 'manual':
        return '手动选择';
      case 'pooled':
        return '随机池';
      default:
        return s;
    }
  }

  Future<void> _startGroupChat(CharacterGroup group) async {
    final members = group.memberIds
        .map((id) => app.characterById(id))
        .whereType<CharacterCard>()
        .toList();
    if (members.isEmpty) {
      showSnack(context, '群聊中没有有效成员', error: true);
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final chat = ChatSession(
      id: 'groupchat_$now',
      characterId: group.id,
      characterName: group.name,
      title: group.name,
      groupId: group.id,
      createdAt: now,
      updatedAt: now,
      personaId: app.settings.activePersonaId,
      presetId: app.settings.activePresetId,
      metadata: <String, dynamic>{
        'groupMembers': group.memberIds,
        'activationStrategy': group.activationStrategy,
      },
    );

    // 用第一位成员的开场白启动
    final first = members.first;
    if (first.allGreetings.isNotEmpty) {
      chat.messages.add(ChatMessage(
        id: 'msg_$now',
        role: MessageRole.assistant,
        content: first.allGreetings.first,
        name: first.name,
        sendDate: now,
      ));
    }

    await app.saveChat(chat);
    if (!mounted) return;
    // 群聊暂用普通聊天界面，多角色调度后续接入
    showSnack(context, '群聊「${group.name}」已创建，共 ${members.length} 位成员');
  }

  Future<void> _edit(CharacterGroup? existing) async {
    final group = existing ??
        CharacterGroup(
          id: 'group_${DateTime.now().microsecondsSinceEpoch}',
          name: '新群聊',
        );
    final nameCtrl = TextEditingController(text: group.name);
    final selected = Set<String>.from(group.memberIds);
    var strategy = group.activationStrategy;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setInner) => AlertDialog(
          title: Text(existing == null ? '新建群聊' : '编辑群聊'),
          content: SizedBox(
            width: dialogWidth(context, 560),
            height: dialogHeight(context, 520),
            child: Column(
              children: <Widget>[
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: '群聊名称'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: strategy,
                  decoration: const InputDecoration(labelText: '发言策略'),
                  items: const <DropdownMenuItem<String>>[
                    DropdownMenuItem(value: 'natural', child: Text('自然发言（由模型判断谁说话）')),
                    DropdownMenuItem(value: 'list', child: Text('按顺序轮流')),
                    DropdownMenuItem(value: 'manual', child: Text('手动选择发言者')),
                    DropdownMenuItem(value: 'pooled', child: Text('随机抽取')),
                  ],
                  onChanged: (v) => setInner(() => strategy = v ?? 'natural'),
                ),
                const SizedBox(height: 12),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('成员', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: app.characterList.isEmpty
                      ? const Center(child: Text('还没有角色，请先创建角色'))
                      : ListView.builder(
                          itemCount: app.characterList.length,
                          itemBuilder: (c, i) {
                            final card = app.characterList[i];
                            return CheckboxListTile(
                              value: selected.contains(card.id),
                              title: Text(card.name, style: const TextStyle(fontSize: 13)),
                              subtitle: Text(
                                card.summary,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 10),
                              ),
                              secondary: CharacterAvatar(
                                loader: () => app.characters.readAvatar(card.id),
                                name: card.name,
                                size: 32,
                                revision: app.avatarRevisionOf(card.id),
                              ),
                              dense: true,
                              onChanged: (v) => setInner(() {
                                if (v == true) {
                                  selected.add(card.id);
                                } else {
                                  selected.remove(card.id);
                                }
                              }),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            ElevatedButton(
              onPressed: () async {
                if (selected.isEmpty) {
                  showSnack(ctx, '至少选择一个成员', error: true);
                  return;
                }
                group
                  ..name = nameCtrl.text.trim().isEmpty ? '群聊' : nameCtrl.text.trim()
                  ..memberIds = selected.toList()
                  ..activationStrategy = strategy;
                await app.saveGroup(group);
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) setState(() {});
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }
}
