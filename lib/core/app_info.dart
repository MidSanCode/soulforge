/// 应用元信息（关于页面用）。
///
/// ## 为什么不用 package_info_plus
///
/// 那个包靠平台通道读安装包元数据，代价是：
/// - Web 端读不到（要额外走 manifest.json）；
/// - `flutter test` 里没有平台通道，全部返回 null；
/// - 六个平台各有一套实现，行为不一致。
///
/// 这里改成**编译期注入**：CI 在构建时用 `--dart-define` 把版本号塞进来，
/// 本地开发用下面的默认值。好处是任何环境（含测试、Web）都拿得到同一个值，
/// 而且不增加依赖。
///
/// CI 注入方式见 `.github/workflows/build.yml`：
/// ```text
/// --dart-define=SF_VERSION=1.2.3 --dart-define=SF_BUILD=42
/// ```
library;

import 'package:flutter/foundation.dart';

/// 应用元信息。全部是编译期常量，没有 IO，可以随便调。
class AppInfo {
  const AppInfo._();

  /// 语义版本号，例如 `1.0.0`。
  ///
  /// CI 会从 `pubspec.yaml` 的 `version: 1.0.0+1` 里拆出来注入；
  /// 本地开发没有注入时退回这里写死的值。
  static const String version = String.fromEnvironment(
    'SF_VERSION',
    defaultValue: '1.0.0',
  );

  /// 构建号（pubspec 里 `+` 后面那部分）。
  ///
  /// 本地开发时显示 `dev`，一眼能看出「这不是 CI 出的包」。
  static const String buildNumber = String.fromEnvironment(
    'SF_BUILD',
    defaultValue: 'dev',
  );

  /// 提交短哈希。CI 注入，本地为空。
  static const String commit = String.fromEnvironment('SF_COMMIT');

  /// 构建渠道：`ci`（GitHub Actions）或 `local`。
  static const String channel = String.fromEnvironment(
    'SF_CHANNEL',
    defaultValue: 'local',
  );

  /// 包名 / 应用 ID。
  ///
  /// 与 `android/app/build.gradle.kts` 的 `applicationId`、
  /// Windows `Runner.rc` 的 `CompanyName` 保持一致。
  /// 改这里要同步改那两处，否则「关于」页会骗人。
  static const String packageName = 'com.midsancode.soulforge';

  /// 出品方。
  static const String vendor = 'MidSanCode';

  /// 项目主页与仓库。
  static const String homepage = 'https://github.com/midsancode/soulforge';
  static const String repository = 'https://github.com/midsancode/soulforge';
  static const String issues = 'https://github.com/midsancode/soulforge/issues';

  /// 版本号 + 构建号，例如 `1.0.0 (dev)`。
  static String get displayVersion =>
      buildNumber == 'dev' ? '$version (dev)' : '$version+$buildNumber';

  /// 当前运行平台的人类可读名字。
  ///
  /// 不用 `Platform.operatingSystem`：那是 `dart:io`，Web 端编译不过。
  /// `kIsWeb` + `defaultTargetPlatform` 在两端都能用。
  static String get platformLabel {
    if (kIsWeb) return 'Web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'Android',
      TargetPlatform.iOS => 'iOS',
      TargetPlatform.windows => 'Windows',
      TargetPlatform.macOS => 'macOS',
      TargetPlatform.linux => 'Linux',
      TargetPlatform.fuchsia => 'Fuchsia',
    };
  }

  /// 是否是正式构建（CI 注入过版本号）。
  static bool get isReleaseBuild => channel == 'ci';

  /// 「关于」页要展示的键值对。顺序即显示顺序。
  static List<({String label, String value})> get rows => <({String label, String value})>[
        (label: '版本', value: version),
        (label: '构建号', value: buildNumber),
        (label: '渠道', value: isReleaseBuild ? '正式构建' : '本地开发'),
        if (commit.isNotEmpty) (label: '提交', value: commit),
        (label: '包名', value: packageName),
        (label: '平台', value: platformLabel),
        (label: '出品', value: vendor),
        (label: '仓库', value: repository),
        (label: '问题反馈', value: issues),
      ];
}
