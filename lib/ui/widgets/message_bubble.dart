import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/io/app_paths.dart';
import '../../core/media/media_config.dart';
import '../../core/media/speech_service.dart';
import '../../core/models/chat.dart';
import '../../state/chat_runtime.dart';
import '../theme.dart';

/// 单条消息气泡。
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.runtime,
    required this.isStreaming,
    required this.showName,
    this.onEdit,
    this.onDelete,
    this.onBranch,
    this.onToggleHidden,
    this.onRegenerate,
    this.onNewSwipe,
    this.onNextSwipe,
    this.onPrevSwipe,
  });

  final ChatMessage message;
  final ChatRuntime runtime;
  final bool isStreaming;
  final bool showName;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onBranch;
  final VoidCallback? onToggleHidden;
  final VoidCallback? onRegenerate;
  final VoidCallback? onNewSwipe;
  final VoidCallback? onNextSwipe;
  final VoidCallback? onPrevSwipe;

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;
    final isSystem = message.isSystem;

    // 工具调用/结果：单独一种卡片，不是普通系统消息，也不是聊天气泡
    final toolKind = (message.extra['tool'] ?? '').toString();
    if (toolKind.isNotEmpty) {
      return ToolMessageCard(
        message: message,
        kind: toolKind,
        toolName: (message.extra['toolName'] ?? '').toString(),
        ok: message.extra['ok'] != false,
      );
    }

    if (isSystem) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
        child: Row(
          children: <Widget>[
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                message.content,
                style: const TextStyle(
                  fontSize: 11,
                  color: SoulForgeTheme.ash,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
            const Expanded(child: Divider()),
          ],
        ),
      );
    }

    final accent = isUser ? SoulForgeTheme.soul : SoulForgeTheme.ember;
    final bg = isUser
        ? SoulForgeTheme.soul.withValues(alpha: 0.13)
        : SoulForgeTheme.coalLight;

    final imagePath = (message.extra['imagePath'] ?? '').toString();
    final hasImage = imagePath.trim().isNotEmpty;

    return Padding(
      padding: EdgeInsets.fromLTRB(isUser ? 56 : 12, 4, isUser ? 12 : 56, 4),
      child: Column(
        crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: <Widget>[
          if (showName)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    message.name.isNotEmpty
                        ? message.name
                        : (isUser ? runtime.userName : runtime.charName),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: accent.withValues(alpha: 0.85),
                    ),
                  ),
                  if (message.hidden) ...<Widget>[
                    const SizedBox(width: 6),
                    const Icon(Icons.visibility_off_outlined, size: 11, color: SoulForgeTheme.ash),
                  ],
                  if (message.isEdited) ...<Widget>[
                    const SizedBox(width: 6),
                    const Text('已编辑',
                        style: TextStyle(fontSize: 10, color: SoulForgeTheme.ash)),
                  ],
                ],
              ),
            ),
          Container(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(14),
                topRight: const Radius.circular(14),
                bottomLeft: Radius.circular(isUser ? 14 : 4),
                bottomRight: Radius.circular(isUser ? 4 : 14),
              ),
              border: Border.all(
                color: message.hidden
                    ? const Color(0xFF2A3040)
                    : accent.withValues(alpha: isUser ? 0.28 : 0.18),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Opacity(
              opacity: message.hidden ? 0.5 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (hasImage) ...<Widget>[
                    _MessageImage(path: imagePath),
                    if (message.content.trim().isNotEmpty) const SizedBox(height: 8),
                  ],
                  if (message.content.trim().isNotEmpty || !hasImage)
                    _MessageContent(content: message.content, isStreaming: isStreaming),
                ],
              ),
            ),
          ),
          const SizedBox(height: 2),
          _MessageActions(
            message: message,
            isStreaming: isStreaming,
            isUser: isUser,
            onSpeak: isUser || message.content.trim().isEmpty
                ? null
                : () => _speak(context),
            onEdit: onEdit,
            onDelete: onDelete,
            onBranch: onBranch,
            onToggleHidden: onToggleHidden,
            onRegenerate: onRegenerate,
            onNewSwipe: onNewSwipe,
            onNextSwipe: onNextSwipe,
            onPrevSwipe: onPrevSwipe,
          ),
        ],
      ),
    );
  }

  /// 朗读这条消息。
  void _speak(BuildContext context) {
    final service = SpeechServiceRegistry.instance.service;
    final config = ttsConfigFromSettings(runtime.appState.settings);
    service
        .speak(
          message.content,
          voiceId: config.voice,
          characterId: runtime.chat.characterId,
        )
        .then((result) {
      if (result.ok || !context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('朗读失败：${_speechErrorText(result.reason)}'),
        duration: const Duration(seconds: 4),
      ));
    });
  }

  String _speechErrorText(String reason) {
    switch (reason) {
      case 'no_tts_configured':
        return '还没配置 TTS 引擎（设置 → 语音输出）';
      case 'empty_text':
        return '没有可朗读的文本';
      default:
        return reason;
    }
  }
}

