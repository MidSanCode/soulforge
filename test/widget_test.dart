import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/chat.dart';
import 'package:soulforge/ui/theme.dart';
import 'package:soulforge/ui/widgets/avatar.dart';
import 'package:soulforge/ui/widgets/common.dart';

void main() {
  testWidgets('CharacterAvatar 在无图片时回退到首字母', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: SoulForgeTheme.dark(),
        home: Scaffold(
          body: CharacterAvatar(
            loader: () async => null,
            name: '艾莉娅',
            size: 64,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('艾'), findsOneWidget);
  });

  testWidgets('CharacterAvatar 使用图片字节', (tester) async {
    final bytes = Uint8List.fromList(<int>[0]);
    await tester.pumpWidget(
      MaterialApp(
        theme: SoulForgeTheme.dark(),
        home: Scaffold(
          body: CharacterAvatar(
            loader: () async => bytes,
            name: 'Test',
            size: 64,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 字节非法，应回退到首字母而不是崩溃
    expect(find.text('T'), findsOneWidget);
  });

  testWidgets('EmptyState 渲染标题与按钮', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: SoulForgeTheme.dark(),
        home: Scaffold(
          body: EmptyState(
            icon: Icons.inbox,
            title: '空空如也',
            message: '这里什么都没有',
            actionLabel: '新建',
            onAction: () => tapped = true,
          ),
        ),
      ),
    );
    expect(find.text('空空如也'), findsOneWidget);
    expect(find.text('这里什么都没有'), findsOneWidget);

    await tester.tap(find.text('新建'));
    await tester.pump();
    expect(tapped, isTrue);
  });

  testWidgets('PersonaAvatar 显示首字母', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: SoulForgeTheme.dark(),
        home: const Scaffold(body: PersonaAvatar(name: '小明')),
      ),
    );
    expect(find.text('小'), findsOneWidget);
  });

  test('角色卡摘要截断', () {
    final card = CharacterCard(
      id: 'c',
      name: '测试',
      description: 'x' * 200,
    );
    expect(card.summary.length, lessThanOrEqualTo(121));
    expect(card.summary.endsWith('…'), isTrue);
  });

  test('ChatSession displayTitle 回退到角色名', () {
    final chat = ChatSession(id: '1', characterId: 'c', characterName: '艾莉娅');
    expect(chat.displayTitle, '艾莉娅');

    final empty = ChatSession(id: '2', characterId: 'c');
    expect(empty.displayTitle, '未命名对话');
  });
}
