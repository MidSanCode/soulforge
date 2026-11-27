import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/io/store_factory_io.dart';

void main() {
  group('旧包名数据目录推导', () {
    // 包名从 com.soulforge 改成 com.midsancode.soulforge 后，
    // path_provider 在 Windows 上返回的目录跟着 CompanyName 变了，
    // 这里算的是「老数据躺在哪」，算错就等于用户数据全丢。
    const roaming = r'C:\Users\alice\AppData\Roaming';
    const newRoot = '$roaming\\com.midsancode\\soulforge\\SoulForge';
    const legacyRoot = '$roaming\\com.soulforge\\soulforge\\SoulForge';

    test('从新根目录推出旧根目录', () {
      expect(computeLegacyDataRoot(newRoot), legacyRoot);
    });

    test('盘符根目录不会被当成 APPDATA', () {
      expect(computeLegacyDataRoot(r'C:\SoulForge'), isNull);
      expect(computeLegacyDataRoot('SoulForge'), isNull);
    });

    test('正斜杠路径也能处理', () {
      expect(
        computeLegacyDataRoot('$roaming/com.midsancode/soulforge/SoulForge'),
        legacyRoot,
      );
    });

    test('用户目录名里有空格', () {
      const spaced = r'C:\Users\Zhang San\AppData\Roaming';
      expect(
        computeLegacyDataRoot('$spaced\\com.midsancode\\soulforge\\SoulForge'),
        '$spaced\\com.soulforge\\soulforge\\SoulForge',
      );
    });
  });

  group('数据搬迁（真实文件系统）', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('legacy_migrate_');
    });

    tearDown(() async {
      if (temp.existsSync()) await temp.delete(recursive: true);
    });

    /// 造出 `<temp>\<company>\soulforge\SoulForge` 这一层结构。
    Directory rootOf(String company) => Directory(
          '${temp.path}${Platform.pathSeparator}$company'
          '${Platform.pathSeparator}soulforge'
          '${Platform.pathSeparator}SoulForge',
        );

    test('旧目录存在时整棵复制到新位置，旧目录保留', () async {
      if (!Platform.isWindows) return; // 搬迁只在 Windows 上启用

      final legacy = rootOf('com.soulforge');
      await Directory('${legacy.path}/characters').create(recursive: true);
      await File('${legacy.path}/characters/a.json')
          .writeAsString('{"name":"艾莉丝"}');
      await File('${legacy.path}/settings.json').writeAsString('{"language":"zh"}');

      final newRoot = rootOf('com.midsancode').path;
      await migrateLegacyDataRoot(newRoot);

      expect(File('$newRoot/characters/a.json').existsSync(), isTrue);
      expect(await File('$newRoot/settings.json').readAsString(),
          contains('language'));
      // 只复制不删除：旧目录必须还在
      expect(Directory(legacy.path).existsSync(), isTrue);
      // 临时目录不能残留
      expect(Directory('$newRoot.migrating').existsSync(), isFalse);
    });

    test('新目录已存在时不动它（避免掺数据）', () async {
      if (!Platform.isWindows) return;

      final legacy = rootOf('com.soulforge');
      await legacy.create(recursive: true);
      await File('${legacy.path}/settings.json').writeAsString('old');

      final newRoot = rootOf('com.midsancode').path;
      await Directory(newRoot).create(recursive: true);
      await File('$newRoot/settings.json').writeAsString('new');

      await migrateLegacyDataRoot(newRoot);

      expect(await File('$newRoot/settings.json').readAsString(), 'new');
    });

    test('没有旧目录时什么也不做', () async {
      if (!Platform.isWindows) return;

      final newRoot = rootOf('com.midsancode').path;
      await migrateLegacyDataRoot(newRoot);
      expect(Directory(newRoot).existsSync(), isFalse);
    });
  });
}
