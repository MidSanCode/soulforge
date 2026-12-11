import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/ui/widgets/markdown_text.dart';

import 'helpers/widget_harness.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget child) async {
    useScreenSize(tester, const Size(390, 844));
    await tester.pumpWidget(wrapApp(Scaffold(body: child)));
    await tester.pump(const Duration(milliseconds: 100));
  }

  group('MessageMarkdown', () {
    testWidgets('普通文本走纯文本快路径，不建 Markdown 树', (tester) async {
      await pump(tester, const MessageMarkdown(text: '「你终于来了。」她把王冠放下。'));
      expect(find.byType(MarkdownBody), findsNothing);
      expect(find.byType(SelectableText), findsOneWidget);
    });

    testWidgets('带加粗的文本走 Markdown', (tester) async {
      await pump(tester, const MessageMarkdown(text: '这是 **很重要** 的一句话'));
      expect(find.byType(MarkdownBody), findsOneWidget);
      // 星号必须被吃掉，不能原样留在屏幕上
      expect(find.textContaining('**'), findsNothing);
    });

    testWidgets('乘号和下划线不误判成语法', (tester) async {
      await pump(tester, const MessageMarkdown(text: '2 * 3 * 4 = 24，变量叫 snake_case_name'));
      expect(find.byType(MarkdownBody), findsNothing);
    });

    testWidgets('流式期间一律纯文本，避免半截标记闪烁', (tester) async {
      await pump(tester, const MessageMarkdown(text: '**还没写完', isStreaming: true));
      expect(find.byType(MarkdownBody), findsNothing);
      expect(find.textContaining('**'), findsOneWidget);
    });

    testWidgets('单换行保留成换行（softLineBreak）', (tester) async {
      await pump(tester, const MessageMarkdown(text: '第一行\n第二行\n**第三行**'));
      expect(find.byType(MarkdownBody), findsOneWidget);
      final body = tester.widget<MarkdownBody>(find.byType(MarkdownBody));
      expect(body.softLineBreak, isTrue);
    });

    testWidgets('列表 / 引用 / 代码块都能渲染且不溢出', (tester) async {
      const text = '''
## 标题

> 引用一句

- 第一项
- 第二项

```
final x = 1;
```

| 名字 | 值 |
|---|---|
| 甲 | 1 |
''';
      await pump(tester, const MessageMarkdown(text: text));
      expect(find.byType(MarkdownBody), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('窄屏长代码块不抛溢出异常', (tester) async {
      useScreenSize(tester, const Size(320, 700));
      const text = '看这段：\n```\n'
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n```';
      await tester.pumpWidget(wrapApp(const Scaffold(body: MessageMarkdown(text: text))));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    });
  });
}
