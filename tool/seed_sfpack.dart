import 'dart:io';

import 'package:soulforge/core/lgdf/lgdf_validator.dart';
import 'package:soulforge/core/lgdf/sfpack_codec.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/extensions.dart';
import 'package:soulforge/core/models/preset.dart';
import 'package:soulforge/core/models/world_info.dart';

/// 生成 `.sfpack` 示例包。
///
/// 用法：
/// ```bash
/// dart run tool/seed_sfpack.dart [输出目录] [私钥路径]
/// ```
/// 提供私钥时会自动签名。
Future<void> main(List<String> args) async {
  final outDir = args.isNotEmpty ? args.first : 'examples';
  final keyPath = args.length > 1 ? args[1] : null;

  String? privatePem;
  if (keyPath != null && File(keyPath).existsSync()) {
    privatePem = File(keyPath).readAsStringSync();
    stdout.writeln('使用私钥签名：$keyPath');
  }

  // ---------- 世界书 ----------
  final world = WorldInfoBook(
    id: 'aetheria',
    name: '艾瑟利亚大陆',
    description: '示例世界书',
    scanDepth: 4,
    tokenBudget: 1024,
    entries: <WorldInfoEntry>[
      WorldInfoEntry(
        id: '0',
        comment: '世界总览',
        keys: const <String>[],
        content: '艾瑟利亚是一片被双月照耀的大陆。北境常年积雪，南方是香料与商队的海岸。'
            '魔法源自地脉，施法者被称为「织法者」。',
        constant: true,
        order: 1000,
      ),
      WorldInfoEntry(
        id: '1',
        comment: '织法者',
        keys: const <String>['织法者', '魔法', '施法'],
        content: '织法者通过牵引地脉施展法术。过度施法会让发色褪成银白。',
        order: 800,
      ),
      WorldInfoEntry(
        id: '2',
        comment: '灰烬港',
        keys: const <String>['灰烬港', '港口'],
        content: '灰烬港是南境最大的自由港，走私与情报交易在这里公开进行。',
        order: 600,
      ),
    ],
  );

  // ---------- 角色 ----------
  final character = CharacterCard(
    id: 'lyra',
    name: '莱拉',
    description: '莱拉，二十七岁，灰烬港最年轻的引航员。银灰色短发，左眼下方有一道旧疤，'
        '常穿一件磨旧的深蓝呢外套，腰间挂着一枚从不出声的黄铜铃铛。',
    personality: '克制、敏锐、嘴硬心软。不喜欢被感谢，也不喜欢欠人情。',
    scenario: '灰烬港的雨夜。{{user}} 在码头找到莱拉。',
    firstMessage: '莱拉没有回头，只是把烟按灭在栏杆上。\n'
        '"赤月夜出海？"她终于转过来，雨水顺着下颌线往下滴。',
    alternateGreetings: <String>[
      '引航员小屋的门开了条缝。莱拉只露出一只眼睛。\n"……你浑身湿透了。"',
    ],
    messageExample: '<START>\n{{user}}: 你为什么会当引航员？\n'
        '{{char}}: 莱拉用拇指摩挲着铃铛边缘。"因为海上没有人在乎你叫什么。"',
    creatorNotes: '示例角色，演示 .sfpack 角色包格式。',
    tags: <String>['奇幻', '冒险', '示例'],
    creator: 'SoulForge',
    characterVersion: '1.0',
    characterBook: world,
  );

  // ---------- 预设 ----------
  final preset = buildDefaultPreset(id: 'immersive');
  preset
    ..name = '沉浸式叙事'
    ..builtin = false
    ..maxContextTokens = 16384
    ..maxResponseTokens = 600
    ..systemPrompt = "Write {{char}}'s next reply in a fictional roleplay. "
        'Third person limited to {{char}}. Include sensory detail and subtext. '
        "Never write {{user}}'s dialogue.";

  // ---------- 正则 ----------
  final regexes = <RegexScript>[
    RegexScript(
      id: 'strip-ooc',
      name: '移除 OOC 注释',
      findRegex: r'/\(\s*OOC[:：].*?\)/gs',
      replaceString: '',
      placement: const <RegexTarget>[RegexTarget.aiOutput],
    ),
  ];

  // ---------- 打包 ----------
  final result = SfPackCodec.build(
    PackSource(
      character: character,
      worlds: <WorldInfoBook>[],
      preset: preset,
      regexScripts: regexes,
      author: 'SoulForge',
      license: 'CC0-1.0',
    ),
    privateKeyPem: privatePem,
  );

  // ---------- 校验 ----------
  final report = LgdfValidator(appVersion: '1.0.0').validate(result.project);

  // ---------- 写出 ----------
  final dir = Directory(outDir);
  if (!await dir.exists()) await dir.create(recursive: true);

  final packFile = File('${dir.path}${Platform.pathSeparator}${result.fileName}');
  await packFile.writeAsBytes(result.bytes, flush: true);
  await File('${packFile.path}.sha256').writeAsString(result.digest, flush: true);

  // 同时导出解包后的目录形态，便于人工检查
  final extractedDir = Directory(
      '${dir.path}${Platform.pathSeparator}${result.fileName.replaceAll('.sfpack', '-extracted')}');
  if (await extractedDir.exists()) await extractedDir.delete(recursive: true);
  for (final entry in result.project.files.entries) {
    final f = File(
        '${extractedDir.path}${Platform.pathSeparator}'
        '${entry.key.replaceAll('/', Platform.pathSeparator)}');
    await f.parent.create(recursive: true);
    await f.writeAsBytes(entry.value, flush: true);
  }

  // ---------- 报告 ----------
  stdout.writeln('');
  stdout.writeln('=== 打包完成 ===');
  stdout.writeln('包文件：${packFile.path}');
  stdout.writeln('大小：${(result.bytes.length / 1024).toStringAsFixed(1)} KB');
  stdout.writeln('SHA-256：${result.digest}');
  stdout.writeln('解包目录：${extractedDir.path}');
  stdout.writeln('');
  stdout.writeln('=== 校验结果 ===');
  stdout.writeln(report.summary);
  for (final item in report.items) {
    final mark = switch (item.level) {
      CheckLevel.pass => 'PASS',
      CheckLevel.warn => 'WARN',
      CheckLevel.fail => 'FAIL',
    };
    stdout.writeln('  [$mark] ${item.step}. ${item.title}: ${item.message}');
  }
  stdout.writeln('');
  stdout.writeln('=== 文件清单 ===');
  final paths = result.project.files.keys.toList()..sort();
  for (final p in paths) {
    final size = result.project.get(p)!.length;
    stdout.writeln('  $p  ($size B)');
  }

  if (report.hasFailure) {
    stderr.writeln('\n校验存在错误！');
    exitCode = 1;
  }
}
