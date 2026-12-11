import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/state/app_state.dart';
import 'package:soulforge/ui/screens/chat_screen.dart';

import 'helpers/repo_factory.dart';
import 'helpers/widget_harness.dart';

/// 回车发送。
///
/// 用 `/help` 做探针：它不发网络请求，一按就弹面板，比「发一条消息」
/// 好断言得多（后者要配好 API 连接，还会卡在流式等待上）。
void main() {
  late Directory tempDir;
  late AppState appState;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('soulforge_enter_');
    appState = await buildAppState(tempDir.path);
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  Future<void> pumpChat(WidgetTester tester) async {
    useScreenSize(tester, const Size(420, 900));

    late dynamic chat;
    await tester.runAsync(() async {
      final card = CharacterCard(
        id: 'enter_char',
        name: '莱拉',
        firstMessage: '雨还在下。',
      );
      await appState.addCharacter(card);
      chat = await appState.createChat(card);
    });

    await tester.pumpWidget(wrapApp(ChatScreen(appState: appState, chat: chat)));
    await tester.pump(const Duration(milliseconds: 300));
  }

  String inputText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets('回车发送已经打全的斜杠命令', (tester) async {
    await pumpChat(tester);
    await tester.enterText(find.byType(TextField), '/help');
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('斜杠命令'), findsOneWidget, reason: '帮助面板应当被打开');
  });

  testWidgets('命令名没打全时回车只补全，不发送', (tester) async {
    await pumpChat(tester);
    await tester.enterText(find.byType(TextField), '/he');
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(inputText(tester), '/help ');
    expect(find.text('斜杠命令'), findsNothing);
  });

  testWidgets('关掉「回车发送」后回车不再发送', (tester) async {
    appState.settings.sendOnEnter = false;
    await pumpChat(tester);

    await tester.enterText(find.byType(TextField), '/help');
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('斜杠命令'), findsNothing);
    expect(inputText(tester), contains('/help'), reason: '没发出去，内容还在');
  });
}
