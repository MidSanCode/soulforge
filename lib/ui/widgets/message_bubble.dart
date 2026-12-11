import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/io/app_paths.dart';
import '../../core/media/media_config.dart';
import '../../core/media/speech_service.dart';
import '../../core/models/attachment.dart';
import '../../core/models/chat.dart';
import '../../state/chat_runtime.dart';
import '../theme.dart';
import 'markdown_text.dart';

/// 消息时间的显示文本。
///
/// 今天的消息只给 `HH:mm`，其余带日期——聊天工具里没人关心今天那条是
/// 几点几分，但隔了几天再翻就必须知道是哪天。
String formatMessageTime(int milliseconds, {DateTime? now}) {
  if (milliseconds <= 0) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  final ref = now ?? DateTime.now();
  final sameDay = time.year == ref.year && time.month == ref.month && time.day == ref.day;
  final hm = '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';
  if (sameDay) return hm;
  if (time.year == ref.year) {
    return '${time.month.toString().padLeft(2, '0')}-'
        '${time.day.toString().padLeft(2, '0')} $hm';
  }
  return '${time.year}-${time.month.toString().padLeft(2, '0')}-'
      '${time.day.toString().padLeft(2, '0')} $hm';
}

/// 单条消息气泡。
///
/// 布局按「聊天工具」来：左边（或右边）一个头像，头像旁边是「名字 · 时间」
/// 和气泡本体。原来只有居中的一坨文字，看不出谁说的、也不知道是什么时候说的。
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.runtime,
    required this.isStreaming,
    required this.showName,
    this.avatar,
    this.onEdit,
    this.onDelete,
    this.onBranch,
    this.onToggleHidden,
    this.onRegenerate,
    this.onNewSwipe,
    this.onNextSwipe,
    this.onPrevSwipe,
    this.onUndoCompress,
    this.displayContent,
    this.showActions = true,
    this.showAttachments = true,
  });

  final ChatMessage message;
  final ChatRuntime runtime;
  final bool isStreaming;
  final bool showName;

  /// 只渲染这段文字，而不是整条消息的正文。
  ///
  /// 「一次调用、分几条发」时，聊天页会把一条回复拆成好几个气泡，
  /// 每个气泡都复用这个组件（消息本身还是一整条，swipe / 删除 /
  /// 重新生成都还挂在它身上）。为 null 时用 [message] 自己的正文。
  final String? displayContent;

  /// 是否显示底部的操作行。分条时只有最后一个气泡显示，
  /// 否则一条回复下面会挂五六排「朗读 / 编辑 / 删除」。
  final bool showActions;

  /// 是否渲染附件（图片 / 表情 / 文档）。分条时只有第一个气泡渲染。
  final bool showAttachments;

  /// 头像。由聊天页传进来（它才知道这个 id 对应哪个角色/人格），
  /// 组件本身不去碰 AppState，方便在测试里单独渲染。
  final Widget? avatar;

  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onBranch;
  final VoidCallback? onToggleHidden;
  final VoidCallback? onRegenerate;
  final VoidCallback? onNewSwipe;
  final VoidCallback? onNextSwipe;
  final VoidCallback? onPrevSwipe;

  /// 撤销这次压缩（只对摘要消息有效）。
  final VoidCallback? onUndoCompress;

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

    // 压缩摘要：也是 system 消息，但绝不能用分割线渲染——
    // 摘要本身有几百字，塞进居中的斜体行里整页都会垮。
    if ((message.extra['kind'] ?? '').toString() == 'summary') {
      return SummaryMessageCard(message: message, onUndo: onUndoCompress);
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

    final imagePath = showAttachments
        ? (message.extra['imagePath'] ?? '').toString()
        : '';
    final hasImage = imagePath.trim().isNotEmpty;

    final attachments = showAttachments
        ? ChatAttachment.listFrom(message.extra['attachments'])
        : const <ChatAttachment>[];
    final imagePaths = attachments
        .where((a) => a.kind == AttachmentKind.image && a.path.isNotEmpty)
        .map((a) => a.path)
        .toList();
    final stickers = attachments
        .where((a) => a.kind == AttachmentKind.sticker && a.path.isNotEmpty)
        .toList();
    final docs = attachments.where((a) => a.isDocument).toList();
    final text = displayContent ?? message.content;
    final hasText = text.trim().isNotEmpty;

    // 纯表情：不套气泡。表情本身有底色，再包一层框就像贴了张邮票。
    final stickerOnly = stickers.isNotEmpty &&
        imagePaths.isEmpty &&
        docs.isEmpty &&
        !hasImage &&
        !hasText;

    final displayName = message.name.isNotEmpty
        ? message.name
        : (isUser ? runtime.userName : runtime.charName);
    final timeText = formatMessageTime(message.sendDate);

    // 气泡最大宽度：宽屏上不跟着窗口一起拉长，否则一行几百个字根本没法读。
    final maxBubbleWidth =
        (MediaQuery.sizeOf(context).width * 0.78).clamp(200.0, 620.0);

    final body = Column(
      crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // 名字 + 时间。时间每条都给：聊天工具里「这句话什么时候说的」
        // 是基本信息，不能只在分组第一条上出现。
        Padding(
          padding: EdgeInsets.only(
            left: isUser ? 0 : 4,
            right: isUser ? 4 : 0,
            bottom: 3,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (showName && displayName.trim().isNotEmpty) ...<Widget>[
                // 名字可能是「一个名字特别长的角色用来测试文字截断」这种，
                // 不给 Flexible + 省略号会在 320dp 上把这一行撑爆。
                Flexible(
                  child: Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: accent.withValues(alpha: 0.85),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              if (timeText.isNotEmpty)
                Text(
                  timeText,
                  style: TextStyle(
                    fontSize: 10,
                    color: SoulForgeTheme.ash.withValues(alpha: 0.75),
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
        if (stickerOnly)
          _MessageImage(path: stickers.first.path, maxSide: 132, radius: 8)
        else
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxBubbleWidth),
          child: Container(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(isUser ? 14 : 4),
                topRight: Radius.circular(isUser ? 4 : 14),
                bottomLeft: const Radius.circular(14),
                bottomRight: const Radius.circular(14),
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
                  // 表情 + 文字时，表情在气泡里排第一行（用户可能想「发个表情再说句话」）
                  for (final s in stickers) ...<Widget>[
                    _MessageImage(path: s.path, maxSide: 120, radius: 8),
                    const SizedBox(height: 6),
                  ],
                  if (hasImage) ...<Widget>[
                    _MessageImage(path: imagePath),
                    if (hasText) const SizedBox(height: 8),
                  ],
                  if (imagePaths.isNotEmpty) ...<Widget>[
                    _AttachmentGallery(paths: imagePaths),
                    if (hasText) const SizedBox(height: 8),
                  ],
                  for (final doc in docs) ...<Widget>[
                    _DocumentCard(attachment: doc),
                    const SizedBox(height: 6),
                  ],
                  if (hasText ||
                      (imagePaths.isEmpty &&
                          docs.isEmpty &&
                          stickers.isEmpty &&
                          !hasImage))
                    _MessageContent(
                      content: text,
                      isStreaming: isStreaming,
                    ),
                ],
              ),
            ),
          ),
        ),
        if (showActions) ...<Widget>[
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
      ],
    );

    // 头像跟着气泡走：用户在右、角色在左，和所有聊天软件一致。
    // 头像顶部对齐，气泡长起来时头像不会飘到中间。
    final avatarSlot = SizedBox(width: 34, child: Align(alignment: Alignment.topCenter, child: avatar));

    return Padding(
      padding: EdgeInsets.fromLTRB(isUser ? 12 : 8, 3, isUser ? 8 : 12, 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: isUser
            ? <Widget>[
                Flexible(fit: FlexFit.loose, child: body),
                if (avatar != null) ...<Widget>[const SizedBox(width: 8), avatarSlot],
              ]
            : <Widget>[
                if (avatar != null) ...<Widget>[avatarSlot, const SizedBox(width: 8)],
                Flexible(fit: FlexFit.loose, child: body),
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
  const _MessageImage({required this.path, this.maxSide = 320, this.radius = 10});

  final String path;

  /// 显示上限（表情包用小一点，普通图片大一点）。
  final double maxSide;
  final double radius;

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
          return SizedBox(
            width: widget.maxSide,
            height: widget.maxSide,
            child: const Center(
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
            borderRadius: BorderRadius.circular(widget.radius),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: widget.maxSide,
                maxHeight: widget.maxSide,
              ),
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

/// 一条消息里的多张图片。
///
/// 单图直接铺开；两张以上排成小格子——并排三张原图会把气泡撑到屏幕外，
/// 用户还得横向滑，聊天工具里没人这么干。
class _AttachmentGallery extends StatelessWidget {
  const _AttachmentGallery({required this.paths});

  final List<String> paths;

  @override
  Widget build(BuildContext context) {
    if (paths.length == 1) return _MessageImage(path: paths.first);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        for (final path in paths)
          SizedBox(
            width: 104,
            height: 104,
            child: _MessageImage(path: path, maxSide: 104, radius: 8),
          ),
      ],
    );
  }
}

/// 文档附件卡片。
///
/// 不显示全文：一份文档几千字，塞进气泡会把对话刷得看不见。
/// 点一下才展开，平时只露「文件名 + 大小 + 行数」。
class _DocumentCard extends StatelessWidget {
  const _DocumentCard({required this.attachment});

  final ChatAttachment attachment;

  @override
  Widget build(BuildContext context) {
    final lines = attachment.text.isEmpty
        ? 0
        : attachment.text.split('\n').length;
    final meta = <String>[
      if (attachment.sizeLabel.isNotEmpty) attachment.sizeLabel,
      if (lines > 0) '$lines 行',
      '已交给模型',
    ].join(' · ');

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _showContent(context),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: BoxDecoration(
          color: SoulForgeTheme.coalLighter,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: SoulForgeTheme.ember.withValues(alpha: 0.22)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.description_outlined, size: 18, color: SoulForgeTheme.ember),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    attachment.name.isEmpty ? '文档' : attachment.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  if (meta.isNotEmpty)
                    Text(
                      meta,
                      style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, size: 16, color: SoulForgeTheme.ash),
          ],
        ),
      ),
    );
  }

  void _showContent(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: SoulForgeTheme.coalLight,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        builder: (ctx, controller) => Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      attachment.name.isEmpty ? '文档' : attachment.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                controller: controller,
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  attachment.text.isEmpty ? '（没有抽取到文字）' : attachment.text,
                  style: const TextStyle(fontSize: 13, height: 1.6),
                ),
              ),
            ),
          ],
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

    return MessageMarkdown(text: content, isStreaming: isStreaming);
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

