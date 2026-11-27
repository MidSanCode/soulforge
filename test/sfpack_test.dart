import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/lgdf/lgdf.dart';
import 'package:soulforge/core/lgdf/lgdf_models.dart';
import 'package:soulforge/core/lgdf/lgdf_project.dart';
import 'package:soulforge/core/lgdf/lgdf_validator.dart';
import 'package:soulforge/core/lgdf/rsa_signature.dart';
import 'package:soulforge/core/lgdf/sfpack_codec.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/extensions.dart';
import 'package:soulforge/core/models/preset.dart';
import 'package:soulforge/core/models/world_info.dart';

void main() {
  late String privatePem;

  setUpAll(() {
    privatePem = File('test/fixtures/private.pem').readAsStringSync();
  });

  /// 构造一个内容完整的测试角色。
  CharacterCard buildCharacter() {
    return CharacterCard(
      id: 'lyra',
      name: '莱拉',
      description: '灰烬港最年轻的引航员。银灰色短发，左眼下方有一道旧疤。',
      personality: '克制、敏锐、嘴硬心软。',
      scenario: '灰烬港的雨夜。',
      firstMessage: '莱拉没有回头，只是把烟按灭在栏杆上。',
      alternateGreetings: <String>['引航员小屋的门开了条缝。'],
      messageExample: '<START>\n{{user}}: 你好\n{{char}}: 嗯。',
      creatorNotes: '示例角色。',
      tags: <String>['奇幻', '冒险'],
      creator: 'SoulForge',
      characterVersion: '1.0',
      characterBook: WorldInfoBook(
        id: 'lyra-book',
        name: '灰烬港',
        entries: <WorldInfoEntry>[
          WorldInfoEntry(
            id: '0',
            comment: '灰烬港',
            keys: <String>['灰烬港', '港口'],
            content: '灰烬港是南境最大的自由港。',
            order: 600,
          ),
        ],
      ),
    );
  }

  group('Lgdf 工具', () {
    test('规范化 JSON 键按字母序', () {
      final result = Lgdf.canonicalJson(<String, dynamic>{
        'zebra': 1,
        'alpha': 2,
        'nested': <String, dynamic>{'z': 1, 'a': 2},
      });
      expect(result, '{"alpha":2,"nested":{"a":2,"z":1},"zebra":1}');
    });

    test('规范化 JSON 无空白', () {
      final result = Lgdf.canonicalJson(<String, dynamic>{'a': <int>[1, 2, 3]});
      expect(result, '{"a":[1,2,3]}');
      expect(result.contains(' '), isFalse);
    });

    test('规范化 JSON 处理中文与转义', () {
      final result = Lgdf.canonicalJson(<String, dynamic>{'name': '莱拉"引号"'});
      expect(result, contains('莱拉'));
      expect(result, contains(r'\"'));
    });

    test('zip-slip 路径被拒绝', () {
      expect(Lgdf.isSafeEntryPath('assets/images/a.png'), isTrue);
      expect(Lgdf.isSafeEntryPath('../etc/passwd'), isFalse);
      expect(Lgdf.isSafeEntryPath('assets/../../etc/passwd'), isFalse);
      expect(Lgdf.isSafeEntryPath('/absolute/path'), isFalse);
      expect(Lgdf.isSafeEntryPath(r'assets\windows\path'), isFalse);
      expect(Lgdf.isSafeEntryPath('C:/windows/system32'), isFalse);
      expect(Lgdf.isSafeEntryPath('assets/./a.png'), isFalse);
      expect(Lgdf.isSafeEntryPath(''), isFalse);
    });

    test('路径规范化', () {
      expect(Lgdf.normalizePath('/assets/a.png'), 'assets/a.png');
      expect(Lgdf.normalizePath('./assets/a.png'), 'assets/a.png');
      expect(Lgdf.normalizePath(r'assets\a.png'), 'assets/a.png');
      expect(Lgdf.normalizePath('assets//a.png'), 'assets/a.png');
    });

    test('版本比较', () {
      expect(Lgdf.compareVersions('1.0.0', '1.0.0'), 0);
      expect(Lgdf.compareVersions('1.0.0', '1.0.1'), -1);
      expect(Lgdf.compareVersions('1.2.0', '1.10.0'), -1);
      expect(Lgdf.compareVersions('2.0.0', '1.9.9'), 1);
      expect(Lgdf.compareVersions('1.0', '1.0.0'), 0);
    });

    test('slugify 处理 ASCII 与中文', () {
      expect(Lgdf.slugify('Lyra'), 'lyra');
      expect(Lgdf.slugify('Sir Galahad'), 'sir-galahad');
      expect(Lgdf.slugify('test_name'), 'test_name');
      // 中文退化为稳定哈希
      final a = Lgdf.slugify('莱拉');
      final b = Lgdf.slugify('莱拉');
      expect(a, b);
      expect(a, startsWith('char-'));
      expect(RegExp(r'^[a-z0-9_-]+$').hasMatch(a), isTrue);
      // 不同中文名不同哈希
      expect(Lgdf.slugify('艾莉娅'), isNot(a));
    });

    test('扩展名推断类型与 MIME', () {
      expect(Lgdf.typeForExtension('png'), 'image');
      expect(Lgdf.typeForExtension('.mp3'), 'audio');
      expect(Lgdf.typeForExtension('md'), 'text');
      expect(Lgdf.typeForExtension('xyz'), 'binary');
      expect(Lgdf.mimeForExtension('png'), 'image/png');
      expect(Lgdf.mimeForExtension('json'), 'application/json');
    });
  });

  group('LgdfProject', () {
    test('读写文件与 JSON', () {
      final project = LgdfProject();
      project.putString('spec/a.json', '{"x":1}');
      expect(project.getString('spec/a.json'), '{"x":1}');
      expect(project.getJson('spec/a.json')?['x'], 1);
      expect(project.has('spec/a.json'), isTrue);
      expect(project.listUnder('spec').length, 1);
    });

    test('元数据路径映射', () {
      expect(
        LgdfProject.metadataPathFor('assets/images/a.png'),
        'metadata/images/a.png.json',
      );
      expect(
        LgdfProject.assetPathForMetadata('metadata/images/a.png.json'),
        'assets/images/a.png',
      );
      expect(LgdfProject.assetPathForMetadata('metadata/bad.txt'), isNull);
    });

    test('PNG 尺寸读取', () {
      // 构造一个最小的 PNG 头：签名 + IHDR
      final bytes = BytesBuilder();
      bytes.add(<int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      bytes.add(<int>[0, 0, 0, 13]); // 长度 13
      bytes.add(latin1.encode('IHDR'));
      bytes.add(<int>[0, 0, 0x01, 0x90]); // width 400
      bytes.add(<int>[0, 0, 0x01, 0x90]); // height 400
      bytes.add(<int>[8, 2, 0, 0, 0]);
      bytes.add(<int>[0, 0, 0, 0]); // CRC 占位

      final dims = LgdfProject.pngDimensions(bytes.toBytes());
      expect(dims, isNotNull);
      expect(dims!.$1, 400);
      expect(dims.$2, 400);
    });

    test('非 PNG 返回 null', () {
      expect(LgdfProject.pngDimensions(Uint8List.fromList(<int>[1, 2, 3])), isNull);
    });

    test('registry 重建包含元数据', () {
      final project = LgdfProject();
      project.put('assets/images/avatar.png', <int>[1, 2, 3, 4]);
      project.putString('assets/texts/note.txt', 'hello');
      project.rebuildRegistry(createdTime: 1700000000);

      expect(project.registry, isNotNull);
      expect(project.registry!.registeredFiles.length, 2);
      expect(project.registry!.registeredFiles, contains('assets/images/avatar.png'));
      expect(project.metadata.length, 2);
      expect(project.metadata['assets/texts/note.txt']!.type, 'text');
      expect(project.metadata['assets/texts/note.txt']!.encoding, 'utf-8');
    });

    test('ZIP 往返保持内容', () {
      final project = LgdfProject();
      project.putString('info.json', '{"format":"lgdf"}');
      project.putString('spec/character.json', '{"name":"A"}');
      project.put('assets/images/avatar.png', <int>[0x89, 0x50, 0x4E, 0x47]);

      final zip = project.toZipBytes();
      expect(zip.length, greaterThan(0));
      // ZIP 魔数
      expect(zip.sublist(0, 4), <int>[0x50, 0x4B, 0x03, 0x04]);

      final restored = LgdfProject.fromZipBytes(zip);
      expect(restored.getString('info.json'), '{"format":"lgdf"}');
      expect(restored.get('assets/images/avatar.png')!.length, 4);
    });

    test('非 ZIP 字节抛异常', () {
      expect(
        () => LgdfProject.fromZipBytes(Uint8List.fromList(<int>[1, 2, 3, 4, 5])),
        throwsA(isA<LgdfFormatException>()),
      );
    });
  });

  group('SfPackCodec 打包', () {
    test('打包生成完整目录结构', () {
      final result = SfPackCodec.build(PackSource(character: buildCharacter()));
      final project = result.project;

      expect(project.has('info.json'), isTrue);
      expect(project.has('registry.json'), isTrue);
      expect(project.has('spec/character.json'), isTrue);
      expect(project.has('spec/overview.md'), isTrue);
      expect(project.has('assets/images/avatar.png'), isTrue);
      expect(project.has('metadata/images/avatar.png.json'), isTrue);
      expect(project.has('spec/worlds'), isFalse); // 是目录不是文件
      expect(project.listUnder('spec/worlds').isNotEmpty, isTrue);

      expect(result.fileName, endsWith('.sfpack'));
      expect(result.digest.length, 64); // SHA-256 十六进制
    });

    test('info.json 包含 soulforge profile', () {
      final result = SfPackCodec.build(PackSource(character: buildCharacter()));
      final info = result.project.info!;

      expect(info.format, 'lgdf');
      expect(info.minSdk, 1);
      expect(info.displayName, '莱拉');
      expect(info.name, matches(RegExp(r'^[a-z0-9_-]+$')));

      final sf = info.soulforge!;
      expect(sf.profile, 'character-pack');
      expect(sf.profileVersion, 1);
      expect(sf.characterId, 'lyra');
      expect(sf.entry, 'spec/character.json');
      expect(sf.worlds, isNotEmpty);
      expect(sf.avatar, 'assets/images/avatar.png');
    });

    test('内嵌世界书被导出为独立文件', () {
      final character = buildCharacter();
      final result = SfPackCodec.build(PackSource(character: character));
      final worldFiles = result.project.listUnder('spec/worlds');
      expect(worldFiles.length, 1);

      final worldJson = result.project.getJson(worldFiles.first)!;
      // ST 扁平格式：顶层键是条目
      expect(worldJson.keys.any((k) => worldJson[k] is Map), isTrue);
    });

    test('额外世界书按顺序导出', () {
      final extra = WorldInfoBook(
        id: 'extra',
        name: 'Factions',
        entries: <WorldInfoEntry>[
          WorldInfoEntry(id: '0', keys: <String>['公会'], content: '公会是…'),
        ],
      );
      final result = SfPackCodec.build(
        PackSource(character: buildCharacter(), worlds: <WorldInfoBook>[extra]),
      );
      final sf = result.project.info!.soulforge!;
      expect(sf.worlds.length, 2);
      expect(sf.worlds.first, contains('factions'));
    });

    test('预设与正则与快捷回复被包含', () {
      final result = SfPackCodec.build(PackSource(
        character: buildCharacter(),
        preset: buildDefaultPreset(id: 'p1'),
        regexScripts: <RegexScript>[
          RegexScript(id: 'r1', name: '测试', findRegex: '/a/g', replaceString: 'b'),
        ],
        quickReplies: <QuickReply>[
          QuickReply(id: 'q1', label: '继续', message: '/continue'),
        ],
      ));
      final sf = result.project.info!.soulforge!;
      expect(sf.preset, 'spec/preset.json');
      expect(sf.regex, 'spec/regex.json');
      expect(sf.quickReplies, 'spec/quickreplies.json');
      expect(result.project.has('spec/preset.json'), isTrue);
    });

    test('签名后 author_sign 存在且可验证', () {
      final result = SfPackCodec.build(
        PackSource(character: buildCharacter()),
        privateKeyPem: privatePem,
      );
      final sign = result.project.info!.authorSign;
      expect(sign, isNotNull);
      expect(sign!.algorithm, 'RSA-SHA256');
      expect(sign.publicKey, contains('BEGIN PUBLIC KEY'));
      expect(sign.signature.isNotEmpty, isTrue);

      // 独立验证
      final payload = Lgdf.canonicalJson(
        result.project.info!.signingPayload(result.project.registry!.registeredFiles),
      );
      final verifyResult = _verifyWith(payload, sign.signature, sign.publicKey);
      expect(verifyResult, isTrue);
    });
  });

  group('校验器', () {
    test('合法包校验通过', () {
      final result = SfPackCodec.build(PackSource(character: buildCharacter()));
      final report = LgdfValidator().validate(result.project);

      expect(report.hasFailure, isFalse, reason: report.failures.map((e) => e.message).join('; '));
      expect(report.passCount, greaterThan(8));
    });

    test('签名包校验通过且签名有效', () {
      final result = SfPackCodec.build(
        PackSource(character: buildCharacter()),
        privateKeyPem: privatePem,
      );
      final report = LgdfValidator().validate(result.project);
      expect(report.hasFailure, isFalse);

      final signItem = report.items.firstWhere((i) => i.step == 7);
      expect(signItem.level, CheckLevel.pass);
      expect(signItem.message, contains('有效'));
    });

    test('篡改资源后哈希校验失败', () {
      final result = SfPackCodec.build(PackSource(character: buildCharacter()));
      final project = result.project.copy();
      // 改动头像字节但不更新元数据
      project.put('assets/images/avatar.png', <int>[0, 1, 2, 3]);

      final report = LgdfValidator().validate(project);
      expect(report.hasFailure, isTrue);
      final hashItem = report.items.firstWhere(
        (i) => i.step == 5 && i.message.contains('SHA-256'),
      );
      expect(hashItem.level, CheckLevel.fail);
    });

    test('缺少 info.json 立即失败', () {
      final project = LgdfProject();
      project.putString('spec/character.json', '{}');
      final report = LgdfValidator().validate(project);
      expect(report.hasFailure, isTrue);
      expect(report.items.first.step, 1);
    });

    test('format 不对立即失败', () {
      final project = LgdfProject();
      project.putString('info.json', '{"format":"other","min_sdk":1,"name":"x"}');
      final report = LgdfValidator().validate(project);
      expect(report.hasFailure, isTrue);
      expect(report.firstFailure!.message, contains('format'));
    });

    test('min_sdk 过高立即失败', () {
      final result = SfPackCodec.build(PackSource(character: buildCharacter()));
      final project = result.project.copy();
      final info = project.info!;
      info.minSdk = 99;
      project.writeInfo(info);

      final report = LgdfValidator().validate(project);
      expect(report.hasFailure, isTrue);
      expect(report.firstFailure!.message, contains('99'));
    });

    test('未签名只警告不阻断', () {
      final result = SfPackCodec.build(PackSource(character: buildCharacter()));
      final report = LgdfValidator().validate(result.project);
      expect(report.hasFailure, isFalse);
      final signItem = report.items.firstWhere((i) => i.step == 7);
      expect(signItem.level, CheckLevel.warn);
    });

    test('游离资源被检出', () {
      final result = SfPackCodec.build(PackSource(character: buildCharacter()));
      final project = result.project.copy();
      project.put('assets/images/orphan.png', <int>[1, 2, 3]);

      final report = LgdfValidator().validate(project);
      expect(report.hasFailure, isTrue);
      final mirrorItem = report.items.firstWhere((i) => i.step == 6);
      expect(mirrorItem.level, CheckLevel.fail);
    });

    test('版本要求过高时失败', () {
      final result = SfPackCodec.build(PackSource(character: buildCharacter()));
      final project = result.project.copy();
      final info = project.info!;
      final sf = info.soulforge!;
      sf.requires = PackRequires(minAppVersion: '99.0.0');
      info.soulforge = sf;
      project.writeInfo(info);

      final report = LgdfValidator(appVersion: '1.0.0').validate(project);
      expect(report.hasFailure, isTrue);
      final verItem = report.items.firstWhere((i) => i.step == 13);
      expect(verItem.level, CheckLevel.fail);
    });

    test('报告摘要文本', () {
      final result = SfPackCodec.build(PackSource(character: buildCharacter()));
      final report = LgdfValidator().validate(result.project);
      expect(report.summary, contains('通过'));
    });
  });

  group('SfPackCodec 解包', () {
    test('往返保持角色内容', () {
      final original = buildCharacter();
      final packed = SfPackCodec.build(PackSource(character: original));
      final unpacked = SfPackCodec.parse(packed.bytes);

      expect(unpacked.character.name, original.name);
      expect(unpacked.character.description, original.description);
      expect(unpacked.character.firstMessage, original.firstMessage);
      expect(unpacked.character.alternateGreetings, original.alternateGreetings);
      expect(unpacked.character.tags, original.tags);
      expect(unpacked.originalCharacterId, 'lyra');
      expect(unpacked.avatarBytes, isNotNull);
    });

    test('往返保持世界书', () {
      final original = buildCharacter();
      final packed = SfPackCodec.build(PackSource(character: original));
      final unpacked = SfPackCodec.parse(packed.bytes);

      expect(unpacked.worlds.length, 1);
      expect(unpacked.worlds.first.entries.length, 1);
      expect(unpacked.worlds.first.entries.first.keys, contains('灰烬港'));
    });

    test('往返保持预设正则快捷回复', () {
      final packed = SfPackCodec.build(PackSource(
        character: buildCharacter(),
        preset: buildDefaultPreset(id: 'p1'),
        regexScripts: <RegexScript>[
          RegexScript(id: 'r1', name: '测试', findRegex: '/a/g', replaceString: 'b'),
        ],
        quickReplies: <QuickReply>[
          QuickReply(id: 'q1', label: '继续', message: '/continue'),
        ],
      ));
      final unpacked = SfPackCodec.parse(packed.bytes);

      expect(unpacked.preset, isNotNull);
      expect(unpacked.preset!.prompts, isNotEmpty);
      expect(unpacked.regexScripts.length, 1);
      expect(unpacked.regexScripts.first.name, '测试');
      expect(unpacked.quickReplies.length, 1);
      expect(unpacked.quickReplies.first.label, '继续');
    });

    test('校验失败时拒绝解包', () {
      final packed = SfPackCodec.build(PackSource(character: buildCharacter()));
      final project = packed.project.copy();
      project.put('assets/images/avatar.png', <int>[9, 9, 9]); // 破坏哈希
      final badZip = project.toZipBytes();

      expect(
        () => SfPackCodec.parse(badZip, validator: LgdfValidator()),
        throwsA(isA<LgdfFormatException>()),
      );
    });

    test('skipValidation 可跳过校验', () {
      final packed = SfPackCodec.build(PackSource(character: buildCharacter()));
      final project = packed.project.copy();
      project.put('assets/images/avatar.png', <int>[9, 9, 9]);
      final badZip = project.toZipBytes();

      // 不校验时可以解出来
      final unpacked = SfPackCodec.parse(badZip, skipValidation: true);
      expect(unpacked.character.name, '莱拉');
    });

    test('解包后的 id 是新生成的，不会覆盖原角色', () {
      final packed = SfPackCodec.build(PackSource(character: buildCharacter()));
      final unpacked = SfPackCodec.parse(packed.bytes);
      // character.id 保留原始 id（便于去重提示），但 world/preset 等用新 id
      expect(unpacked.character.id, 'lyra');
      expect(unpacked.worlds.first.id, isNot('lyra-book'));
    });
  });

  group('端到端', () {
    test('打包 → 校验 → 解包 → 再打包 稳定', () {
      final original = buildCharacter();

      final first = SfPackCodec.build(
        PackSource(character: original),
        privateKeyPem: privatePem,
        createdTime: 1700000000,
      );

      final report1 = LgdfValidator().validate(first.project);
      expect(report1.hasFailure, isFalse);

      final unpacked = SfPackCodec.parse(first.bytes, validator: LgdfValidator());
      expect(unpacked.character.name, original.name);

      final second = SfPackCodec.build(
        PackSource(character: unpacked.character),
        privateKeyPem: privatePem,
        createdTime: 1700000000,
      );
      final report2 = LgdfValidator().validate(second.project);
      expect(report2.hasFailure, isFalse);

      // 内容一致（时间戳固定后，哈希应一致）
      expect(
        second.project.getJson('spec/character.json')?['data']['name'],
        first.project.getJson('spec/character.json')?['data']['name'],
      );
    });

    test('生成的 ZIP 可被重新解析为相同文件集', () {
      final packed = SfPackCodec.build(PackSource(character: buildCharacter()));
      final reparsed = LgdfProject.fromZipBytes(packed.bytes);

      final originalPaths = packed.project.files.keys.toList()..sort();
      final reparsedPaths = reparsed.files.keys.toList()..sort();
      expect(reparsedPaths, originalPaths);

      for (final path in originalPaths) {
        expect(
          reparsed.get(path)!.length,
          packed.project.get(path)!.length,
          reason: '文件 $path 长度不一致',
        );
      }
    });
  });
}

/// 独立验签辅助。
bool _verifyWith(String payload, String signature, String publicKey) {
  return RsaSignature.verify(payload, signature, publicKey).ok;
}
