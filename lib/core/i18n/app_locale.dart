import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// 语言配置。
///
/// 设置里只存 `zh` / `en` 这样的短码（`AppSettings.language`），
/// 到界面层再映射成 [Locale]，这样配置文件不会和 Flutter 的类型耦合。
class AppLocale {
  const AppLocale._();

  static const String assetPath = 'assets/translations';

  static const Locale zhCN = Locale('zh', 'CN');
  static const Locale en = Locale('en');

  static const List<Locale> supported = <Locale>[zhCN, en];

  /// 从设置里的语言码得到 [Locale]。
  static Locale forCode(String? code) {
    final normalized = (code ?? 'zh').toLowerCase();
    return normalized.startsWith('en') ? en : zhCN;
  }

  /// 从 [Locale] 得到设置里要存的短码。
  static String codeOf(Locale locale) {
    return locale.languageCode.toLowerCase().startsWith('en') ? 'en' : 'zh';
  }

  /// 语言在界面上显示的名字（用各自的语言写，方便用户认出来）。
  static String displayName(Locale locale) {
    return locale.languageCode.startsWith('en') ? 'English' : '简体中文';
  }
}

/// 翻译的快捷入口：`context.tr('usage.title')`。
extension AppTranslate on BuildContext {
  String t(String key, {List<String>? args}) => tr(key, args: args);
}