/// 消息里的图片。
///
/// 用 StatefulWidget 而不是直接在 build 里开 FutureBuilder：
/// Future 只建一次，滚动列表重建时不会反复读盘导致闪烁。
class _MessageImage extends StatefulWidget {
  const _MessageImage({required this.path});

  final String path;

  @override
  State<_MessageImage> createState() => _MessageImageState();
}

class _MessageImageState extends State<_MessageImage> {
  late final Future<Uint8List?> _future = _load();

  /// 读盘失败（文件丢了、AppPaths 未初始化）时返回 null，
  /// 交给 build 渲染「图片已丢失」，而不是把异常抛到 build 里炸掉整页。
  Future<Uint8List?> _load() async {
    try {
      return await JsonStore.readBytes(widget.path);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox(
            width: 180,
            height: 180,
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: SoulForgeTheme.ember),
              ),
            ),
          );
        }
        final bytes = snapshot.data;
        if (bytes == null || bytes.isEmpty) {
          return Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: SoulForgeTheme.coalLighter,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '图片已丢失：${widget.path}',
              style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
            ),
          );
        }
        return GestureDetector(
          onTap: () => _openFullScreen(context, bytes),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320, maxHeight: 320),
              child: Image.memory(bytes, fit: BoxFit.contain),
            ),
          ),
        );
      },
    );
  }

  void _openFullScreen(BuildContext context, Uint8List bytes) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(24),
        child: GestureDetector(
          onTap: () => Navigator.pop(ctx),
          child: InteractiveViewer(
            maxScale: 4,
            child: Image.memory(bytes, fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }
}

class _MessageContent extends StatelessWidget {
  const _MessageContent({required this.content, required this.isStreaming});

  final String content;
  final bool isStreaming;

  @override
  Widget build(BuildContext context) {
    if (content.isEmpty && isStreaming) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 6),
        child: SizedBox(
          width: 40,
          height: 14,
          child: _TypingIndicator(),
        ),
      );
    }

    return SelectableText(
      content,
      style: const TextStyle(fontSize: 14, height: 1.6),
    );
  }
}

class _TypingIndicator extends StatefulWidget {
  const _TypingIndicator();

  @override
  State<_TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<_TypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List<Widget>.generate(3, (i) {
            final phase = (_controller.value * 3 - i).clamp(0.0, 1.0);
            final scale = 0.6 + 0.4 * (phase < 0.5 ? phase * 2 : (1 - phase) * 2);
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Transform.scale(
                scale: scale,
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: SoulForgeTheme.ember,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            );
          }),
        );
      },
    );
  }
}

class _MessageActions extends StatelessWidget {
  const _MessageActions({
    required this.message,
    required this.isStreaming,
    required this.isUser,
    this.onSpeak,
    this.onEdit,
    this.onDelete,
    this.onBranch,
    this.onToggleHidden,
    this.onRegenerate,
    this.onNewSwipe,
    this.onNextSwipe,
    this.onPrevSwipe,
  });

  final ChatMessage message;
  final bool isStreaming;
  final bool isUser;
  final VoidCallback? onSpeak;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onBranch;
  final VoidCallback? onToggleHidden;
  final VoidCallback? onRegenerate;
  final VoidCallback? onNewSwipe;
  final VoidCallback? onNextSwipe;
  final VoidCallback? onPrevSwipe;

  @override
  Widget build(BuildContext context) {
    if (isStreaming) return const SizedBox(height: 4);

    final hasSwipes = message.hasMultipleSwipes;
    final narrow = MediaQuery.sizeOf(context).width < 520;

    void copy() {
      Clipboard.setData(ClipboardData(text: message.content));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已复制'), duration: Duration(seconds: 1)),
      );
    }

