import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/app_info.dart';
import 'package:soulforge/state/app_state.dart';
import 'package:soulforge/ui/home_shell.dart';

import 'helpers/repo_factory.dart';
import 'helpers/widget_harness.dart' show wrapApp;

/// 「关于」页与设置页页脚的**内容**断言。
///
/// 为什么不只靠截图：golden 只能证明「像素变了」，证明不了「显示的是对的
/// 版本号」。这里直接查文本，锁住真正要保证的东西。
void main() {
  late Directory tempDir;
  late AppState appState;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('about_test_');
    appState = await buildAppState(tempDir.path);
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// 进入设置页并滚到底（页脚在那里）。
  Future<void> openSettingsBottom(WidgetTester tester) async {
    await tester.pumpWidget(wrapApp(HomeShell(appState: appState)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('设置').last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('设置页底部显示「MidSanCode 出品」与真实版本号', (tester) async {
    await openSettingsBottom(tester);

    expect(find.text('MidSanCode 出品'), findsOneWidget);
    expect(find.text('关于'), findsOneWidget);

    // 版本号来自 AppInfo，不是写死的字面量
    expect(
      find.textContaining('v${AppInfo.version}'),
      findsOneWidget,
      reason: '页脚版本号应当来自 AppInfo',
    );
  });

  testWidgets('关于页列出所有关键信息', (tester) async {
    await openSettingsBottom(tester);
    await tester.tap(find.text('关于'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('关于 SoulForge'), findsOneWidget);

    // 每个标签都该出现
    for (final label in <String>['版本', '构建号', '包名', '平台', '出品', '仓库']) {
      expect(find.text(label), findsWidgets, reason: '缺少「$label」这一行');
    }

    // 关键值也要真的显示出来，不能只有标签
    expect(find.text(AppInfo.version), findsWidgets);
    expect(find.text(AppInfo.packageName), findsOneWidget);
    expect(find.text(AppInfo.repository), findsOneWidget);
    expect(find.text('MidSanCode'), findsWidgets);

    // 复制按钮存在（用户反馈问题时要用）
    expect(find.text('复制信息'), findsOneWidget);
  });

  testWidgets('关于页可以关闭', (tester) async {
    await openSettingsBottom(tester);
    await tester.tap(find.text('关于'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('关于 SoulForge'), findsOneWidget);

    await tester.tap(find.text('关闭'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('关于 SoulForge'), findsNothing);
  });
}
