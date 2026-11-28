import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/chat.dart';
import 'package:soulforge/core/models/extensions.dart';
import 'package:soulforge/core/models/world_info.dart';
import 'package:soulforge/state/app_state.dart';
import 'package:soulforge/ui/home_shell.dart';
import 'package:soulforge/ui/screens/character_edit_screen.dart';
import 'package:soulforge/ui/screens/characters_screen.dart';
import 'package:soulforge/ui/screens/character_forge_screen.dart';
import 'package:soulforge/ui/screens/chat_screen.dart';
import 'package:soulforge/ui/screens/connections_screen.dart';
import 'package:soulforge/ui/screens/iteration_screen.dart';
import 'package:soulforge/ui/screens/personas_screen.dart';
import 'package:soulforge/ui/screens/preset_editor_screen.dart';
import 'package:soulforge/ui/screens/quick_replies_screen.dart';
import 'package:soulforge/ui/screens/regex_screen.dart';
import 'package:soulforge/ui/screens/usage_screen.dart';
import 'package:soulforge/ui/screens/world_editor_screen.dart';

import 'helpers/repo_factory.dart';
import 'helpers/widget_harness.dart';

/// 移动端布局回归测试。
///
/// 目的：在最窄的主流手机宽度上把所有页面都渲染一遍，任何
/// `RenderFlex overflowed` 都会作为异常抛出来。
///
/// 这类问题桌面端完全看不到（窗口很宽），只有到手机上才暴露，
/// 所以必须用固定尺寸的窗口测。320dp 是 iPhone SE 一代的宽度，
/// 基本是还在用的最窄主流尺寸；360dp 覆盖绝大多数安卓机。
void main() {
  late Directory tempDir;
  late AppState appState;
  late ChatSession chat;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('soulforge_mobile_');
    appState = await buildAppState(tempDir.path);
    // 造一点数据，避免页面全是空状态（空状态不触发溢出）
    await appState.addCharacter(CharacterCard(
      id: 'c1',
      name: '一个名字特别长的角色用来测试文字截断',
      description: '描述' * 80,
      firstMessage: '你好。',
      tags: <String>['fantasy', 'sci-fi', 'mystery', 'romance'],
    ));
    chat = await appState.createChat(appState.characterList.first);
    chat.messages.addAll(<ChatMessage>[
      ChatMessage(id: 'm1', role: MessageRole.user, content: '这条消息特别长' * 40),
      ChatMessage(
        id: 'm2',
        role: MessageRole.assistant,
        content: '```dart\nvoid main() {}\n```\n\n${'回复' * 120}',
      ),
    ]);
    await appState.saveChat(chat);

    await appState.saveWorld(WorldInfoBook(
      id: 'w1',
      name: '一个名字很长的世界书用来测试标题截断',
      entries: <WorldInfoEntry>[
        WorldInfoEntry(id: 'e1', comment: '关键词', content: '内容' * 40),
      ],
    ));
    await appState.saveRegex(RegexScript(
      id: 'r1',
      name: '一个名字很长的正则脚本用来测试标题截断',
      findRegex: r'/a(b+)c/',
      replaceString: r'$1',
    ));
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  /// 手机竖屏（iPhone SE 尺寸，最窄的主流宽度）。
  const phone = Size(320, 700);

  /// 常见安卓机。
  const android = Size(360, 780);

  /// 横屏手机（高度紧张，最容易触发竖向溢出）。
  const landscape = Size(640, 360);

  /// 渲染一个页面并检查没有溢出。
  Future<void> pumpScreen(
    WidgetTester tester,
    String label,
    Size size,
    Widget child, {
    Duration settle = const Duration(milliseconds: 400),
  }) async {
    useScreenSize(tester, size);
    await tester.pumpWidget(wrapApp(child));
    await tester.pump(settle);
    final error = tester.takeException();
    if (error != null) {
      debugPrint('--- $label @ ${size.width}x${size.height} ---');
      debugPrint(error.toString());
    }
    expect(error, isNull, reason: '$label 在 ${size.width}dp 下溢出');
  }

  group('主壳与各 tab', () {
    for (final size in <Size>[phone, android]) {
      testWidgets('${size.width.toInt()}dp 宽：六个 tab 逐个切换不溢出', (tester) async {
        useScreenSize(tester, size);
        await tester.pumpWidget(wrapApp(HomeShell(appState: appState)));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: '首屏');

        final labels = <String>['角色', '群聊', '世界书', '插件', '设置', '对话'];
        for (final label in labels) {
          final target = find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text(label),
          );
          if (target.evaluate().isEmpty) continue;
          await tester.tap(target.first);
          await tester.pump(const Duration(milliseconds: 250));
          final error = tester.takeException();
          if (error != null) {
            debugPrint('--- $label @ ${size.width}dp ---');
            debugPrint(error.toString());
          }
          expect(error, isNull, reason: '$label 页在 ${size.width}dp 下溢出');
        }
      });
    }
  });

  group('独立页面', () {
    final builders = <String, Widget Function()>{
      '对话页': () => ChatScreen(appState: appState, chat: chat),
      '角色编辑页（新建）': () => CharacterEditScreen(
            appState: appState,
            character: CharacterCard(id: '', name: ''),
            isNew: true,
          ),
      '角色编辑页（已有）': () => CharacterEditScreen(
            appState: appState,
            character: appState.characterList.first,
          ),
      '角色锻造页': () => CharacterForgeScreen(appState: appState),
      '世界书编辑页': () => WorldEditorScreen(
            appState: appState,
            book: appState.worldList.first,
          ),
      '预设编辑页': () => PresetEditorScreen(
            appState: appState,
            preset: appState.presetList.first,
          ),
      '正则页': () => RegexScreen(appState: appState),
      '快捷回复页': () => QuickRepliesScreen(appState: appState),
      '人格页': () => PersonasScreen(appState: appState),
      '连接页': () => ConnectionsScreen(appState: appState),
      '连接编辑页': () => ConnectionEditScreen(
            appState: appState,
            profile: appState.connectionList.first,
          ),
      '迭代页': () => IterationScreen(
            appState: appState,
            character: appState.characterList.first,
          ),
      '用量统计页': () => UsageScreen(appState: appState),
    };

    for (final entry in builders.entries) {
      for (final size in <Size>[phone, android]) {
        testWidgets('${entry.key} @ ${size.width.toInt()}dp', (tester) async {
          await pumpScreen(tester, entry.key, size, entry.value());
        });
      }
    }
  });

  group('横屏不竖向溢出', () {
    testWidgets('用量统计页横屏', (tester) async {
      await pumpScreen(tester, '用量统计页横屏', landscape, UsageScreen(appState: appState));
    });
    testWidgets('对话页横屏', (tester) async {
      await pumpScreen(tester, '对话页横屏', landscape,
          ChatScreen(appState: appState, chat: chat));
    });
    testWidgets('设置页横屏', (tester) async {
      useScreenSize(tester, landscape);
      await tester.pumpWidget(wrapApp(HomeShell(appState: appState)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
    });
  });

  // 改移动端布局很容易顺手把宽屏改坏（比如给 SectionHeader 加 Flexible
  // 时忘了桌面端还要靠 Expanded 画横线），所以宽屏也留一道闸。
  group('宽屏不回归', () {
    const desktop = Size(1280, 800);

    testWidgets('桌面宽：六个 tab 逐个切换不溢出', (tester) async {
      useScreenSize(tester, desktop);
      await tester.pumpWidget(wrapApp(HomeShell(appState: appState)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull, reason: '首屏');

      for (final label in <String>['角色', '群聊', '世界书', '插件', '设置', '对话']) {
        final target = find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text(label),
        );
        if (target.evaluate().isEmpty) continue;
        await tester.tap(target.first);
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull, reason: '$label 页在宽屏下溢出');
      }
    });

    testWidgets('桌面宽：对话页与预设编辑页', (tester) async {
      await pumpScreen(tester, '对话页宽屏', desktop,
          ChatScreen(appState: appState, chat: chat));
      await pumpScreen(tester, '预设编辑页宽屏', desktop,
          PresetEditorScreen(appState: appState, preset: appState.presetList.first));
    });
  });

  // 回归：角色卡片右下角原本并排 4 个图标（多出「导出」），
  // 在 156dp 宽的卡片上会横向溢出；详情弹窗底部 5 个按钮在 320dp 上
  // 更是溢出 200+px。两者都改成可换行 / 收进菜单。
  group('角色卡片与详情弹窗', () {
    for (final size in <Size>[phone, android]) {
      testWidgets('角色库列表 @ ${size.width.toInt()}dp', (tester) async {
        await pumpScreen(tester, '角色库列表', size, CharactersScreen(appState: appState));
      });

      testWidgets('角色详情弹窗 @ ${size.width.toInt()}dp', (tester) async {
        useScreenSize(tester, size);
        await tester.pumpWidget(wrapApp(Scaffold(
          body: CharacterDetailDialog(
            card: appState.characterList.first,
            avatarLoader: () async => null,
            chatCount: 3,
          ),
        )));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: '详情弹窗在 ${size.width}dp 下溢出');
      });
    }
  });
}
