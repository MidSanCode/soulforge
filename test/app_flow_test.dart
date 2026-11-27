import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/i18n/app_locale.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/preset.dart';
import 'package:soulforge/core/models/world_info.dart';
import 'package:soulforge/state/app_state.dart';
import 'package:soulforge/ui/home_shell.dart';
import 'package:soulforge/ui/screens/character_edit_screen.dart';
import 'package:soulforge/ui/screens/chat_screen.dart';
import 'package:soulforge/ui/theme.dart';
import 'helpers/repo_factory.dart';

/// 应用级集成测试：用临时目录启动真实的 AppState，走通主要交互路径。
///
/// 注意：`testWidgets` 运行在 FakeAsync 区中，真实文件 IO 的 Future
/// 不会自行完成，因此所有磁盘操作都必须放在 `tester.runAsync` 内，
/// 或提前在 setUp（普通 Zone）里准备好数据。
void main() {
  late Directory tempDir;
  late AppState appState;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('soulforge_test_');
    appState = await buildAppState(tempDir.path);
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  /// 测试里的语言资源直接从磁盘同步读，避免依赖 rootBundle 的异步加载。
  Widget wrap(Widget child) => EasyLocalization(
        supportedLocales: AppLocale.supported,
        assetLoader: const _FileAssetLoader(),
        path: AppLocale.assetPath,
        fallbackLocale: AppLocale.zhCN,
        startLocale: AppLocale.zhCN,
        child: Builder(
          builder: (context) => MaterialApp(
            theme: SoulForgeTheme.dark(),
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: child,
          ),
        ),
      );

  testWidgets('HomeShell 渲染四个导航项并可切换', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(wrap(HomeShell(appState: appState)));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('对话'), findsWidgets);
    expect(find.text('角色'), findsWidgets);
    expect(find.text('世界书'), findsWidgets);
    expect(find.text('设置'), findsWidgets);
    expect(find.text('还没有对话'), findsOneWidget);

    await tester.tap(find.text('角色').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('还没有角色'), findsOneWidget);

    await tester.tap(find.text('世界书').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('还没有世界书'), findsOneWidget);

    await tester.tap(find.text('设置').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('API 连接'), findsWidgets);
  });

  testWidgets('角色出现在角色库列表', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.runAsync(() async {
      await appState.addCharacter(CharacterCard(
        id: 'test_char',
        name: '测试勇者',
        description: '一位手持长剑的勇者',
        firstMessage: '勇者向你点头。',
        tags: <String>['fantasy'],
      ));
    });

    await tester.pumpWidget(wrap(HomeShell(appState: appState)));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('角色').first);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('测试勇者'), findsOneWidget);
  });

  testWidgets('聊天页渲染开场白与输入框', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    late dynamic chat;
    await tester.runAsync(() async {
      final card = CharacterCard(
        id: 'chat_char',
        name: '莱拉',
        description: '引航员',
        firstMessage: '雨还在下。',
      );
      await appState.addCharacter(card);
      chat = await appState.createChat(card);
    });

    await tester.pumpWidget(wrap(ChatScreen(appState: appState, chat: chat)));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('雨还在下。'), findsOneWidget);
    expect(find.textContaining('对 莱拉 说点什么'), findsOneWidget);
    expect(find.text('重新生成'), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);
  });

  testWidgets('角色编辑页渲染并可输入', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final card = CharacterCard(id: 'new_one', name: '新角色');
    await tester.pumpWidget(
      wrap(CharacterEditScreen(appState: appState, character: card, isNew: true)),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('创建角色'), findsOneWidget);
    expect(find.text('角色描述'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);

    // 四个标签页都能切换（TabBarView 有动画，需要多推几帧）
    Future<void> tapTab(String label) async {
      await tester.tap(find.text(label));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tapTab('提示词');
    expect(find.text('角色系统提示词'), findsOneWidget);

    await tapTab('开场白');
    expect(find.text('主开场白'), findsOneWidget);

    await tapTab('元数据');
    expect(find.text('技术信息'), findsOneWidget);

    // 回到基本页输入名字
    await tapTab('基本');
    final nameField = find.widgetWithText(TextField, '新角色');
    expect(nameField, findsOneWidget);
    await tester.enterText(nameField, '艾莉娅');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('艾莉娅'), findsOneWidget);
  });

  group('持久化', () {
    test('世界书保存后能被加载', () async {
      final book = WorldInfoBook(
        id: 'w1',
        name: '测试世界',
        entries: <WorldInfoEntry>[
          WorldInfoEntry(id: 'e1', keys: <String>['龙'], content: '龙很古老。'),
        ],
      );
      await appState.saveWorld(book);

      final loaded = await appState.worlds.loadAll();
      expect(loaded.length, 1);
      expect(loaded.first.name, '测试世界');
      expect(loaded.first.entries.first.keys, contains('龙'));
    });

    test('默认预设存在且可保存新预设', () async {
      expect(appState.presetList, isNotEmpty);
      final preset = buildDefaultPreset(id: 'custom');
      preset.name = '自定义';
      await appState.savePreset(preset);

      final reloaded = await appState.presets.loadAll();
      expect(reloaded.any((p) => p.id == 'custom'), isTrue);
    });

    test('对话保存与加载往返', () async {
      final card = CharacterCard(id: 'c1', name: 'A', firstMessage: 'hi');
      await appState.addCharacter(card);
      final chat = await appState.createChat(card);

      final loaded = await appState.chats.load('c1', chat.id);
      expect(loaded, isNotNull);
      expect(loaded!.messages.length, 1);
      expect(loaded.messages.first.content, 'hi');
    });

    test('备份导出包含全部实体', () async {
      await appState.addCharacter(CharacterCard(id: 'c1', name: 'A'));
      await appState.saveWorld(WorldInfoBook(id: 'w1', name: 'W'));
      final backup = await appState.exportBackup();
      expect(backup, contains('"characters"'));
      expect(backup, contains('"worlds"'));
      expect(backup, contains('"presets"'));
      expect(backup.length, greaterThan(100));
    });

    test('角色卡 PNG 导入导出往返', () async {
      final card = CharacterCard(
        id: 'roundtrip',
        name: '往返测试',
        description: '描述',
        firstMessage: '开场',
        alternateGreetings: <String>['备用'],
      );
      await appState.addCharacter(card);

      // 角色应已落盘为 PNG
      final png = File('${tempDir.path}/characters/roundtrip.png');
      expect(await png.exists(), isTrue);
      expect(await png.length(), greaterThan(100));

      // 导出 PNG
      final exported = await appState.characters.exportPng(card);
      expect(exported.length, greaterThan(100));

      // 写临时文件后重新导入
      final tmp = File('${tempDir.path}/import_test.png');
      await tmp.writeAsBytes(exported);

      final result = await appState.importCharacterFile(tmp.path);
      expect(result.ok, isTrue);
      expect(result.cards.first.name, '往返测试');
      expect(result.cards.first.alternateGreetings, contains('备用'));
      // 导入产生了新的 id，不会覆盖原角色
      expect(result.cards.first.id, isNot('roundtrip'));
    });
  });
}


/// 从磁盘同步读取翻译文件（测试专用，绕开异步 asset 加载）。
class _FileAssetLoader extends AssetLoader {
  const _FileAssetLoader();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async {
    final name = locale.languageCode == 'en' ? 'en' : 'zh-CN';
    final file = File('$path/$name.json');
    if (!file.existsSync()) return <String, dynamic>{};
    return Map<String, dynamic>.from(jsonDecode(file.readAsStringSync()) as Map);
  }
}
