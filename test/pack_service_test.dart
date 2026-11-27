import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/lgdf/lgdf_validator.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/extensions.dart';
import 'package:soulforge/core/models/world_info.dart';
import 'package:soulforge/state/app_state.dart';
import 'package:soulforge/state/pack_service.dart';

import 'helpers/repo_factory.dart';

/// `.sfpack` 与 AppState 的集成测试。
void main() {
  late Directory tempDir;
  late AppState appState;
  late PackService service;
  late String privatePem;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sfpack_test_');
    appState = await buildAppState(tempDir.path);
    service = PackService(appState);
    privatePem = File('test/fixtures/private.pem').readAsStringSync();
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  CharacterCard buildCharacter({String id = 'test-char'}) => CharacterCard(
        id: id,
        name: '测试角色',
        description: '一段描述',
        firstMessage: '开场白',
        alternateGreetings: <String>['备用开场'],
        tags: <String>['test'],
        characterBook: WorldInfoBook(
          id: 'book1',
          name: '测试世界书',
          entries: <WorldInfoEntry>[
            WorldInfoEntry(id: '0', keys: <String>['龙'], content: '龙很古老。'),
          ],
        ),
      );

  group('导出到磁盘', () {
    test('写出 .sfpack 与 .sha256', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;

      final (packPath, shaPath) = await service.exportToDisk(
        character,
        '${tempDir.path}/out',
      );

      expect(File(packPath).existsSync(), isTrue);
      expect(File(shaPath).existsSync(), isTrue);
      expect(packPath, endsWith('.sfpack'));

      final bytes = File(packPath).readAsBytesSync();
      expect(bytes.length, greaterThan(500));
      // ZIP 魔数
      expect(bytes.sublist(0, 4), <int>[0x50, 0x4B, 0x03, 0x04]);

      final sha = File(shaPath).readAsStringSync();
      expect(sha.length, 64);
      expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(sha), isTrue);
    });

    test('导出的包能通过校验', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(character, '${tempDir.path}/out');

      final report = await service.validateFile(packPath);
      expect(report, isNotNull);
      expect(report!.hasFailure, isFalse,
          reason: report.failures.map((e) => e.message).join('; '));
    });

    test('签名包能通过校验且签名有效', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(
        character,
        '${tempDir.path}/out',
        privateKeyPem: privatePem,
      );

      final report = await service.validateFile(packPath);
      expect(report!.hasFailure, isFalse);
      final signItem = report.items.firstWhere((i) => i.step == 7);
      expect(signItem.level, CheckLevel.pass);
    });
  });

  group('导入', () {
    test('导入后角色出现在列表', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(character, '${tempDir.path}/out');

      // 清空状态模拟全新环境
      final freshDir = await Directory.systemTemp.createTemp('sfpack_fresh_');
      final freshState = await buildAppState(freshDir.path);
      final freshService = PackService(freshState);

      final outcome = await freshService.importFromFile(packPath);
      expect(outcome.ok, isTrue, reason: outcome.message);
      expect(freshState.characterList.length, 1);
      expect(freshState.characterList.first.name, '测试角色');
      expect(freshState.characterList.first.description, '一段描述');
      expect(freshState.characterList.first.alternateGreetings, contains('备用开场'));

      await freshDir.delete(recursive: true);
    });

    test('导入后世界书进入世界书库', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(character, '${tempDir.path}/out');

      final freshDir = await Directory.systemTemp.createTemp('sfpack_fresh_');
      final freshState = await buildAppState(freshDir.path);
      final freshService = PackService(freshState);

      final outcome = await freshService.importFromFile(packPath);
      expect(outcome.ok, isTrue);
      expect(freshState.worldList.isNotEmpty, isTrue);
      expect(outcome.worldIds, isNotEmpty);
      final book = freshState.worldList.first;
      expect(book.entries.length, 1);
      expect(book.entries.first.keys, contains('龙'));

      await freshDir.delete(recursive: true);
    });

    test('导入头像字节被保存', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(character, '${tempDir.path}/out');

      final freshDir = await Directory.systemTemp.createTemp('sfpack_fresh_');
      final freshState = await buildAppState(freshDir.path);
      final freshService = PackService(freshState);

      await freshService.importFromFile(packPath);
      final imported = freshState.characterList.first;
      final avatar = await freshState.characters.readAvatar(imported.id);
      expect(avatar, isNotNull);
      expect(avatar!.length, greaterThan(100));

      await freshDir.delete(recursive: true);
    });

    test('id 冲突时默认重命名', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(character, '${tempDir.path}/out');

      // 同一个 appState 再导入一次（原角色还在）
      final outcome = await service.importFromFile(packPath);
      expect(outcome.ok, isTrue);
      expect(outcome.renamed, isTrue);
      expect(appState.characterList.length, 2);
      expect(outcome.characterId, isNot('test-char'));
    });

    test('id 冲突时 skip 跳过', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(character, '${tempDir.path}/out');

      final outcome = await service.importFromFile(
        packPath,
        onConflict: ImportConflictPolicy.skip,
      );
      expect(outcome.ok, isFalse);
      expect(outcome.skipped, isTrue);
      expect(appState.characterList.length, 1);
    });

    test('id 冲突时 overwrite 覆盖', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(character, '${tempDir.path}/out');

      final outcome = await service.importFromFile(
        packPath,
        onConflict: ImportConflictPolicy.overwrite,
      );
      expect(outcome.ok, isTrue);
      expect(appState.characterList.length, 1);
      expect(appState.characterList.first.id, 'test-char');
    });

    test('世界书重名时追加后缀', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(character, '${tempDir.path}/out');

      // 已有同名世界书
      await appState.saveWorld(WorldInfoBook(id: 'existing', name: '测试世界书'));
      await service.importFromFile(packPath);

      final names = appState.worldList.map((w) => w.name).toList();
      expect(names.length, 2);
      expect(names.any((n) => n.contains('(2)')), isTrue);
    });

    test('带预设的包导入后预设可用', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(
        character,
        '${tempDir.path}/out',
        includePreset: true,
      );

      final freshDir = await Directory.systemTemp.createTemp('sfpack_fresh_');
      final freshState = await buildAppState(freshDir.path);
      final freshService = PackService(freshState);
      final before = freshState.presetList.length;

      final outcome = await freshService.importFromFile(packPath);
      expect(outcome.ok, isTrue);
      expect(freshState.presetList.length, greaterThan(before));
      expect(outcome.presetName, isNotNull);

      await freshDir.delete(recursive: true);
    });

    test('带正则的包导入后规则可用', () async {
      await appState.addCharacter(buildCharacter());
      await appState.saveRegex(RegexScript(
        id: 'r1',
        name: '测试正则',
        findRegex: '/abc/g',
        replaceString: 'xyz',
        placement: <RegexTarget>[RegexTarget.aiOutput],
      ));
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(
        character,
        '${tempDir.path}/out',
        includeRegex: true,
      );

      final freshDir = await Directory.systemTemp.createTemp('sfpack_fresh_');
      final freshState = await buildAppState(freshDir.path);
      final freshService = PackService(freshState);

      final outcome = await freshService.importFromFile(packPath);
      expect(outcome.ok, isTrue);
      expect(outcome.regexCount, greaterThan(0));
      expect(freshState.regexList.isNotEmpty, isTrue);

      await freshDir.delete(recursive: true);
    });

    test('严格签名模式拒绝未签名的包', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(character, '${tempDir.path}/out');

      final outcome = await service.importFromFile(
        packPath,
        verifySignatureStrict: true,
      );
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('签名'));
    });

    test('严格签名模式接受有效签名的包', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final (packPath, _) = await service.exportToDisk(
        character,
        '${tempDir.path}/out',
        privateKeyPem: privatePem,
      );

      final freshDir = await Directory.systemTemp.createTemp('sfpack_fresh_');
      final freshState = await buildAppState(freshDir.path);
      final outcome = await PackService(freshState).importFromFile(
        packPath,
        verifySignatureStrict: true,
      );
      expect(outcome.ok, isTrue, reason: outcome.message);
      expect(outcome.signatureValid, isTrue);

      await freshDir.delete(recursive: true);
    });

    test('损坏的包被拒绝', () async {
      final badFile = File('${tempDir.path}/bad.sfpack');
      await badFile.writeAsBytes(<int>[1, 2, 3, 4, 5, 6, 7, 8]);

      final outcome = await service.importFromFile(badFile.path);
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('ZIP'));
    });

    test('不存在的文件返回失败', () async {
      final outcome = await service.importFromFile('${tempDir.path}/nope.sfpack');
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('不存在'));
    });

    test('篡改内容后被校验拦截', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      await service.exportToDisk(character, '${tempDir.path}/out');

      // 重新打包但破坏头像字节
      final result = await service.exportCharacter(character);
      final project = result.project.copy();
      project.put('assets/images/avatar.png', Uint8List.fromList(<int>[9, 9, 9]));
      final tampered = project.toZipBytes();

      final outcome = await service.importFromBytes(tampered);
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('校验失败'));
    });
  });

  group('批量导入', () {
    test('导入目录下所有 .sfpack', () async {
      await appState.addCharacter(buildCharacter(id: 'a'));
      await appState.addCharacter(CharacterCard(id: 'b', name: '第二个角色'));

      final outDir = '${tempDir.path}/batch';
      for (final c in appState.characterList) {
        await service.exportToDisk(c, outDir);
      }

      final freshDir = await Directory.systemTemp.createTemp('sfpack_fresh_');
      final freshState = await buildAppState(freshDir.path);
      final outcomes = await PackService(freshState).importDirectory(outDir);

      expect(outcomes.length, 2);
      expect(outcomes.every((o) => o.ok), isTrue);
      expect(freshState.characterList.length, 2);

      await freshDir.delete(recursive: true);
    });

    test('空目录返回提示', () async {
      final emptyDir = Directory('${tempDir.path}/empty')..createSync();
      final outcomes = await service.importDirectory(emptyDir.path);
      expect(outcomes.length, 1);
      expect(outcomes.first.ok, isFalse);
      expect(outcomes.first.message, contains('没有'));
    });
  });

  group('端到端', () {
    test('完整流程：建角色 → 导出 → 导入新环境 → 内容一致', () async {
      final original = buildCharacter(id: 'e2e');
      await appState.addCharacter(original);
      final saved = appState.characterById('e2e')!;

      final (packPath, _) = await service.exportToDisk(
        saved,
        '${tempDir.path}/e2e',
        privateKeyPem: privatePem,
      );

      final freshDir = await Directory.systemTemp.createTemp('sfpack_e2e_');
      final freshState = await buildAppState(freshDir.path);
      final outcome = await PackService(freshState).importFromFile(
        packPath,
        verifySignatureStrict: true,
      );

      expect(outcome.ok, isTrue, reason: outcome.message);
      final imported = freshState.characterList.first;
      expect(imported.name, saved.name);
      expect(imported.description, saved.description);
      expect(imported.firstMessage, saved.firstMessage);
      expect(imported.tags, saved.tags);
      expect(freshState.worldList.length, 1);
      expect(freshState.worldList.first.entries.first.keys, contains('龙'));

      await freshDir.delete(recursive: true);
    });

    test('导出结果可被独立校验器接受', () async {
      await appState.addCharacter(buildCharacter());
      final character = appState.characterList.first;
      final result = await service.exportCharacter(character, privateKeyPem: privatePem);

      final report = LgdfValidator(appVersion: PackService.appVersion)
          .validate(result.project);
      expect(report.hasFailure, isFalse);
      expect(report.passCount, greaterThanOrEqualTo(10));
      expect(report.failCount, 0);
    });
  });
}
