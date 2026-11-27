import 'package:flutter/material.dart';

import '../../core/prompt/prompt_builder.dart';
import '../../state/chat_runtime.dart';
import '../theme.dart';

/// 提示词检查器：展示实际发送给模型的消息与 token 统计。
class PromptInspectorSheet extends StatelessWidget {
  const PromptInspectorSheet({super.key, required this.runtime});

  final ChatRuntime runtime;

  @override
  Widget build(BuildContext context) {
    final built = runtime.lastBuiltPrompt;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      builder: (context, scrollController) {
        return Column(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Color(0xFF252B38))),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.visibility_outlined, size: 18, color: SoulForgeTheme.ember),
                  const SizedBox(width: 10),
                  const Text('提示词检查器',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  if (built != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: SoulForgeTheme.coalLighter,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '${built.totalTokens} tok · ${built.messageCount} 条',
                        style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
                      ),
                    ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Expanded(
              child: built == null
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(32),
                        child: Text(
                          '还没有生成过提示词。\n发送一条消息或点击「重新生成」后再来查看。',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: SoulForgeTheme.ash, height: 1.6),
                        ),
                      ),
                    )
                  : ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                      children: <Widget>[
                        if (built.trimmedMessages > 0)
                          _WarningCard(
                            '上下文超限，已裁剪 ${built.trimmedMessages} 条较早的历史消息。',
                          ),
                        if (built.activations.isNotEmpty) ...<Widget>[
                          const _SheetSectionTitle('世界书激活'),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: built.activations
                                .map((a) => Chip(
                                      avatar: Icon(
                                        a.isConstant ? Icons.push_pin : Icons.bolt,
                                        size: 13,
                                        color: a.isConstant
                                            ? SoulForgeTheme.soul
                                            : SoulForgeTheme.ember,
                                      ),
                                      label: Text(
                                        '${a.entry.title} (${a.entry.order})',
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ))
                                .toList(),
                          ),
                          const SizedBox(height: 6),
                        ],
                        const _SheetSectionTitle('发送的消息'),
                        for (var i = 0; i < built.messages.length; i++)
                          _PromptMessageCard(
                            index: i,
                            message: built.messages[i],
                          ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _PromptMessageCard extends StatefulWidget {
  const _PromptMessageCard({required this.index, required this.message});

  final int index;
  final BuiltPromptMessage message;

  @override
  State<_PromptMessageCard> createState() => _PromptMessageCardState();
}

class _PromptMessageCardState extends State<_PromptMessageCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final role = widget.message.role;
    final color = switch (role) {
      'system' => SoulForgeTheme.soul,
      'user' => SoulForgeTheme.mint,
      _ => SoulForgeTheme.ember,
    };
    final content = widget.message.content;
    final isLong = content.length > 280;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: SoulForgeTheme.coal,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF2A3040)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          InkWell(
            onTap: isLong ? () => setState(() => _expanded = !_expanded) : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
              child: Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      role,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: color,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.message.source,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
                    ),
                  ),
                  Text(
                    '${content.length} 字符',
                    style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                  ),
                  if (isLong)
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 15,
                      color: SoulForgeTheme.ash,
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 11),
            child: Text(
              _expanded ? content : (isLong ? '${content.substring(0, 280)}…' : content),
              style: const TextStyle(fontSize: 12, height: 1.55, color: Color(0xFFC6CBDA)),
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetSectionTitle extends StatelessWidget {
  const _SheetSectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: SoulForgeTheme.ember,
        ),
      ),
    );
  }
}

class _WarningCard extends StatelessWidget {
  const _WarningCard(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: SoulForgeTheme.ember.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: SoulForgeTheme.ember.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.warning_amber_outlined, size: 16, color: SoulForgeTheme.ember),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, style: const TextStyle(fontSize: 12, height: 1.4)),
          ),
        ],
      ),
    );
  }
}
