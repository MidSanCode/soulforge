import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/models/character.dart';
import '../../core/models/chat.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/common.dart';
import 'chat_screen.dart';

/// 对话列表页（首页）。
class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key, required this.appState, this.onOpenCharacter});

  final AppState appState;
  final VoidCallback? onOpenCharacter;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  String _query = '';

  AppState get app => widget.appState;

  @override
  Widget build(BuildContext context) {
    final chats = app.chatList.where((c) {
      if (_query.trim().isEmpty) return true;
      final q = _query.toLowerCase();
      return c.displayTitle.toLowerCase().contains(q) ||
          c.characterName.toLowerCase().contains(q) ||
          (c.lastMessage?.content.toLowerCase().contains(q) ?? false);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('对话'),
        actions: <Widget>[
          IconButton(
            tooltip: '新对话',
            icon: const Icon(Icons.add_comment_outlined),
            onPressed: widget.onOpenCharacter,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              decoration: const InputDecoration(
                hintText: '搜索对话…',
                prefixIcon: Icon(Icons.search, size: 20),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: chats.isEmpty
                ? EmptyState(
                    icon: Icons.chat_bubble_outline,
                    title: app.chatList.isEmpty ? '还没有对话' : '没有匹配的对话',
                    message: app.chatList.isEmpty
                        ? '选择一个角色开始对话。所有记录都保存在本地。'
                        : null,
                    actionLabel: app.chatList.isEmpty ? '选择角色' : null,
                    onAction: app.chatList.isEmpty ? widget.onOpenCharacter : null,
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: chats.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final chat = chats[i];
                      return _ChatTile(
                        chat: chat,
                        appState: app,
                        onTap: () => _openChat(chat),
                        onDelete: () => _deleteChat(chat),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _openChat(ChatSession chat) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(appState: app, chat: chat),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _deleteChat(ChatSession chat) async {
    final ok = await confirmDialog(context,
        title: '删除对话',
        message: '确定删除「${chat.displayTitle}」吗？${chat.messageCount} 条消息将被永久删除。',
        confirmLabel: '删除',
        destructive: true);
    if (!ok) return;
    await app.deleteChat(chat);
    if (mounted) setState(() {});
  }
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({
    required this.chat,
    required this.appState,
    required this.onTap,
    required this.onDelete,
  });

  final ChatSession chat;
  final AppState appState;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final last = chat.lastMessage;
    final time = chat.updatedAt > 0
        ? DateFormat('MM-dd HH:mm').format(
            DateTime.fromMillisecondsSinceEpoch(chat.updatedAt))
        : '';

    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              CharacterAvatar(
                loader: () => appState.characters.readAvatar(chat.characterId),
                name: chat.characterName,
                size: 46,
                revision: appState.avatarRevisionOf(chat.characterId),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            chat.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(time,
                            style: const TextStyle(
                                fontSize: 10, color: SoulForgeTheme.ash)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      last == null
                          ? '（暂无消息）'
                          : '${last.isUser ? '你' : chat.characterName}: ${last.content}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: SoulForgeTheme.ash,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        Text('${chat.messageCount} 条消息',
                            style: const TextStyle(
                                fontSize: 10, color: Color(0xFF5A6275))),
                        const Spacer(),
                        InkWell(
                          onTap: onDelete,
                          borderRadius: BorderRadius.circular(6),
                          child: const Padding(
                            padding: EdgeInsets.all(3),
                            child: Icon(Icons.delete_outline,
                                size: 15, color: SoulForgeTheme.ash),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 供外部使用的角色选择器（新建对话）。
Future<CharacterCard?> pickCharacter(
  BuildContext context,
  AppState appState,
) async {
  return showDialog<CharacterCard>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('选择角色'),
      content: SizedBox(
        width: dialogWidth(context, 480),
        height: dialogHeight(context, 420),
        child: appState.characterList.isEmpty
            ? const Center(child: Text('还没有角色，请先在「角色」页导入。'))
            : ListView.builder(
                itemCount: appState.characterList.length,
                itemBuilder: (c, i) {
                  final card = appState.characterList[i];
                  return ListTile(
                    leading: CharacterAvatar(
                      loader: () => appState.characters.readAvatar(card.id),
                      name: card.name,
                      size: 38,
                      revision: appState.avatarRevisionOf(card.id),
                    ),
                    title: Text(card.name),
                    subtitle: Text(
                      card.summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                    onTap: () => Navigator.pop(ctx, card),
                  );
                },
              ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
      ],
    ),
  );
}
