import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/app_info.dart';

/// 「关于」页的信息来源。
///
/// 这些值是编译期常量，测试里拿到的是**默认值**（没有 --dart-define）。
/// 重点不是断言具体版本号，而是锁住「结构完整、不返回空、格式统一」——
/// 以前设置页把 `v1.0.0` 写死，发版后永远对不上，这类问题要从根上堵住。
void main() {
  group('AppInfo', () {
    test('版本号与构建号都不为空', () {
      expect(AppInfo.version, isNotEmpty);
      expect(AppInfo.buildNumber, isNotEmpty);
    });

    test('本地开发时构建号是 dev，一眼能认出不是 CI 包', () {
      // 测试环境没有 --dart-define，channel 默认 local
      expect(AppInfo.channel, 'local');
      expect(AppInfo.isReleaseBuild, isFalse);
      expect(AppInfo.buildNumber, 'dev');
    });

    test('displayVersion 在本地带 (dev) 标记', () {
      expect(AppInfo.displayVersion, '${AppInfo.version} (dev)');
    });

    test('包名与出品方固定', () {
      expect(AppInfo.packageName, 'com.midsancode.soulforge');
      expect(AppInfo.vendor, 'MidSanCode');
    });

    test('仓库与反馈地址是合法 https', () {
      for (final url in <String>[
        AppInfo.homepage,
        AppInfo.repository,
        AppInfo.issues,
      ]) {
        final uri = Uri.tryParse(url);
        expect(uri, isNotNull, reason: '$url 不是合法 URL');
        expect(uri!.scheme, 'https');
        expect(uri.host, 'github.com');
      }
    });

    test('platformLabel 在当前平台有值', () {
      expect(AppInfo.platformLabel, isNotEmpty);
      // 测试跑在 Dart VM 上，不是 Web
      expect(AppInfo.platformLabel, isNot('Web'));
    });

    test('rows 覆盖所有关键字段且无空值', () {
      final rows = AppInfo.rows;
      final labels = rows.map((r) => r.label).toList();

      expect(labels, contains('版本'));
      expect(labels, contains('构建号'));
      expect(labels, contains('包名'));
      expect(labels, contains('平台'));
      expect(labels, contains('出品'));
      expect(labels, contains('仓库'));

      for (final row in rows) {
        expect(row.label, isNotEmpty);
        expect(row.value, isNotEmpty, reason: '${row.label} 的值为空');
      }
    });

    test('本地构建不显示空的提交行', () {
      // 提交哈希只在 CI 注入；为空时这一行干脆不出现，
      // 而不是显示一个空值让用户以为坏了
      final hasCommit = AppInfo.commit.isNotEmpty;
      final hasCommitRow = AppInfo.rows.any((r) => r.label == '提交');
      expect(hasCommitRow, hasCommit);
    });

    test('rows 顺序稳定（版本在最前，仓库类在最后）', () {
      final rows = AppInfo.rows;
      expect(rows.first.label, '版本');
      expect(rows.last.label, '问题反馈');
    });
  });
}
