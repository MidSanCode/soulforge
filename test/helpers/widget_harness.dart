import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/i18n/app_locale.dart';
import 'package:soulforge/ui/theme.dart';

/// 测试用的应用外壳：包一层 EasyLocalization + MaterialApp。
///
/// 语言资源直接读磁盘（同步），绕开 rootBundle 的异步加载——
/// `testWidgets` 跑在 FakeAsync 里，真实的异步 Future 不会自己完成。
Widget wrapApp(Widget child) {
  return EasyLocalization(
    supportedLocales: AppLocale.supported,
    assetLoader: const FileAssetLoader(),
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
}

class FileAssetLoader extends AssetLoader {
  const FileAssetLoader();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async {
    final name = locale.languageCode == 'en' ? 'en' : 'zh-CN';
    final file = File('$path/$name.json');
    if (!file.existsSync()) return <String, dynamic>{};
    return Map<String, dynamic>.from(jsonDecode(file.readAsStringSync()) as Map);
  }
}

/// 把测试窗口设成指定逻辑尺寸。
void useScreenSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}
