import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/commands/slash_commands.dart';
import '../../core/diagnostics/app_log.dart';
import '../../core/documents/document_extractor.dart';
import '../../core/media/imagegen/image_gen_service.dart';
import '../../core/media/media_config.dart';
import '../../core/media/speech_service.dart';
import '../../core/models/attachment.dart';
import '../../core/models/chat.dart';
import '../../core/models/extensions.dart';
import '../../core/models/message_split.dart';
import '../../core/models/world_info.dart';
import '../../core/plugins/plugin_manager.dart';
import '../../core/plugins/plugin_registry.dart';
import '../../core/prompt/prompt_image.dart';
import '../../core/prompt/tool_calls.dart';
import '../../state/app_state.dart';
import '../../state/chat_runtime.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/common.dart';
import '../widgets/log_panel.dart';
import '../widgets/markdown_text.dart';
import '../widgets/message_bubble.dart';
import '../widgets/slash_command_menu.dart';
import '../widgets/sticker_panel.dart';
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

  /// 当前匹配到的斜杠命令（空列表表示不显示补全菜单）。
  List<SlashCommandSpec> _commandMatches = const <SlashCommandSpec>[];

  /// 补全菜单里的高亮项（Tab 补全的就是它）。
  int _commandHighlight = 0;

  /// 上一次匹配结果的名字串。
  ///
  /// 输入框每敲一个字都会触发监听，而 setState 会把整页消息列表重建一遍。
  /// 只在「结果集真的变了」时才 setState，普通打字就完全不重建。
  String _commandMenuKey = '';

  /// 已经朗读过的最后一条助手消息 id。
  ///
  /// 用它避免「每次 setState 都重念一遍」，同时保证打开旧对话时
  /// 不会把历史消息全念出来（initState 里先对齐到当前最后一条）。
  String? _lastSpokenId;

  bool _generatingImage = false;

  /// 还没发出去的附件（图片 / 文档）。
  ///
  /// 选完文件先挂在这里显示成 chip，用户确认后再跟着文字一起发。
  /// 直接选完就发会让「选错一张图」变成一条撤不回的消息。
  final List<AttachmentDraft> _pendingAttachments = <AttachmentDraft>[];

  /// 当前对话角色头像的字节。
  ///
  /// 消息气泡上每条都要显示头像，如果每条都让 `CharacterAvatar` 自己去
  /// 读一次盘，快速滚动时会闪一片转圈、也会重复读同一个文件。这里在进页面
  /// 时读一次，所有气泡共用同一份字节。
  Uint8List? _charAvatarBytes;

  @override
  void initState() {
    super.initState();
    runtime = ChatRuntime(
      appState: widget.appState,
      chat: widget.chat,
      plugins: PluginManagerRegistry.instance.manager,
    );
    runtime.addListener(_onRuntimeChanged);
    _input.addListener(_onInputChanged);
    _lastMessageCount = widget.chat.messages.length;
    _lastSpokenId = _lastAssistantMessageId();
    _loadCharacterAvatar();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom(animate: false));
  }

  Future<void> _loadCharacterAvatar() async {
    // 群聊里每条消息的发言者都不同，共用一张头像会张冠李戴，
    // 那种情况直接用名字首字。
    if (runtime.chat.groupId != null) return;
    try {
      final bytes =
          await widget.appState.characters.readAvatar(runtime.chat.characterId);
      if (!mounted) return;
      setState(() => _charAvatarBytes = bytes);
    } catch (_) {
      // 读不到就走首字母，不必打扰用户
    }
  }

  /// 这条消息用哪个头像。
  Widget _avatarFor(ChatMessage msg) {
    if (msg.isUser) {
      return PersonaAvatar(
        name: msg.name.isNotEmpty ? msg.name : runtime.userName,
        size: 32,
      );
    }
    if (runtime.chat.groupId != null) {
      return PersonaAvatar(
        name: msg.name.isNotEmpty ? msg.name : runtime.charName,
        size: 32,
        color: SoulForgeTheme.ember,
      );
    }
    return CharacterAvatar(
      bytes: _charAvatarBytes,
      name: msg.name.isNotEmpty ? msg.name : runtime.charName,
      size: 32,
    );
  }

  /// 生成中那条「还在长」的气泡。
  ///
  /// 和 [MessageBubble] 长得一样，但不挂操作行（这时候点「编辑」没意义），
  /// 而且正文走 [MessageMarkdown] 的流式分支：先按纯文本显示，
  /// 定稿后才解析 Markdown——否则 `**` 这种半截标记会一闪一闪。
  Widget _streamingBubble(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 3, 12, 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 34,
            child: Align(
              alignment: Alignment.topCenter,
              child: CharacterAvatar(
                bytes: _charAvatarBytes,
                name: runtime.charName,
                size: 32,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: (MediaQuery.sizeOf(context).width * 0.78).clamp(200.0, 620.0),
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: SoulForgeTheme.coalLight,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(4),
                    topRight: Radius.circular(14),
                    bottomLeft: Radius.circular(14),
                    bottomRight: Radius.circular(14),
                  ),
                  border: Border.all(
                      color: SoulForgeTheme.ember.withValues(alpha: 0.18)),
                ),
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: text.isEmpty
                    ? const SizedBox(
                        width: 40,
                        height: 14,
                        child: LinearProgressIndicator(minHeight: 2),
                      )
                    : MessageMarkdown(text: text, isStreaming: true),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    runtime.removeListener(_onRuntimeChanged);
    runtime.persistRuntime();
    runtime.dispose();
    // 离开对话时停止朗读，避免声音跟着用户跑到别的页面
    SpeechServiceRegistry.instance.service.stop();
    _input.removeListener(_onInputChanged);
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
              revision: widget.appState.avatarRevisionOf(runtime.chat.characterId),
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
                      runtime.mode.label,
                      '${runtime.chat.messages.length} 条',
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
              const PopupMenuItem(value: 'mode', child: Text('切换对话 / 聊天模式')),
              PopupMenuItem(
                value: 'split',
                child: Row(
                  children: <Widget>[
                    Icon(
                      runtime.splitReplies
                          ? Icons.check_box_outlined
                          : Icons.check_box_outline_blank,
                      size: 16,
                      color: runtime.splitReplies
                          ? SoulForgeTheme.ember
                          : SoulForgeTheme.ash,
                    ),
                    const SizedBox(width: 8),
                    const Text('分条发送'),
                  ],
                ),
              ),
              const PopupMenuItem(value: 'compress', child: Text('压缩上下文')),
              const PopupMenuItem(value: 'logs', child: Text('运行日志')),
              const PopupMenuDivider(),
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
          if (runtime.error != null)
            _ErrorBanner(
              message: runtime.error!,
              code: runtime.errorCode,
              hint: runtime.errorHint,
              detail: runtime.errorDetail,
              onOpenLogs: _openLogs,
              onDismiss: () {
                setState(() {
                  runtime.error = null;
                  runtime.errorCode = null;
                  runtime.errorHint = null;
                  runtime.errorDetail = null;
                });
              },
            ),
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
                  // 流式占位：一边生成一边按分隔符切成多个气泡，
                  // 让「连发几条」的感觉在打字过程中就出来。
                  //
                  // 必须先剥掉工具块再拆气泡：模型调工具时吐的是
                  // `<tool name="web_search">{"query": ...}</tool>`，
                  // 解析要等流结束才做。不剥的话这段 JSON 会在气泡里
                  // 一闪而过——用户会以为 AI 把内部指令说出去了。
                  final streamText =
                      stripToolBlocksForDisplay(runtime.streamingText ?? '');
                  final parts = splitChatParts(streamText);
                  if (parts.isEmpty) return _streamingBubble('');
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      for (var i = 0; i < parts.length; i++)
                        _streamingBubble(parts[i]),
                    ],
                  );
                }
                final msg = runtime.chat.messages[index];
                final prev = index > 0 ? runtime.chat.messages[index - 1] : null;
                final showName = prev == null || prev.role != msg.role || prev.name != msg.name;

                // 一次调用、分几条发：存储上还是一条消息，展示时拆成几个气泡。
                // 只对角色/系统以外（即 AI）的回复拆——用户自己打的分隔符
                // 是他想发的字面内容，不该被拆开。
                final parts = (!msg.isUser && runtime.splitReplies)
                    ? splitChatParts(msg.content)
                    : const <String>[];

                if (parts.length > 1) {
                  return Column(
                    crossAxisAlignment:
                        msg.isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                    children: <Widget>[
                      for (var i = 0; i < parts.length; i++)
                        MessageBubble(
                          message: msg,
                          runtime: runtime,
                          isStreaming: false,
                          // 名字只标在第一条上，后面几条只留时间
                          showName: i == 0 && showName,
                          avatar: _avatarFor(msg),
                          displayContent: parts[i],
                          // 附件只画在第一条，操作行只挂在最后一条
                          showAttachments: i == 0,
                          showActions: i == parts.length - 1,
                          onEdit: () => _editMessage(msg),
                          onDelete: () => runtime.deleteMessage(msg.id),
                          onBranch: () => _branchFrom(msg),
                          onToggleHidden: () => runtime.toggleMessageHidden(msg.id),
                          onRegenerate: () => runtime.regenerate(),
                          onNewSwipe: () => runtime.swipeGenerate(),
                          onNextSwipe: () => runtime.nextSwipe(msg.id),
                          onPrevSwipe: () => runtime.prevSwipe(msg.id),
                          onUndoCompress: () => _undoCompression(msg.id),
                        ),
                    ],
                  );
                }

                return MessageBubble(
                  message: msg,
                  runtime: runtime,
                  isStreaming: false,
                  showName: showName,
                  avatar: _avatarFor(msg),
                  onEdit: () => _editMessage(msg),
                  onDelete: () => runtime.deleteMessage(msg.id),
                  onBranch: () => _branchFrom(msg),
                  onToggleHidden: () => runtime.toggleMessageHidden(msg.id),
                  onRegenerate: () => runtime.regenerate(),
                  onNewSwipe: () => runtime.swipeGenerate(),
                  onNextSwipe: () => runtime.nextSwipe(msg.id),
                  onPrevSwipe: () => runtime.prevSwipe(msg.id),
                  onUndoCompress: () => _undoCompression(msg.id),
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
    if (!desktop) return base;
    // 提示跟着设置走：关掉「回车发送」之后还写 Enter 会让人以为坏了。
    final sendKey =
        widget.appState.settings.sendOnEnter ? 'Enter 发送' : 'Ctrl+Enter 发送';
    return '$base（$sendKey，Shift+Enter 换行）';
  }

  /// 待发送附件横条。
  ///
  /// 图片给缩略图，文档给图标 + 文件名：一张图看不出是「猫」还是「账单」，
  /// 但一个文件名能。
  Widget _buildPendingStrip() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        height: 62,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: _pendingAttachments.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final a = _pendingAttachments[index];
            return Stack(
              children: <Widget>[
                Container(
                  width: 62,
                  height: 62,
                  decoration: BoxDecoration(
                    color: SoulForgeTheme.coalLighter,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: SoulForgeTheme.ember.withValues(alpha: 0.3)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: a.isImage && a.bytes != null
                      ? Image.memory(a.bytes!, fit: BoxFit.cover)
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            const Icon(Icons.description_outlined,
                                size: 20, color: SoulForgeTheme.ember),
                            const SizedBox(height: 4),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: Text(
                                a.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 9, color: SoulForgeTheme.ash),
                              ),
                            ),
                          ],
                        ),
                ),
                Positioned(
                  top: 2,
                  right: 2,
                  child: GestureDetector(
                    onTap: () => setState(() => _pendingAttachments.removeAt(index)),
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: const BoxDecoration(
                        color: Color(0xCC000000),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.close, size: 12, color: Colors.white),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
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
          if (_commandMatches.isNotEmpty)
            SlashCommandMenu(
              items: _commandMatches,
              highlight: _commandHighlight,
              onPick: _pickCommand,
            ),
          if (_pendingAttachments.isNotEmpty) _buildPendingStrip(),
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
              PopupMenuButton<String>(
                tooltip: '附件 / 表情',
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.add_circle_outline,
                  size: 20,
                  color: _pendingAttachments.isEmpty
                      ? SoulForgeTheme.ash
                      : SoulForgeTheme.ember,
                ),
                onSelected: (value) {
                  switch (value) {
                    case 'image':
                      _pickImages();
                      break;
                    case 'doc':
                      _pickDocuments();
                      break;
                    case 'sticker':
                      _openStickerPanel();
                      break;
                  }
                },
                itemBuilder: (ctx) => const <PopupMenuEntry<String>>[
                  PopupMenuItem(value: 'image', child: Text('发送图片')),
                  PopupMenuItem(value: 'doc', child: Text('发送文档')),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 'sticker', child: Text('表情包')),
                ],
              ),
              Expanded(
                child: Shortcuts(
                  // 菜单开着的时候才接管 Tab / Esc，否则 Tab 还是正常的
                  // 焦点切换（桌面端要靠它跳到发送按钮）。
                  shortcuts: <ShortcutActivator, Intent>{
                    const SingleActivator(LogicalKeyboardKey.enter, control: true):
                        const _SendIntent(),
                    // 回车发送：设置里关掉就不注册，Enter 交回给 TextField
                    // 自己换行。Shift+Enter 不在名单里，任何时候都是换行。
                    if (widget.appState.settings.sendOnEnter)
                      ...<ShortcutActivator, Intent>{
                        const SingleActivator(LogicalKeyboardKey.enter):
                            const _SendIntent(),
                        const SingleActivator(LogicalKeyboardKey.numpadEnter):
                            const _SendIntent(),
                      },
                    if (_commandMatches.isNotEmpty) ...<ShortcutActivator, Intent>{
                      const SingleActivator(LogicalKeyboardKey.tab):
                          const _CompleteCommandIntent(),
                      const SingleActivator(LogicalKeyboardKey.escape):
                          const _DismissCommandIntent(),
                    },
                  },
                  child: Actions(
                    actions: <Type, Action<Intent>>{
                      _SendIntent: CallbackAction<_SendIntent>(
                        onInvoke: (_) {
                          _handleSendIntent();
                          return null;
                        },
                      ),
                      _CompleteCommandIntent:
                          CallbackAction<_CompleteCommandIntent>(
                        onInvoke: (_) {
                          if (_commandMatches.isEmpty) return null;
                          final index =
                              _commandHighlight.clamp(0, _commandMatches.length - 1);
                          _pickCommand(_commandMatches[index]);
                          return null;
                        },
                      ),
                      _DismissCommandIntent:
                          CallbackAction<_DismissCommandIntent>(
                        onInvoke: (_) {
                          _dismissCommandMenu();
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
          // 用 Wrap 而不是 Row：手机上这一排按钮（模式、重新生成、替我说话、
          // 继续、压缩）加起来已经超过 360dp，Row 会直接黄条溢出。
          Wrap(
            spacing: 2,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              _ModeChip(
                mode: runtime.mode,
                onTap: runtime.isGenerating
                    ? null
                    : () => _toggleMode(runtime.mode == ChatMode.chat
                        ? ChatMode.roleplay
                        : ChatMode.chat),
              ),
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
              _MiniAction(
                icon: Icons.compress,
                label: '压缩上下文',
                onTap: runtime.isGenerating || runtime.isCompressing
                    ? null
                    : _compressContext,
              ),
              if (runtime.compressedMessageCount > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    '已折叠 ${runtime.compressedMessageCount} 条',
                    style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                  ),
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

  // ---------- 斜杠命令补全 ----------

  /// 内置命令 + 当前已启用插件的命令。
  ///
  /// 每次都现取：插件可能在别处刚被启用或卸载，缓存下来会显示过期的命令。
  List<SlashCommandSpec> _allSlashCommands() {
    final plugins = PluginManagerRegistry.instance.manager?.allCommands ??
        const <PluginCommandEntry>[];
    return buildSlashCommandSpecs(plugins);
  }

  /// 输入变化时刷新补全菜单。
  void _onInputChanged() {
    final selection = _input.selection;
    final caret = selection.isValid ? selection.baseOffset : _input.text.length;
    final query = parseSlashQuery(_input.text, caret: caret);
    final matches = query == null
        ? const <SlashCommandSpec>[]
        : filterSlashCommands(_allSlashCommands(), query.term);

    final key = matches.map((e) => e.name).join('|');
    if (key == _commandMenuKey) return;
    _commandMenuKey = key;
    setState(() {
      _commandMatches = matches;
      _commandHighlight = 0;
    });
  }

  /// 把选中的命令填进输入框，光标停在参数位置。
  ///
  /// 不直接发送：`/sys`、`/img` 这类带参数的命令还要用户接着写。
  void _pickCommand(SlashCommandSpec spec) {
    final selection = _input.selection;
    final caret = selection.isValid ? selection.baseOffset : _input.text.length;
    final query = parseSlashQuery(_input.text, caret: caret);
    final start = query?.start ?? 0;
    final end = query?.end ?? _input.text.length;
    final insert = '${spec.name} ';
    final next = _input.text.replaceRange(start, end, insert);
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
    _inputFocus.requestFocus();
  }

  /// 临时收起菜单（Esc）。下次输入变化会重新判断，不必记「已忽略」。
  void _dismissCommandMenu() {
    if (_commandMatches.isEmpty) return;
    _commandMenuKey = '';
    setState(() {
      _commandMatches = const <SlashCommandSpec>[];
      _commandHighlight = 0;
    });
  }

  // ---------- 发送 ----------

  /// 回车 / Ctrl+Enter 的统一入口。
  ///
  /// 补全菜单开着时先补全（除非命令名已经打全了），否则直接发送。
  /// 这样 `/he` + 回车 变成 `/help `，而 `/stop` + 回车 一次就执行——
  /// 打全了还要按两次回车，是这类菜单最容易招人烦的地方。
  void _handleSendIntent() {
    if (_commandMatches.isNotEmpty) {
      final selection = _input.selection;
      final caret = selection.isValid ? selection.baseOffset : _input.text.length;
      final typed = parseSlashQuery(_input.text, caret: caret)?.term ?? '';
      final alreadyTyped = _commandMatches.any(
        (spec) => spec.bareName.toLowerCase() == typed,
      );
      if (!alreadyTyped) {
        final index = _commandHighlight.clamp(0, _commandMatches.length - 1);
        _pickCommand(_commandMatches[index]);
        return;
      }
    }
    _send();
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty && _pendingAttachments.isEmpty) return;
    if (runtime.isGenerating) return;

    if (text.startsWith('/') && _pendingAttachments.isEmpty) {
      _input.clear();
      await _handleSlashCommand(text);
      return;
    }

    final attachments = List<AttachmentDraft>.from(_pendingAttachments);
    _input.clear();
    setState(_pendingAttachments.clear);
    await runtime.sendMessage(text, attachments: attachments);
    if (mounted) _inputFocus.requestFocus();
  }

  // ---------- 附件 ----------

  /// 选图片（可多选）。
  Future<void> _pickImages() async {
    final messenger = ScaffoldMessenger.of(context);
    final files = await pickFileBytesList(
      extensions: <String>['png', 'jpg', 'jpeg', 'webp', 'gif'],
    );
    if (files.isEmpty) {
      final reason = lastFilePickerError;
      if (reason != null) {
        showSnackOn(messenger, '选图片失败：$reason', error: true);
      }
      return;
    }
    final connection = widget.appState.activeConnection;
    if (connection != null && !connection.supportsVision) {
      showSnackOn(
        messenger,
        '当前连接没标注「支持图片输入」，如果模型报错，去 API 连接里勾上它',
      );
    }
    if (!mounted) return;
    setState(() {
      for (final f in files) {
        _pendingAttachments.add(AttachmentDraft(
          kind: AttachmentKind.image,
          name: f.name,
          bytes: f.bytes,
          mimeType: PromptImage.sniffMime(f.bytes),
          size: f.bytes.length,
        ));
      }
    });
  }

  /// 选文档并抽取正文。
  Future<void> _pickDocuments() async {
    // 先抓住 messenger：选完文件之后 context 可能已经不可用了
    final messenger = ScaffoldMessenger.of(context);
    final files = await pickFileBytesList(
      extensions: DocumentExtractor.supportedExtensions,
    );
    if (files.isEmpty) {
      final reason = lastFilePickerError;
      if (reason != null) {
        showSnackOn(messenger, '选文件失败：$reason', error: true);
      }
      return;
    }

    final drafts = <AttachmentDraft>[];
    final failures = <String>[];
    for (final f in files) {
      final result = await DocumentExtractor.extract(f.name, f.bytes);
      if (!result.ok) {
        failures.add('${f.name}：${result.error}');
        continue;
      }
      drafts.add(AttachmentDraft(
        kind: AttachmentKind.document,
        name: f.name,
        text: result.text,
        size: f.bytes.length,
        mimeType: 'text/plain',
      ));
    }
    if (!mounted) return;
    setState(() => _pendingAttachments.addAll(drafts));
    if (failures.isNotEmpty) {
      showSnackOn(messenger, failures.join('\n'), error: true);
    }
  }

  /// 打开表情面板。
  Future<void> _openStickerPanel() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: SoulForgeTheme.coalLight,
      builder: (_) => StickerPanel(
        runtime: runtime,
        onSend: (path) async {
          await runtime.sendSticker(path);
          if (mounted) Navigator.of(context).pop();
        },
      ),
    );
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
      case '/compress':
        await _compressContext();
        break;
      case '/split':
        await runtime.setSplitReplies(!runtime.splitReplies);
        if (mounted) {
          setState(() {});
          showSnack(
            context,
            runtime.splitReplies ? '已开启分条发送' : '已关闭分条发送（合成一条显示）',
          );
        }
        break;
      case '/chat':
        await _toggleMode(ChatMode.chat);
        break;
      case '/roleplay':
        await _toggleMode(ChatMode.roleplay);
        break;
      case '/logs':
        await _openLogs();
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
                // 和补全菜单共用同一份清单，避免两处文案/命令名对不上
                for (final spec in builtinSlashCommands())
                  _HelpRow(spec.usage, spec.description),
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
            // 分条发送是「展示层拆分」，原文里带着分隔符。不解释一句，
            // 用户会以为这是乱码，删掉它——然后就变回一个大气泡了。
            decoration: InputDecoration(
              helperText: hasChatSplitMark(msg.content)
                  ? '<|split|> 是分条标记，界面会把它当「下一条消息」；删掉就合成一条。'
                  : null,
              helperStyle: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
            ),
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

  Future<void> _openLogs() => showLogPanel(context);

  /// 切换对话模式并给一条反馈。
  ///
  /// 模式是「这一整段对话怎么说话」，不是单条消息的开关，所以切换后
  /// 必须落盘（[ChatRuntime.setMode] 已经做了），下次进来还是这个模式。
  Future<void> _toggleMode(ChatMode next) async {
    await runtime.setMode(next);
    if (!mounted) return;
    showSnack(
      context,
      next == ChatMode.chat
          ? '已切到聊天模式：回复会很短，像发消息'
          : '已切到对话模式：可以写长段落和动作描写',
    );
  }

  /// 手动压缩上下文。
  ///
  /// 会真的调一次模型（要花钱），所以先弹对话框说清楚「保留几条」，
  /// 用户点确认才跑。跑完原文只是被折叠，随时能撤销。
  Future<void> _compressContext() async {
    final total = runtime.chat.messages.where((m) => !m.hidden).length;
    var keepRecent = 8;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setInner) {
          final compressible = total - keepRecent;
          final tooFew = compressible < 4;
          return AlertDialog(
            title: const Text('压缩上下文'),
            content: SizedBox(
              width: dialogWidth(context, 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    '把较早的消息交给模型总结成一段「前情摘要」，原文会被折叠起来'
                    '（不再进提示词，但对话里还能翻到）。压缩是有损的，'
                    '效果不满意可以随时撤销。',
                    style: TextStyle(fontSize: 12, height: 1.55),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: <Widget>[
                      const Text('保留最近', style: TextStyle(fontSize: 12)),
                      const SizedBox(width: 10),
                      DropdownButton<int>(
                        value: keepRecent,
                        isDense: true,
                        items: const <DropdownMenuItem<int>>[
                          DropdownMenuItem(value: 4, child: Text('4 条')),
                          DropdownMenuItem(value: 6, child: Text('6 条')),
                          DropdownMenuItem(value: 8, child: Text('8 条')),
                          DropdownMenuItem(value: 12, child: Text('12 条')),
                          DropdownMenuItem(value: 16, child: Text('16 条')),
                          DropdownMenuItem(value: 24, child: Text('24 条')),
                        ],
                        onChanged: (v) => setInner(() => keepRecent = v ?? 8),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '原文',
                        style: TextStyle(
                          fontSize: 12,
                          color: SoulForgeTheme.ash.withValues(alpha: 0.9),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tooFew
                        ? '当前只有 $total 条可见消息，按这个保留数没有足够内容可压'
                            '（至少需要 ${keepRecent + 4} 条）。'
                        : '将压缩 $compressible 条，保留最近 $keepRecent 条原文。'
                            '当前上下文约 ${runtime.estimateContextTokens()} token。',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.5,
                      color: tooFew ? SoulForgeTheme.blood : SoulForgeTheme.ash,
                    ),
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              ElevatedButton(
                onPressed: tooFew ? null : () => Navigator.pop(ctx, true),
                child: const Text('开始压缩'),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed != true || !mounted) return;

    showSnack(context, '正在压缩，需要调一次模型…');
    final result = await runtime.compressContext(keepRecent: keepRecent);
    if (!mounted) return;
    if (result.ok) {
      showSnack(
        context,
        '压缩完成：${result.compressedCount} 条 → 摘要，'
        '约省下 ${result.savedTokens} token',
      );
    } else {
      showSnack(context, result.error, error: true);
    }
  }

  Future<void> _undoCompression(String summaryId) async {
    final restored = await runtime.undoCompression(summaryId);
    if (!mounted) return;
    showSnack(
      context,
      restored > 0 ? '已撤销压缩，恢复 $restored 条消息' : '没找到对应的压缩记录',
      error: restored == 0,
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
      case 'mode':
        await _toggleMode(runtime.mode == ChatMode.chat
            ? ChatMode.roleplay
            : ChatMode.chat);
        break;
      case 'split':
        await runtime.setSplitReplies(!runtime.splitReplies);
        if (mounted) setState(() {});
        break;
      case 'compress':
        await _compressContext();
        break;
      case 'logs':
        await _openLogs();
        break;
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

/// Tab：把高亮的命令填进输入框。
class _CompleteCommandIntent extends Intent {
  const _CompleteCommandIntent();
}

/// Esc：收起补全菜单。
class _DismissCommandIntent extends Intent {
  const _DismissCommandIntent();
}

/// 对话 / 聊天 模式开关。
///
/// 做成一个小胶囊而不是菜单项：这是「这一段对话怎么说」的开关，
/// 用户会经常来回切，藏进「更多」里没人找得到。
class _ModeChip extends StatelessWidget {
  const _ModeChip({required this.mode, this.onTap});

  final ChatMode mode;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isChat = mode == ChatMode.chat;
    final color = isChat ? SoulForgeTheme.mint : SoulForgeTheme.ember;
    final enabled = onTap != null;

    return Tooltip(
      message: '${mode.label}：${mode.hint}\n点击切换到'
          '${isChat ? ChatMode.roleplay.label : ChatMode.chat.label}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          margin: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: enabled ? 0.14 : 0.06),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: enabled ? 0.45 : 0.2)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                isChat ? Icons.chat_bubble_outline : Icons.menu_book_outlined,
                size: 13,
                color: color.withValues(alpha: enabled ? 1 : 0.5),
              ),
              const SizedBox(width: 4),
              Text(
                mode.label,
                style: TextStyle(
                  fontSize: 11,
                  color: color.withValues(alpha: enabled ? 1 : 0.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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

/// 顶部错误条。
///
/// 以前这里直接显示 `runtime.error`，而它是 `e.toString()`——
/// 用户看到的是 `BackendException [401]: {"error":{"message":"invalid api key"}}`，
/// 既不知道哪里错了，也不知道该去改什么。现在文案由 [describeApiError]
/// 统一翻译成人话并在末尾缀上 HTTP 码，这里只负责排版：
/// 一句话 + 一句建议，原始响应体收进「详情」里，需要时再展开。
class _ErrorBanner extends StatefulWidget {
  const _ErrorBanner({
    required this.message,
    required this.onDismiss,
    this.code,
    this.hint,
    this.detail,
    this.onOpenLogs,
  });

  final String message;
  final String? code;
  final String? hint;
  final String? detail;
  final VoidCallback onDismiss;
  final VoidCallback? onOpenLogs;

  @override
  State<_ErrorBanner> createState() => _ErrorBannerState();
}

class _ErrorBannerState extends State<_ErrorBanner> {
  bool _showDetail = false;

  @override
  Widget build(BuildContext context) {
    final detail = widget.detail?.trim() ?? '';
    return Container(
      width: double.infinity,
      color: SoulForgeTheme.blood.withValues(alpha: 0.16),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.error_outline, size: 16, color: SoulForgeTheme.blood),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  widget.message,
                  style: const TextStyle(fontSize: 12, color: Color(0xFFFFC9C9), height: 1.4),
                ),
                if (widget.hint != null && widget.hint!.trim().isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    widget.hint!,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.4,
                      color: const Color(0xFFFFC9C9).withValues(alpha: 0.72),
                    ),
                  ),
                ],
                if (detail.isNotEmpty || widget.onOpenLogs != null) ...<Widget>[
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      if (detail.isNotEmpty)
                        _BannerLink(
                          label: _showDetail ? '收起详情' : '详情',
                          onTap: () => setState(() => _showDetail = !_showDetail),
                        ),
                      if (detail.isNotEmpty && widget.onOpenLogs != null)
                        const SizedBox(width: 14),
                      if (widget.onOpenLogs != null)
                        _BannerLink(label: '查看日志', onTap: widget.onOpenLogs!),
                    ],
                  ),
                  if (_showDetail && detail.isNotEmpty)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: 6),
                      padding: const EdgeInsets.all(8),
                      constraints: const BoxConstraints(maxHeight: 160),
                      decoration: BoxDecoration(
                        color: SoulForgeTheme.coal,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: SoulForgeTheme.blood.withValues(alpha: 0.35)),
                      ),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          detail,
                          style: const TextStyle(
                            fontSize: 10.5,
                            height: 1.45,
                            fontFamily: 'Consolas',
                            color: SoulForgeTheme.ash,
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 16),
            onPressed: widget.onDismiss,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
        ],
      ),
    );
  }
}

class _BannerLink extends StatelessWidget {
  const _BannerLink({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            color: SoulForgeTheme.ember,
            decoration: TextDecoration.underline,
          ),
        ),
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
