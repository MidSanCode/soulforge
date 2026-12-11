import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/state/app_state.dart';
import 'package:soulforge/ui/screens/chat_screen.dart';
import 'package:soulforge/ui/widgets/slash_command_menu.dart';

import 'helpers/repo_factory.dart';
import 'helpers/widget_harness.dart';

/// 斜杠命令补全菜单的交互测试：真的把对话页渲染出来敲字、点菜单。
void main() {
  late Directory tempDir;
  late AppState appState;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('soulforge_slash_');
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
        id: 'slash_char',
        name: '莱拉',
        firstMessage: '雨还在下。',
      );
      await appState.addCharacter(card);
      chat = await appState.createChat(card);
    });

    await tester.pumpWidget(wrapApp(ChatScreen(appState: appState, chat: chat)));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('输入斜杠弹出菜单，点击后补全命令', (tester) async {
    await pumpChat(tester);
    expect(find.byType(SlashCommandMenu), findsNothing);

    await tester.enterText(find.byType(TextField), '/');
    await tester.pump();

    expect(find.byType(SlashCommandMenu), findsOneWidget);
    expect(find.text('/help'), findsOneWidget);

    await tester.tap(find.text('/help'));
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '/help ', reason: '补全后留一个空格等参数');
    expect(find.byType(SlashCommandMenu), findsNothing,
        reason: '带空格后进入参数阶段，菜单应当收起');
  });

  testWidgets('输入前缀只留下匹配的命令', (tester) async {
    await pumpChat(tester);

    await tester.enterText(find.byType(TextField), '/sto');
    await tester.pump();

    expect(find.text('/stop'), findsOneWidget);
    expect(find.text('/help'), findsNothing);
  });

  testWidgets('普通文本不弹菜单', (tester) async {
    await pumpChat(tester);

    await tester.enterText(find.byType(TextField), '你好');
    await tester.pump();

    expect(find.byType(SlashCommandMenu), findsNothing);
  });
}
