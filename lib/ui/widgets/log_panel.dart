import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/diagnostics/app_log.dart';
import '../theme.dart';

/// 弹出运行日志面板。
Future<void> showLogPanel(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: SoulForgeTheme.coalLight,
    builder: (_) => const FractionallySizedBox(
      heightFactor: 0.8,
      child: LogPanel(),
    ),
  );
}

/// 运行日志面板。
///
/// 定位是「刚才那次请求到底怎么了」：只留内存里最近 400 条，不落盘。
/// 顶部有等级筛选和「复制全部」，遇到问题用户可以直接把整段贴给我们。
class LogPanel extends StatefulWidget {
  const LogPanel({super.key});

  @override
  State<LogPanel> createState() => _LogPanelState();
}

class _LogPanelState extends State<LogPanel> {
  /// null 表示「全部」。
  LogLevel? _filter;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AppLog.instance.revision,
      builder: (context, _, _) {
        final all = AppLog.instance.entries;
        final entries = _filter == null
            ? all
            : all.where((e) => e.level == _filter).toList();

        return Column(
          children: <Widget>[
            _header(context, all),
            _filters(),
            const Divider(height: 1),
            Expanded(
              child: entries.isEmpty
                  ? const Center(
                      child: Text(
                        '还没有日志',
                        style: TextStyle(fontSize: 12, color: SoulForgeTheme.ash),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: entries.length,
                      // 最新的在最上面：用户想看的一定是刚刚那条
                      itemBuilder: (context, i) =>
                          _LogTile(entry: entries[entries.length - 1 - i]),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _header(BuildContext context, List<LogEntry> all) {
    final errorCount = all.where((e) => e.level == LogLevel.error).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
      child: Row(
        children: <Widget>[
          const Icon(Icons.receipt_long_outlined, size: 16, color: SoulForgeTheme.ember),
          const SizedBox(width: 8),
          const Text(
            '运行日志',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 8),
          Text(
            all.isEmpty
                ? '暂无记录'
                : '${all.length} 条${errorCount > 0 ? " · $errorCount 条错误" : ""}',
            style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
          ),
          const Spacer(),
          IconButton(
            tooltip: '复制全部',
            iconSize: 16,
            icon: const Icon(Icons.copy_all_outlined, color: SoulForgeTheme.ash),
            onPressed: all.isEmpty
                ? null
                : () {
                    Clipboard.setData(ClipboardData(text: AppLog.instance.dump()));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('日志已复制'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  },
          ),
          IconButton(
            tooltip: '清空',
            iconSize: 16,
            icon: const Icon(Icons.delete_sweep_outlined, color: SoulForgeTheme.ash),
            onPressed: all.isEmpty ? null : AppLog.instance.clear,
          ),
          IconButton(
            tooltip: '关闭',
            iconSize: 18,
            icon: const Icon(Icons.close, color: SoulForgeTheme.ash),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  Widget _filters() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: <Widget>[
          _FilterChip(
            label: '全部',
            selected: _filter == null,
            onTap: () => setState(() => _filter = null),
          ),
          const SizedBox(width: 6),
          _FilterChip(
            label: '错误',
            selected: _filter == LogLevel.error,
            onTap: () => setState(() => _filter = LogLevel.error),
          ),
          const SizedBox(width: 6),
          _FilterChip(
            label: '警告',
            selected: _filter == LogLevel.warn,
            onTap: () => setState(() => _filter = LogLevel.warn),
          ),
          const SizedBox(width: 6),
          _FilterChip(
            label: '信息',
            selected: _filter == LogLevel.info,
            onTap: () => setState(() => _filter = LogLevel.info),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? SoulForgeTheme.ember.withValues(alpha: 0.18)
              : SoulForgeTheme.coalLighter,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? SoulForgeTheme.ember.withValues(alpha: 0.6)
                : const Color(0xFF323A4C),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: selected ? SoulForgeTheme.ember : SoulForgeTheme.ash,
          ),
        ),
      ),
    );
  }
}

class _LogTile extends StatefulWidget {
  const _LogTile({required this.entry});

  final LogEntry entry;

  @override
  State<_LogTile> createState() => _LogTileState();
}

class _LogTileState extends State<_LogTile> {
  bool _expanded = false;

  Color get _color => switch (widget.entry.level) {
        LogLevel.error => SoulForgeTheme.blood,
        LogLevel.warn => SoulForgeTheme.ember,
        LogLevel.info => SoulForgeTheme.mint,
      };

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final hasDetail = entry.detail.trim().isNotEmpty;
    return InkWell(
      onTap: hasDetail ? () => setState(() => _expanded = !_expanded) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  entry.timeText,
                  style: const TextStyle(
                    fontSize: 10,
                    fontFamily: 'Consolas',
                    color: SoulForgeTheme.ash,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: _color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    entry.level.label,
                    style: TextStyle(fontSize: 9, color: _color),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: <InlineSpan>[
                        TextSpan(
                          text: '${entry.source}  ',
                          style: const TextStyle(color: SoulForgeTheme.soulSoft),
                        ),
                        TextSpan(
                          text: entry.message,
                          style: const TextStyle(color: Color(0xFFC6CBDA)),
                        ),
                        if (entry.code.isNotEmpty)
                          TextSpan(
                            text: '  ${entry.code}',
                            style: const TextStyle(color: SoulForgeTheme.ash),
                          ),
                      ],
                    ),
                    style: const TextStyle(fontSize: 11.5, height: 1.4),
                  ),
                ),
                if (hasDetail)
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 14,
                    color: SoulForgeTheme.ash,
                  ),
              ],
            ),
            if (_expanded && hasDetail)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 5, left: 44),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: SoulForgeTheme.coal,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: SelectableText(
                  entry.detail,
                  style: const TextStyle(
                    fontSize: 10.5,
                    height: 1.45,
                    fontFamily: 'Consolas',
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
