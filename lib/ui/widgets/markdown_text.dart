import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../theme.dart';

/// 聊天正文的 Markdown 渲染。
///
/// 角色卡和模型输出里到处都是 `**加粗**`、`*动作*`、`` `代码` ``、列表和
/// 引用。以前一律当纯文本显示，满屏星号，读起来很脏；但无脑上 Markdown
/// 也有两个坑：
///
/// 1. **单换行**：Markdown 把单个换行当空格，角色扮演里每一行都是有意义的
///    停顿，所以必须开 `softLineBreak`，否则整段会被压成一大坨。
/// 2. **流式**：每来一个 token 就重新解析一次 Markdown，既卡又会让
///    `**` 这种半截标记反复闪（星号时有时无）。流式期间先走纯文本，
///    定稿后再渲染。
///
/// 另外给「没有任何标记」的普通文本留了快路径：绝大多数消息都没有
/// Markdown，直接 SelectableText 比构建一整棵 Markdown 树便宜得多。
class MessageMarkdown extends StatelessWidget {
  const MessageMarkdown({
    super.key,
    required this.text,
    this.isStreaming = false,
    this.baseStyle = const TextStyle(fontSize: 14, height: 1.6),
  });

  final String text;
  final bool isStreaming;
  final TextStyle baseStyle;

  @override
  Widget build(BuildContext context) {
    // 流式 / 无标记 → 纯文本，省掉解析开销和半截标记的闪烁
    if (isStreaming || !_looksLikeMarkdown(text)) {
      return SelectableText(text, style: baseStyle);
    }

    return MarkdownBody(
      data: text,
      selectable: true,
      // 单换行保留成真正的换行：角色扮演的每一行都是停顿
      softLineBreak: true,
      styleSheet: _sheet(context, baseStyle),
      onTapLink: (linkText, href, title) {
        if (href == null || href.trim().isEmpty) return;
        _showLink(context, href.trim());
      },
    );
  }

  /// 粗略判断有没有 Markdown 语法。
  ///
  /// 故意写得保守：`a * b` 这种乘号、`snake_case` 这种下划线都不该触发
  /// 解析。宁可漏判（当纯文本显示，最多是星号还在），也别误判
  /// （把正常句子拆成斜体、把 `#` 当标题）。
  static bool _looksLikeMarkdown(String text) {
    if (text.isEmpty) return false;
    final lines = text.split('\n');
    for (final line in lines) {
      final t = line.trimLeft();
      if (t.startsWith('# ') || t.startsWith('## ') || t.startsWith('### ')) return true;
      if (t.startsWith('> ') || t.startsWith('- ') || t.startsWith('* ')) return true;
      if (RegExp(r'^\d+\.\s').hasMatch(t)) return true;
      if (t.startsWith('```')) return true;
      if (t.startsWith('|') && t.contains('|')) return true;
    }
    // 成对的 **加粗** / *斜体* / `代码` —— 要求两侧都不是空格，
    // 避免「2 * 3 * 4」被判成斜体。
    if (RegExp(r'\*\*[^\s*][^*]*\*\*').hasMatch(text)) return true;
    if (RegExp(r'(?<![\w*])\*[^\s*][^*\n]*\*(?![\w*])').hasMatch(text)) return true;
    if (RegExp(r'`[^`\n]+`').hasMatch(text)) return true;
    if (RegExp(r'\[[^\]\n]+\]\([^)\s]+\)').hasMatch(text)) return true;
    return false;
  }

  MarkdownStyleSheet _sheet(BuildContext context, TextStyle base) {
    final block = BoxDecoration(
      color: const Color(0xFF14171F),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: const Color(0xFF2A3040)),
    );

    return MarkdownStyleSheet(
      p: base,
      a: base.copyWith(
        color: SoulForgeTheme.mint,
        decoration: TextDecoration.underline,
        decorationColor: SoulForgeTheme.mint.withValues(alpha: 0.5),
      ),
      em: base.copyWith(fontStyle: FontStyle.italic, color: const Color(0xFFDCD3C4)),
      strong: base.copyWith(fontWeight: FontWeight.w700, color: Colors.white),
      del: base.copyWith(
        color: SoulForgeTheme.ash,
        decoration: TextDecoration.lineThrough,
      ),
      h1: base.copyWith(fontSize: 19, height: 1.4, fontWeight: FontWeight.w700),
      h2: base.copyWith(fontSize: 17, height: 1.4, fontWeight: FontWeight.w700),
      h3: base.copyWith(fontSize: 15.5, height: 1.4, fontWeight: FontWeight.w700),
      h4: base.copyWith(fontSize: 14.5, height: 1.4, fontWeight: FontWeight.w700),
      h5: base.copyWith(fontSize: 14, height: 1.4, fontWeight: FontWeight.w700),
      h6: base.copyWith(fontSize: 13, height: 1.4, fontWeight: FontWeight.w700),
      blockquote: base.copyWith(fontSize: 13.5, color: SoulForgeTheme.ash),
      blockquoteDecoration: BoxDecoration(
        color: SoulForgeTheme.coalLighter.withValues(alpha: 0.6),
        border: const Border(
          left: BorderSide(color: SoulForgeTheme.ember, width: 3),
        ),
      ),
      blockquotePadding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
      code: const TextStyle(
        fontFamily: 'Consolas',
        fontFamilyFallback: <String>['Menlo', 'monospace'],
        fontSize: 12.5,
        height: 1.5,
        color: Color(0xFFE8C48A),
      ),
      codeblockDecoration: block,
      codeblockPadding: const EdgeInsets.all(10),
      // 行内代码单独给个底色，否则在深色气泡里和正文混在一起看不出边界
      listBullet: base,
      listIndent: 18,
      horizontalRuleDecoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFF2A3040))),
      ),
      tableHead: base.copyWith(fontWeight: FontWeight.w700),
      tableBody: base,
      tableBorder: TableBorder.all(color: const Color(0xFF2A3040), width: 0.6),
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    );
  }

  /// 点链接：没有 url_launcher，就把地址摊开让用户复制。
  ///
  /// 比「点了没反应」好：至少能看见链接指向哪，也不会有「悄悄打开
  /// 浏览器」的风险（角色卡里的链接来源不可信）。
  void _showLink(BuildContext context, String href) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('链接'),
        content: SelectableText(href, style: const TextStyle(fontSize: 12.5)),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: href));
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
            },
            child: const Text('复制'),
          ),
        ],
      ),
    );
  }
}
