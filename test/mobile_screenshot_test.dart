import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/chat.dart';
import 'package:soulforge/core/models/settings.dart';
import 'package:soulforge/state/app_state.dart';
import 'package:soulforge/ui/home_shell.dart';
import 'package:soulforge/ui/screens/chat_screen.dart';
import 'package:soulforge/ui/screens/connections_screen.dart';

import 'helpers/repo_factory.dart';
import 'helpers/widget_harness.dart';

/// 手机尺寸截图（golden）。
///
/// 溢出测试只能告诉你「炸了」，看不出「丑」。这个文件负责后者：
/// 把主要页面按手机尺寸渲染成 PNG，用眼睛过一遍。
///
/// 默认不跑。字体抗锯齿在机器之间本来就会差几十个像素，当断言用只会
/// 天天红，所以它是个工具而不是回归基线。要看截图时手动开：
///
/// `SOULFORGE_SHOTS=1 flutter test test/mobile_screenshot_test.dart --update-goldens`
///
/// 产物在 `test/goldens/`。
final bool _shotsEnabled = Platform.environment['SOULFORGE_SHOTS'] == '1';

void main() {
  late Directory tempDir;
  late AppState appState;
  late ChatSession chat;

  setUpAll(() async {
    // 光标闪烁会让截图每次差几十个像素
    EditableText.debugDeterministicCursor = true;
    // 测试环境默认字体是 Ahem（全是方块），必须换成本机真实字体，
    // 否则截图里只有黑块，看不出任何排版问题。
    await _loadSystemFont();
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('soulforge_shot_');
    appState = await buildAppState(tempDir.path);
    await appState.addCharacter(CharacterCard(
      id: 'c1',
      name: '灰烬女王',
      description: '被废黜的旧王朝末代君主，如今在灰烬中重建自己的王座。'
          '她说话缓慢而克制，习惯用第三人称称呼自己。',
      firstMessage: '「你终于来了。」她把玩着半截烧焦的王冠。',
      tags: <String>['fantasy', 'drama'],
    ));
    await appState.addCharacter(CharacterCard(
      id: 'c2',
      name: '深夜电台主播',
      description: '凌晨三点的电台节目，只有你一个人还在听。',
      firstMessage: '「晚上好，又见面了。」',
      tags: <String>['slice-of-life'],
    ));
    chat = await appState.createChat(appState.characterList.first);
    chat.messages.addAll(<ChatMessage>[
      ChatMessage(id: 'm1', role: MessageRole.user, content: '我来了。'),
      ChatMessage(
        id: 'm2',
        role: MessageRole.assistant,
        content: '「你终于来了。」她把玩着半截烧焦的王冠，'
            '指节上的灰蹭在鎏金的花纹上。\n\n'
            '「王座空了三年，老鼠比大臣更懂得分寸。」',
      ),
    ]);
    await appState.saveChat(chat);
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  /// iPhone 12 / 主流安卓的逻辑尺寸。
  const phone = Size(390, 844);

  Future<void> shot(
    WidgetTester tester,
    String name,
    Widget child, {
    Duration settle = const Duration(milliseconds: 500),
  }) async {
    useScreenSize(tester, phone);
    await tester.pumpWidget(wrapApp(child));
    await tester.pump(settle);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets('截图：对话列表', (tester) async {
    await shot(tester, 'chats', HomeShell(appState: appState));
  }, skip: !_shotsEnabled);

  testWidgets('截图：角色列表', (tester) async {
    useScreenSize(tester, phone);
    await tester.pumpWidget(wrapApp(HomeShell(appState: appState)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('角色').last);
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/characters.png'),
    );
  }, skip: !_shotsEnabled);

  testWidgets('截图：对话页', (tester) async {
    await shot(tester, 'chat', ChatScreen(appState: appState, chat: chat));
  }, skip: !_shotsEnabled);

  testWidgets('截图：斜杠命令补全', (tester) async {
    useScreenSize(tester, phone);
    await tester.pumpWidget(wrapApp(ChatScreen(appState: appState, chat: chat)));
    await tester.pump(const Duration(milliseconds: 400));
    // 敲一个斜杠就够：菜单此时列出全部命令，正好看最长的排布
    await tester.enterText(find.byType(TextField), '/');
    await tester.pump();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/slash_menu.png'),
    );
  }, skip: !_shotsEnabled);

  testWidgets('截图：设置页', (tester) async {
    useScreenSize(tester, phone);
    await tester.pumpWidget(wrapApp(HomeShell(appState: appState)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('设置').last);
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/settings.png'),
    );
  }, skip: !_shotsEnabled);

  testWidgets('截图：设置页底部（出品信息）', (tester) async {
    useScreenSize(tester, phone);
    await tester.pumpWidget(wrapApp(HomeShell(appState: appState)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('设置').last);
    await tester.pump(const Duration(milliseconds: 400));
    // 滚到底看页脚：「MidSanCode 出品」与关于入口
    await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/settings_footer.png'),
    );
  }, skip: !_shotsEnabled);

  testWidgets('截图：关于页', (tester) async {
    useScreenSize(tester, phone);
    await tester.pumpWidget(wrapApp(HomeShell(appState: appState)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('设置').last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('关于'));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/about.png'),
    );
  }, skip: !_shotsEnabled);

  testWidgets('截图：连接编辑页（高级设置展开）', (tester) async {
    useScreenSize(tester, phone);
    final profile = ConnectionProfile(
      id: 'conn_shot',
      name: '本地 Clash',
      backend: ApiBackend.openai,
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
      apiKey: 'sk-test',
      httpProxy: '127.0.0.1:7890',
      skipSslVerify: true,
      extraHeaders: <String, String>{'X-Title': 'SoulForge'},
    );
    await tester.pumpWidget(
      wrapApp(ConnectionEditScreen(appState: appState, profile: profile)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/connections_edit.png'),
    );
  }, skip: !_shotsEnabled);

  testWidgets('截图：插件页', (tester) async {
    useScreenSize(tester, phone);
    await tester.pumpWidget(wrapApp(HomeShell(appState: appState)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('插件').last);
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/plugins.png'),
    );
  }, skip: !_shotsEnabled);
}

/// 把本机的等线字体注册成 Roboto，覆盖测试环境的 Ahem 方块字体。
Future<void> _loadSystemFont() async {
  const candidates = <String>[
    r'C:\Windows\Fonts\Deng.ttf',
    r'C:\Windows\Fonts\simhei.ttf',
    '/System/Library/Fonts/PingFang.ttc',
    '/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc',
  ];
  for (final path in candidates) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    for (final family in <String>['Roboto', 'Consolas']) {
      final loader = FontLoader(family)
        ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
    return;
  }
}