    // 次要动作。手机上一条消息最多能有八九个图标，24dp 的点击区挤成一排
    // 根本戳不准，所以窄屏折叠进「更多」菜单，宽屏照旧全部铺开。
    final secondary = <(IconData, String, VoidCallback?)>[
      if (onSpeak != null && SpeechServiceRegistry.instance.isAvailable)
        (Icons.volume_up_outlined, '朗读', onSpeak),
      if (onEdit != null) (Icons.edit_outlined, '编辑', onEdit),
      if (!isUser && onNewSwipe != null) (Icons.alt_route, '生成新候选', onNewSwipe),
      if (onBranch != null) (Icons.call_split, '从此处分叉', onBranch),
      if (onToggleHidden != null)
        (
          message.hidden ? Icons.visibility : Icons.visibility_off_outlined,
          message.hidden ? '取消隐藏' : '隐藏（不进提示词）',
          onToggleHidden,
        ),
      if (onDelete != null) (Icons.delete_outline, '删除', onDelete),
    ];

    return Opacity(
      opacity: 0.72,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (hasSwipes) ...<Widget>[
            _ActionIcon(Icons.chevron_left, '上一个候选', onPrevSwipe),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                '${message.swipeIndex + 1}/${message.swipes.length}',
                style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
              ),
            ),
            _ActionIcon(Icons.chevron_right, '下一个候选', onNextSwipe),
            const SizedBox(width: 4),
          ],
          _ActionIcon(Icons.copy, '复制', copy),
          if (!isUser && onRegenerate != null)
            _ActionIcon(Icons.refresh, '重新生成', onRegenerate),
          if (narrow)
            _OverflowActions(actions: secondary)
          else
            for (final a in secondary) _ActionIcon(a.$1, a.$2, a.$3),
        ],
      ),
    );
  }
}

/// 窄屏下的「更多操作」菜单。
class _OverflowActions extends StatelessWidget {
  const _OverflowActions({required this.actions});

  final List<(IconData, String, VoidCallback?)> actions;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    return PopupMenuButton<int>(
      tooltip: '更多操作',
      padding: EdgeInsets.zero,
      iconSize: 18,
      icon: const Icon(Icons.more_horiz, size: 18, color: SoulForgeTheme.ash),
      onSelected: (i) => actions[i].$3?.call(),
      itemBuilder: (context) => <PopupMenuEntry<int>>[
        for (var i = 0; i < actions.length; i++)
          PopupMenuItem<int>(
            value: i,
            child: Row(
              children: <Widget>[
                Icon(actions[i].$1, size: 18, color: SoulForgeTheme.ash),
                const SizedBox(width: 10),
                Text(actions[i].$2, style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
      ],
    );
  }
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon(this.icon, this.tooltip, this.onTap);

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          // 24dp 的点击区在手机上太难点中，放大到 32dp
          padding: const EdgeInsets.all(8),
          child: Icon(icon, size: 16, color: SoulForgeTheme.ash),
        ),
      ),
    );
  }
}

/// 工具调用 / 工具结果的卡片。
///
/// 为什么要单独一种样式：工具消息是 `MessageRole.system`，默认会被渲染成
/// 一条居中的斜体分割线。搜索结果动辄几百字，塞进分割线里既看不清，
/// 也会把聊天记录撑得没法读。所以这里做成可折叠的卡片：
/// 平时只占一行（告诉用户「AI 查了什么」），点开才展开完整内容。
class ToolMessageCard extends StatefulWidget {
  const ToolMessageCard({
    super.key,
    required this.message,
    required this.kind,
    this.toolName = '',
    this.ok = true,
  });

  final ChatMessage message;

  /// `call` 或 `result`。
  final String kind;
  final String toolName;
  final bool ok;

  @override
  State<ToolMessageCard> createState() => _ToolMessageCardState();
}

class _ToolMessageCardState extends State<ToolMessageCard> {
  bool _expanded = false;

  bool get _isCall => widget.kind == 'call';

  @override
  Widget build(BuildContext context) {
    final accent = _isCall
        ? SoulForgeTheme.soulSoft
        : (widget.ok ? SoulForgeTheme.mint : SoulForgeTheme.blood);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Container(
        decoration: BoxDecoration(
          color: SoulForgeTheme.coalLight.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: accent.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Row(
                  children: <Widget>[
                    Icon(
                      _isCall ? Icons.travel_explore : Icons.article_outlined,
                      size: 14,
                      color: accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _isCall
                            ? (widget.message.content.isEmpty
                                ? '调用工具 ${widget.toolName}'
                                : widget.message.content)
                            : '${widget.toolName} 返回结果',
                        maxLines: _expanded ? 3 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 16,
                      color: SoulForgeTheme.ash,
                    ),
                  ],
                ),
              ),
            ),
            if (_expanded)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: SelectableText(
                  widget.message.content,
                  style: const TextStyle(
                    fontSize: 11.5,
                    height: 1.55,
                    color: SoulForgeTheme.ash,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