/// 压缩摘要卡片。
///
/// 摘要是一条 `system` 消息，但它不是「旁白」，而是「前面那些话的替身」。
/// 所以给它一个独立的样式：折叠起来只占两行，点开能读全文，右边一个
/// 「撤销」——压缩是有损操作，必须给用户反悔的机会。
class SummaryMessageCard extends StatefulWidget {
  const SummaryMessageCard({super.key, required this.message, this.onUndo});

  final ChatMessage message;
  final VoidCallback? onUndo;

  @override
  State<SummaryMessageCard> createState() => _SummaryMessageCardState();
}

class _SummaryMessageCardState extends State<SummaryMessageCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final count = (widget.message.extra['compressedCount'] as num?)?.toInt() ?? 0;
    final body = widget.message.content
        .replaceFirst(RegExp(r'^【前情摘要】\s*'), '')
        .trim();

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Container(
        decoration: BoxDecoration(
          color: SoulForgeTheme.soul.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: SoulForgeTheme.soul.withValues(alpha: 0.32)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.compress, size: 14, color: SoulForgeTheme.soulSoft),
                    const SizedBox(width: 8),
                    const Text(
                      '前情摘要',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: SoulForgeTheme.soulSoft,
                      ),
                    ),
                    if (count > 0) ...<Widget>[
                      const SizedBox(width: 8),
                      Text(
                        '已折叠 $count 条消息',
                        style: const TextStyle(fontSize: 10.5, color: SoulForgeTheme.ash),
                      ),
                    ],
                    const Spacer(),
                    if (widget.onUndo != null)
                      TextButton(
                        onPressed: widget.onUndo,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: SoulForgeTheme.ash,
                          textStyle: const TextStyle(fontSize: 11),
                        ),
                        child: const Text('撤销'),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: SelectableText(
                body,
                maxLines: _expanded ? null : 2,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.55,
                  color: const Color(0xFFC6CBDA).withValues(alpha: _expanded ? 1 : 0.85),
                ),
              ),
            ),
          ],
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
