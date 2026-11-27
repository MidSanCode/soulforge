import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/media/imagegen/image_gen_service.dart';
import '../../core/media/media_config.dart';
import '../../core/media/speech_service.dart';
import '../../core/models/chat.dart';
import '../../core/models/extensions.dart';
import '../../core/models/world_info.dart';
import '../../core/plugins/plugin_manager.dart';
import '../../core/plugins/plugin_registry.dart';
import '../../state/app_state.dart';
import '../../state/chat_runtime.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/common.dart';
import '../widgets/message_bubble.dart';
import 'preset_editor_screen.dart';
import 'prompt_inspector_sheet.dart';

/// 对话界面。
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.appState, required this.chat});

  final AppState appState;
  final ChatSession chat;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late ChatRuntime runtime;
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _inputFocus = FocusNode();

  bool _showQuickReplies = true;
  int _lastMessageCount = 0;

  /// 已经朗读过的最后一条助手消息 id。
  ///
  /// 用它避免「每次 setState 都重念一遍」，同时保证打开旧对话时
  /// 不会把历史消息全念出来（initState 里先对齐到当前最后一条）。
  String? _lastSpokenId;

  bool _generatingImage = false;

  @override
  void initState() {
    super.initState();
    runtime = ChatRuntime(
      appState: widget.appState,
      chat: widget.chat,
      plugins: PluginManagerRegistry.instance.manager,
    );
    runtime.addListener(_onRuntimeChanged);
    _lastMessageCount = widget.chat.messages.length;
    _lastSpokenId = _lastAssistantMessageId();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom(animate: false));
  }

  @override
  void dispose() {
    runtime.removeListener(_onRuntimeChanged);
    runtime.persistRuntime();
    runtime.dispose();
    // 离开对话时停止朗读，避免声音跟着用户跑到别的页面
    SpeechServiceRegistry.instance.service.stop();
    _input.dispose();
    _scroll.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onRuntimeChanged() {
    if (!mounted) return;
    setState(() {});
    final count = runtime.chat.messages.length;
    if (count != _lastMessageCount || runtime.isGenerating) {
      _lastMessageCount = count;
      _scrollToBottom();
    }
    _maybeAutoSpeak();
  }

  String? _lastAssistantMessageId() => _lastAssistantMessage()?.id;

  ChatMessage? _lastAssistantMessage() {
    for (var i = runtime.chat.messages.length - 1; i >= 0; i--) {
      final m = runtime.chat.messages[i];
      if (m.isAssistant && m.content.trim().isNotEmpty) return m;
    }
    return null;
  }

  /// 新的助手消息出现后自动朗读。
  void _maybeAutoSpeak() {
    final settings = widget.appState.settings;
    if (!settings.ttsEnabled) return;
    final config = ttsConfigFromSettings(settings);
    if (!config.autoSpeak) return;
    final service = SpeechServiceRegistry.instance.service;
    if (!service.isAvailable) return;

    final message = _lastAssistantMessage();
    if (message == null || message.id == _lastSpokenId) return;
    _lastSpokenId = message.id;
    unawaited(service.speak(
      message.content,
      voiceId: config.voice,
      characterId: runtime.chat.characterId,
    ));
  }

  void _scrollToBottom({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (animate) {
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      } else {
        _scroll.jumpTo(target);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final preset = widget.appState.activePreset;
    final connection = widget.appState.activeConnection;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            final navigator = Navigator.of(context);
            // 先持久化运行时状态再退出，不阻塞 UI
            runtime.persistRuntime().whenComplete(() {
              if (mounted) navigator.pop();
            });
          },
        ),
        title: Row(
          children: <Widget>[
            CharacterAvatar(
              loader: () => widget.appState.characters.readAvatar(runtime.chat.characterId),
              name: runtime.charName,
              size: 34,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    runtime.chat.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    <String>[
                      if (connection != null) connection.model,
                      if (preset.name.isNotEmpty) preset.name,
                      if (widget.appState.settings.showTokenCounts)
                        '${runtime.estimateContextTokens()} tok',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: '提示词检查器',
            icon: const Icon(Icons.visibility_outlined),
            onPressed: _openInspector,
          ),
          IconButton(
            tooltip: '世界书',
            icon: const Icon(Icons.menu_book_outlined),
            onPressed: _openWorldPicker,
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: _handleMenu,
            itemBuilder: (ctx) => <PopupMenuEntry<String>>[
              const PopupMenuItem(value: 'preset', child: Text('对话预设')),
              const PopupMenuItem(value: 'author_note', child: Text('作者注')),
              const PopupMenuItem(value: 'impersonate', child: Text('替我说话')),
              const PopupMenuItem(value: 'continue', child: Text('继续生成')),
              const PopupMenuItem(value: 'image', child: Text('生成一张图')),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'branch', child: Text('从最后一条分叉')),
              const PopupMenuItem(value: 'rename', child: Text('重命名对话')),
              const PopupMenuItem(value: 'export', child: Text('导出为 ST JSONL')),
              const PopupMenuItem(value: 'clear', child: Text('清空对话')),
            ],
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (runtime.error != null) _ErrorBanner(message: runtime.error!, onDismiss: () {
            setState(() => runtime.error = null);
          }),
          // 额度接近上限时的提醒。只在没有错误时显示，避免两条挤在一起。
          if (runtime.quotaWarning != null && runtime.error == null)
            _InfoBanner(
              icon: Icons.speed_outlined,
              message: runtime.quotaWarning!,
              onDismiss: () => setState(() => runtime.quotaWarning = null),
            ),
          if (runtime.autoIterating)
            _InfoBanner(
              icon: Icons.auto_fix_high,
              message: 'AI 正在后台完善角色设定…',
            )
          else if (runtime.autoIterationNotice != null)
            _InfoBanner(
              icon: Icons.check_circle_outline,
              message: runtime.autoIterationNotice!,
              onDismiss: () => setState(() => runtime.autoIterationNotice = null),
            )
          else if (runtime.autoIterationError != null)
            _InfoBanner(
              icon: Icons.info_outline,
              message: '自动迭代未生效：${runtime.autoIterationError}',
              onDismiss: () => setState(() => runtime.autoIterationError = null),
            ),
          if (_generatingImage) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.symmetric(vertical: 12),
              itemCount: runtime.chat.messages.length + (runtime.isGenerating ? 1 : 0),
              itemBuilder: (context, index) {
                if (index >= runtime.chat.messages.length) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 56, 4),
                    child: Container(
                      decoration: BoxDecoration(
                        color: SoulForgeTheme.coalLight,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(14),
                          topRight: Radius.circular(14),
                          bottomLeft: Radius.circular(4),
                          bottomRight: Radius.circular(14),
                        ),
                        border: Border.all(color: SoulForgeTheme.ember.withValues(alpha: 0.18)),
                      ),
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                      child: SelectableText(
                        runtime.streamingText ?? '',
                        style: const TextStyle(fontSize: 14, height: 1.6),
                      ),
                    ),
                  );
                }
                final msg = runtime.chat.messages[index];
                final prev = index > 0 ? runtime.chat.messages[index - 1] : null;
                final showName = prev == null || prev.role != msg.role || prev.name != msg.name;
                return MessageBubble(
                  message: msg,
                  runtime: runtime,
                  isStreaming: false,
                  showName: showName,
                  onEdit: () => _editMessage(msg),
                  onDelete: () => runtime.deleteMessage(msg.id),
                  onBranch: () => _branchFrom(msg),
                  onToggleHidden: () => runtime.toggleMessageHidden(msg.id),
                  onRegenerate: () => runtime.regenerate(),
                  onNewSwipe: () => runtime.swipeGenerate(),
                  onNextSwipe: () => runtime.nextSwipe(msg.id),
                  onPrevSwipe: () => runtime.prevSwipe(msg.id),
                );
              },
            ),
          ),
          _buildQuickReplies(),
          _buildInputBar(),
        ],
      ),
    );
  }

  // ---------- 输入区 ----------

  /// 输入框占位文案。
  ///
  /// 快捷键提示只对桌面端有意义：手机上没有 Ctrl 键，硬塞进占位文案
  /// 只会把真正有用的那半句挤掉（390dp 上光这串提示就占满一整行）。
  String _inputHint() {
    final desktop = switch (Theme.of(context).platform) {
      TargetPlatform.windows || TargetPlatform.macOS || TargetPlatform.linux => true,
      _ => false,
    };
    final base = '对 ${runtime.charName} 说点什么…';
    return desktop ? '$base（Ctrl+Enter 发送，/help 查看命令）' : base;
  }

  Widget _buildInputBar() {
    return Container(
      decoration: const BoxDecoration(
        color: SoulForgeTheme.coalLight,
        border: Border(top: BorderSide(color: Color(0xFF252B38))),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              IconButton(
                tooltip: _showQuickReplies ? '隐藏快捷回复' : '显示快捷回复',
                icon: Icon(
                  _showQuickReplies ? Icons.bolt : Icons.bolt_outlined,
                  color: _showQuickReplies ? SoulForgeTheme.ember : SoulForgeTheme.ash,
                  size: 20,
                ),
                onPressed: () => setState(() => _showQuickReplies = !_showQuickReplies),
              ),
              Expanded(
                child: Shortcuts(
                  shortcuts: const <ShortcutActivator, Intent>{
                    SingleActivator(LogicalKeyboardKey.enter, control: true):
                        _SendIntent(),
                  },
                  child: Actions(
                    actions: <Type, Action<Intent>>{
                      _SendIntent: CallbackAction<_SendIntent>(
                        onInvoke: (_) {
                          _send();
                          return null;
                        },
                      ),
                    },
                    child: TextField(
                      controller: _input,
                      focusNode: _inputFocus,
                      minLines: 1,
                      maxLines: 6,
                      textInputAction: TextInputAction.newline,
                      keyboardType: TextInputType.multiline,
                      style: const TextStyle(fontSize: 14, height: 1.5),
                      decoration: InputDecoration(
                        hintText: _inputHint(),
                        hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF5A6275)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      ),
                      onSubmitted: (_) {
                        if (widget.appState.settings.sendOnEnter) _send();
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (runtime.isGenerating)
                IconButton.filled(
                  tooltip: '停止生成',
                  style: IconButton.styleFrom(
                    backgroundColor: SoulForgeTheme.blood,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: runtime.stop,
                  icon: const Icon(Icons.stop, size: 20),
                )
              else
                IconButton.filled(
                  tooltip: '发送',
                  style: IconButton.styleFrom(
                    backgroundColor: SoulForgeTheme.ember,
                    foregroundColor: const Color(0xFF1A1208),
                  ),
                  onPressed: _send,
                  icon: const Icon(Icons.arrow_upward, size: 20),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              _MiniAction(
                icon: Icons.auto_awesome,
                label: '重新生成',
                onTap: runtime.isGenerating ? null : runtime.regenerate,
              ),
              _MiniAction(
                icon: Icons.person_outline,
                label: '替我说话',
                onTap: runtime.isGenerating
                    ? null
                    : () => runtime.generate(impersonate: true),
              ),
              _MiniAction(
                icon: Icons.play_arrow_outlined,
                label: '继续',
                onTap: runtime.isGenerating
                    ? null
                    : () => runtime.generate(continueMode: true),
              ),
              const Spacer(),
              Text(
                '${runtime.chat.messages.length} 条',
                style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickReplies() {
    if (!_showQuickReplies) return const SizedBox.shrink();
    final replies = widget.appState.quickReplyList;
    if (replies.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: <Widget>[
            Text(
              '在设置 → 快捷回复 中添加常用短语',
              style: TextStyle(
                fontSize: 11,
                color: SoulForgeTheme.ash.withValues(alpha: 0.7),
              ),
            ),
          ],
        ),
      );
    }
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        itemCount: replies.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          final qr = replies[i];
          return ActionChip(
            label: Text(qr.showLabel ? qr.label : qr.label.substring(0, 1)),
            avatar: Icon(_iconFor(qr.icon), size: 14, color: SoulForgeTheme.ember),
            onPressed: () => _useQuickReply(qr),
          );
        },
      ),
    );
  }

  IconData _iconFor(String name) {
    switch (name) {
      case 'refresh':
        return Icons.refresh;
      case 'star':
        return Icons.star_outline;
      case 'book':
        return Icons.menu_book_outlined;
      case 'person':
        return Icons.person_outline;
      default:
        return Icons.chat_bubble_outline;
    }
  }

  Future<void> _useQuickReply(QuickReply qr) async {
    final text = qr.message.trim();
    if (text.startsWith('/')) {
      await _handleSlashCommand(text);
      return;
    }
    if (qr.injectAs == 'user') {
      await runtime.sendMessage(text);
    } else {
      _input.text = text;
      _input.selection = TextSelection.collapsed(offset: text.length);
      _inputFocus.requestFocus();
    }
  }

  // ---------- 发送 ----------

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    if (runtime.isGenerating) return;

    if (text.startsWith('/')) {
      _input.clear();
      await _handleSlashCommand(text);
      return;
    }

    _input.clear();
    await runtime.sendMessage(text);
    if (mounted) _inputFocus.requestFocus();
  }

  /// STscript 风格的斜杠命令。
  Future<void> _handleSlashCommand(String raw) async {
    final parts = raw.trim().split(RegExp(r'\s+'));
    final command = parts.first.toLowerCase();
    final args = parts.skip(1).join(' ');

    switch (command) {
      case '/help':
        _showHelp();
        break;
      case '/continue':
        await runtime.generate(continueMode: true);
        break;
      case '/regen':
      case '/regenerate':
        await runtime.regenerate();
        break;
      case '/swipe':
        await runtime.swipeGenerate();
        break;
      case '/impersonate':
        await runtime.generate(impersonate: true);
        break;
      case '/stop':
        runtime.stop();
        break;
      case '/sys':
      case '/system':
        if (args.isNotEmpty) {
          final msg = ChatMessage(
            id: 'msg_${DateTime.now().microsecondsSinceEpoch}',
            role: MessageRole.system,
            content: args,
            sendDate: DateTime.now().millisecondsSinceEpoch,
          );
          await runtime.insertMessage(runtime.chat.messages.length, msg);
        }
        break;
      case '/hide':
        if (runtime.chat.messages.isNotEmpty) {
          await runtime.toggleMessageHidden(runtime.chat.messages.last.id);
        }
        break;
      case '/del':
        if (runtime.chat.messages.isNotEmpty) {
          await runtime.deleteMessage(runtime.chat.messages.last.id);
        }
        break;
      case '/branch':
        if (runtime.chat.messages.isNotEmpty) {
          await _branchFrom(runtime.chat.messages.last);
        }
        break;
      case '/clear':
        await _clearChat();
        break;
      case '/world':
        _openWorldPicker();
        break;
      case '/inspect':
        _openInspector();
        break;
      case '/img':
      case '/image':
        await _generateImage(prompt: args);
        break;
      case '/preset':
        _openPresetEditor();
        break;
      case '/note':
        _openAuthorNote();
        break;
      default:
        // 内置命令没命中，就交给插件。插件命令可以写成
        // `插件id:命令名`，也可以只写命令名（`command` 是带斜杠的，
        // 比对时由 PluginManager 统一剥掉）。
        final manager = PluginManagerRegistry.instance.manager;
        if (manager == null) {
          showSnack(context, '未知命令：$command（/help 查看列表）', error: true);
          return;
        }
        final bare = PluginManager.stripCommandPrefix(command);
        final all = manager.allCommands;
        final exists = bare.contains(':')
            ? all.any((e) => '${e.pluginId}:${e.command.name}' == bare)
            : all.any((e) => e.command.name == bare);
        if (!exists) {
          showSnack(
            context,
            '未知命令：$command（/help 查看列表，'
            '插件命令需要先安装并启用对应插件）',
            error: true,
          );
          return;
        }

        // 插件命令可能要发网络请求（/search 就是），先给个反馈再等，
        // 否则十几秒里界面毫无动静，看起来像卡死了。
        final messenger = ScaffoldMessenger.maybeOf(context);
        messenger?.showSnackBar(SnackBar(
          content: Text('正在执行 $command …'),
          duration: const Duration(seconds: 60),
        ));
        final result = await manager.runCommandByQualifiedName(command, args) ??
            await manager.runCommandByName(command, args);
        messenger?.hideCurrentSnackBar();
        if (!mounted) return;
        if (result == null) {
          showSnack(context, '未知命令：$command（/help 查看列表）', error: true);
        } else if (result.ok) {
          if (result.text.trim().isNotEmpty) {
            showSnack(context, result.text);
          }
        } else {
          showSnack(context, result.error, error: true);
        }
    }
  }

  void _showHelp() {
    // 插件命令是动态的，只能在这里现取
    final pluginCommands = PluginManagerRegistry.instance.manager?.allCommands ??
        const <PluginCommandEntry>[];

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('斜杠命令'),
        content: SizedBox(
          width: dialogWidth(context, 480),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const _HelpRow('/help', '显示此帮助'),
                const _HelpRow('/continue', '继续生成（不新增用户消息）'),
                const _HelpRow('/regen', '重新生成最后一条回复'),
                const _HelpRow('/swipe', '为最后一条回复生成新候选'),
                const _HelpRow('/impersonate', '以你的身份生成一条消息'),
                const _HelpRow('/stop', '停止当前生成'),
                const _HelpRow('/sys <文本>', '插入一条系统消息'),
                const _HelpRow('/hide', '隐藏最后一条消息（不进提示词）'),
                const _HelpRow('/del', '删除最后一条消息'),
                const _HelpRow('/branch', '从最后一条消息分叉'),
                const _HelpRow('/clear', '清空当前对话'),
                const _HelpRow('/world', '选择生效的世界书'),
                const _HelpRow('/inspect', '查看实际发送的提示词'),
                const _HelpRow('/img [描述]', '用生图模型生成一张图'),
                const _HelpRow('/preset', '编辑对话预设'),
                const _HelpRow('/note', '编辑作者注'),
                if (pluginCommands.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  const Text('插件命令',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: SoulForgeTheme.ember)),
                  const SizedBox(height: 6),
                  for (final entry in pluginCommands)
                    _HelpRow(
                      '/${entry.command.name}',
                      '${entry.command.description}（${entry.pluginName}）',
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }

  // ---------- 操作 ----------

  Future<void> _editMessage(ChatMessage msg) async {
    final controller = TextEditingController(text: msg.content);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑消息'),
        content: SizedBox(
          width: dialogWidth(context, 560),
          child: TextField(
            controller: controller,
            minLines: 8,
            maxLines: 20,
            style: const TextStyle(fontSize: 13, height: 1.5),
            decoration: const InputDecoration(),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result != null) await runtime.editMessage(msg.id, result);
  }

  Future<void> _branchFrom(ChatMessage msg) async {
    final branched = await runtime.branchFrom(msg.id);
    if (branched == null || !mounted) return;
    showSnack(context, '已创建分支对话');
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(appState: widget.appState, chat: branched),
      ),
    );
  }

  Future<void> _clearChat() async {
    final ok = await confirmDialog(
      context,
      title: '清空对话',
      message: '将删除本对话中的全部消息，无法恢复。确定继续吗？',
      confirmLabel: '清空',
      destructive: true,
    );
    if (!ok) return;
    runtime.chat.messages.clear();
    await widget.appState.saveChat(runtime.chat);
    setState(() {});
  }

  Future<void> _openInspector() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: SoulForgeTheme.coalLight,
      builder: (_) => PromptInspectorSheet(runtime: runtime),
    );
  }

  Future<void> _openWorldPicker() async {
    final selected = Set<String>.from(runtime.chat.worldIds);
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setInner) => AlertDialog(
          title: const Text('生效的世界书'),
          content: SizedBox(
            width: dialogWidth(context, 520),
            child: widget.appState.worldList.isEmpty
                ? const Text('还没有世界书。可在「世界书」页创建或导入。')
                : ListView(
                    shrinkWrap: true,
                    children: <Widget>[
                      for (final book in widget.appState.worldList)
                        CheckboxListTile(
                          value: selected.contains(book.id),
                          title: Text(book.name),
                          subtitle: Text(
                            '${book.entries.length} 条条目 · 启用 ${book.enabledCount}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          onChanged: (v) => setInner(() {
                            if (v == true) {
                              selected.add(book.id);
                            } else {
                              selected.remove(book.id);
                            }
                          }),
                        ),
                      if (runtime.character?.characterBook != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            '内嵌世界书「${runtime.character.characterBook.name}」始终生效',
                            style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
                          ),
                        ),
                    ],
                  ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            TextButton(
              onPressed: () async {
                final book = await showCreateWorldDialog(context, widget.appState);
                if (book != null) setInner(() => selected.add(book.id));
              },
              child: const Text('新建世界书'),
            ),
            ElevatedButton(
              onPressed: () async {
                runtime.chat.worldIds = selected.toList();
                await widget.appState.saveChat(runtime.chat);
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

  Future<void> _openPresetEditor() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PresetEditorScreen(
          appState: widget.appState,
          preset: widget.appState.activePreset,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openAuthorNote() async {
    final raw = widget.appState.settings.extensionSettings['authorNote'];
    final note = raw is Map
        ? AuthorNote.fromJson(Map<String, dynamic>.from(raw))
        : AuthorNote();
    final contentCtrl = TextEditingController(text: note.content);
    var depth = note.depth;
    var role = note.role;
    var enabled = note.enabled;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setInner) => AlertDialog(
          title: const Text('作者注 (Author\'s Note)'),
          content: SizedBox(
            width: dialogWidth(context, 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用'),
                  value: enabled,
                  onChanged: (v) => setInner(() => enabled = v),
                ),
                TextField(
                  controller: contentCtrl,
                  minLines: 4,
                  maxLines: 10,
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    hintText: '注入到聊天中的提示，支持 {{char}} {{user}} 等宏',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    const Text('深度', style: TextStyle(fontSize: 13)),
                    Expanded(
                      child: Slider(
                        value: depth.toDouble(),
                        min: 0,
                        max: 20,
                        divisions: 20,
                        label: '$depth',
                        onChanged: (v) => setInner(() => depth = v.round()),
                      ),
                    ),
                    Text('$depth', style: const TextStyle(fontSize: 12)),
                  ],
                ),
                DropdownButtonFormField<int>(
                  isExpanded: true,
                  initialValue: role,
                  decoration: const InputDecoration(labelText: '插入角色'),
                  items: const <DropdownMenuItem<int>>[
                    DropdownMenuItem(value: 0, child: Text('System')),
                    DropdownMenuItem(value: 1, child: Text('User')),
                    DropdownMenuItem(value: 2, child: Text('Assistant')),
                  ],
                  onChanged: (v) => setInner(() => role = v ?? 0),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            ElevatedButton(
              onPressed: () async {
                final updated = AuthorNote(
                  content: contentCtrl.text,
                  depth: depth,
                  role: role,
                  enabled: enabled,
                );
                widget.appState.settings.extensionSettings['authorNote'] = updated.toJson();
                await widget.appState.saveSettings();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleMenu(String value) async {
    switch (value) {
      case 'preset':
        await _openPresetEditor();
        break;
      case 'author_note':
        await _openAuthorNote();
        break;
      case 'impersonate':
        await runtime.generate(impersonate: true);
        break;
      case 'continue':
        await runtime.generate(continueMode: true);
        break;
      case 'image':
        await _generateImage();
        break;
      case 'branch':
        if (runtime.chat.messages.isNotEmpty) {
          await _branchFrom(runtime.chat.messages.last);
        }
        break;
      case 'rename':
        await _renameChat();
        break;
      case 'export':
        await _exportChat();
        break;
      case 'clear':
        await _clearChat();
        break;
    }
  }

  Future<void> _renameChat() async {
    final controller = TextEditingController(text: runtime.chat.title);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名对话'),
        content: TextField(controller: controller, autofocus: true),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result != null && result.trim().isNotEmpty) {
      runtime.chat.title = result.trim();
      await widget.appState.saveChat(runtime.chat);
      setState(() {});
    }
  }

  Future<void> _exportChat() async {
    final jsonl = runtime.chat.toStJsonl();
    final path = await saveFileWithDialog(
      suggestedName: '${runtime.chat.displayTitle}.jsonl',
      bytes: jsonl.codeUnits,
      extensions: <String>['jsonl'],
    );
    if (!mounted) return;
    if (path != null) {
      showSnack(context, '已导出到 $path');
    }
  }

  // ---------- 生图 ----------

  Future<void> _generateImage({String prompt = ''}) async {
    final config = imageGenConfigFromSettings(widget.appState.settings);
    final service = ImageGenRegistry.instance.service;
    if (!config.isConfigured || service == null) {
      showSnack(context, '还没配置生图模型（设置 → 图像生成）', error: true);
      return;
    }
    if (_generatingImage) return;

    final controller = TextEditingController(
      text: prompt.trim().isEmpty ? _defaultImagePrompt() : prompt.trim(),
    );
    final submitted = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('生成图片'),
        content: SizedBox(
          width: dialogWidth(context, 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TextField(
                controller: controller,
                minLines: 3,
                maxLines: 8,
                autofocus: true,
                style: const TextStyle(fontSize: 13, height: 1.5),
                decoration: const InputDecoration(hintText: '描述你想要的画面'),
              ),
              const SizedBox(height: 10),
              Text(
                '${config.model} · ${config.size}',
                style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('生成'),
          ),
        ],
      ),
    );
    if (submitted == null || submitted.isEmpty || !mounted) return;

    setState(() => _generatingImage = true);
    final outcome = await service.generate(
      prompt: submitted,
      characterId: runtime.chat.characterId,
    );
    if (!mounted) return;
    setState(() => _generatingImage = false);

    if (!outcome.ok) {
      showSnack(context, '生图失败：${outcome.error}', error: true);
      return;
    }
    await runtime.insertImageMessage(
      imagePath: outcome.savedPath,
      prompt: outcome.prompt,
    );
    if (mounted) showSnack(context, '图片已生成');
  }

  /// 默认提示词：拿最后一条 AI 回复当起点，省去用户重新描述场景。
  String _defaultImagePrompt() {
    for (var i = runtime.chat.messages.length - 1; i >= 0; i--) {
      final m = runtime.chat.messages[i];
      if (m.isAssistant && m.content.trim().isNotEmpty) {
        final text = m.content.replaceAll(RegExp(r'\s+'), ' ').trim();
        return text.length > 160 ? text.substring(0, 160) : text;
      }
    }
    return '${runtime.charName} 的肖像，精致细节，柔和光线';
  }
}

class _SendIntent extends Intent {
  const _SendIntent();
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({required this.icon, required this.label, this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon,
                size: 13,
                color: enabled ? SoulForgeTheme.ash : SoulForgeTheme.ash.withValues(alpha: 0.4)),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: enabled ? SoulForgeTheme.ash : SoulForgeTheme.ash.withValues(alpha: 0.4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: SoulForgeTheme.blood.withValues(alpha: 0.16),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        children: <Widget>[
          const Icon(Icons.error_outline, size: 16, color: SoulForgeTheme.blood),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Color(0xFFFFC9C9)),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 16),
            onPressed: onDismiss,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
        ],
      ),
    );
  }
}

/// 一条轻量提示条（自动迭代进度/结果、生图状态等）。
///
/// 与 [_ErrorBanner] 分开：这些是「后台发生了什么」的信息，
/// 不该用错误色吓用户。
class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.icon, required this.message, this.onDismiss});

  final IconData icon;
  final String message;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: SoulForgeTheme.ember.withValues(alpha: 0.10),
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 15, color: SoulForgeTheme.ember),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ember),
            ),
          ),
          if (onDismiss != null)
            IconButton(
              icon: const Icon(Icons.close, size: 14),
              color: SoulForgeTheme.ash,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: onDismiss,
            ),
        ],
      ),
    );
  }
}

class _HelpRow extends StatelessWidget {
  const _HelpRow(this.command, this.description);

  final String command;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 130,
            child: Text(
              command,
              style: const TextStyle(
                fontSize: 12,
                fontFamily: 'Consolas',
                color: SoulForgeTheme.ember,
              ),
            ),
          ),
          Expanded(
            child: Text(description, style: const TextStyle(fontSize: 12, height: 1.4)),
          ),
        ],
      ),
    );
  }
}

/// 新建世界书对话框。
Future<WorldInfoBook?> showCreateWorldDialog(BuildContext context, AppState appState) async {
  final controller = TextEditingController(text: '新世界书');
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('新建世界书'),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(labelText: '名称'),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, controller.text.trim()),
          child: const Text('创建'),
        ),
      ],
    ),
  );
  if (name == null || name.isEmpty) return null;
  final book = WorldInfoBook(
    id: DateTime.now().microsecondsSinceEpoch.toString(),
    name: name,
  );
  await appState.saveWorld(book);
  return book;
}
