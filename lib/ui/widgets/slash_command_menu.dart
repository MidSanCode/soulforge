import 'package:flutter/material.dart';

import '../../core/commands/slash_commands.dart';
import '../theme.dart';

/// 输入框上方的斜杠命令补全菜单。
///
/// 只负责画和点：过滤逻辑在 [filterSlashCommands]，替换文本在聊天页里做。
/// 这样菜单本身不持有输入框，也不会在 rebuild 时把光标搞丢。
class SlashCommandMenu extends StatefulWidget {
  const SlashCommandMenu({
    super.key,
    required this.items,
    required this.onPick,
    this.highlight = 0,
  });

  final List<SlashCommandSpec> items;
  final ValueChanged<SlashCommandSpec> onPick;

  /// 键盘高亮项（Tab 补全的就是这一条）。
  final int highlight;

  @override
  State<SlashCommandMenu> createState() => _SlashCommandMenuState();
}

class _SlashCommandMenuState extends State<SlashCommandMenu> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();

    // 手机横屏或键盘弹起时整屏可能只剩两百多高，菜单不能把输入框顶出去。
    final maxHeight =
        (MediaQuery.sizeOf(context).height * 0.34).clamp(96.0, 300.0);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      constraints: BoxConstraints(maxHeight: maxHeight),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: SoulForgeTheme.coalLighter,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF2C3342)),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Scrollbar(
        controller: _scroll,
        thumbVisibility: false,
        child: ListView.builder(
          controller: _scroll,
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: widget.items.length,
          itemBuilder: (context, index) {
            final spec = widget.items[index];
            return _SlashCommandRow(
              spec: spec,
              active: index == widget.highlight,
              onTap: () => widget.onPick(spec),
            );
          },
        ),
      ),
    );
  }
}

class _SlashCommandRow extends StatelessWidget {
  const _SlashCommandRow({
    required this.spec,
    required this.active,
    required this.onTap,
  });

  final SlashCommandSpec spec;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      hoverColor: SoulForgeTheme.ember.withValues(alpha: 0.06),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
        decoration: BoxDecoration(
          color: active ? SoulForgeTheme.ember.withValues(alpha: 0.12) : null,
          border: Border(
            left: BorderSide(
              width: 2,
              color: active ? SoulForgeTheme.ember : Colors.transparent,
            ),
          ),
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 118,
              child: Text(
                spec.usage,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontFamily: 'Consolas',
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? SoulForgeTheme.emberBright : SoulForgeTheme.ember,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                spec.description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: SoulForgeTheme.ash),
              ),
            ),
            if (spec.isPlugin) ...<Widget>[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: SoulForgeTheme.soul.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  spec.pluginName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 9.5,
                    color: SoulForgeTheme.soulSoft,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
