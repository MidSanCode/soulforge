import 'dart:convert';
import 'dart:io';

import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/preset.dart';
import 'package:soulforge/core/models/world_info.dart';
import 'package:soulforge/core/models/extensions.dart';

/// 生成示例内容（首次启动时可选注入，也可手动运行）。
///
/// 用法：`dart run tool/seed_examples.dart <输出目录>`
Future<void> main(List<String> args) async {
  final outDir = args.isNotEmpty ? args.first : 'examples';
  final dir = Directory(outDir);
  if (!await dir.exists()) await dir.create(recursive: true);

  String out(String name) => '${dir.path}${Platform.pathSeparator}$name';

  // ---------- 示例世界书 ----------
  final world = WorldInfoBook(
    id: 'example_aetheria',
    name: '艾瑟利亚大陆',
    description: '一个示例世界书，展示关键词触发、常驻条目与深度注入。',
    scanDepth: 4,
    tokenBudget: 1024,
    entries: <WorldInfoEntry>[
      WorldInfoEntry(
        id: '0',
        comment: '世界总览（常驻）',
        keys: const <String>[],
        content: '艾瑟利亚是一片被双月照耀的大陆。北境常年积雪，南方是香料与商队的海岸。'
            '魔法源自地脉，施法者被称为「织法者」。',
        constant: true,
        order: 1000,
        position: WorldInfoPosition.beforeChar,
      ),
      WorldInfoEntry(
        id: '1',
        comment: '织法者',
        keys: const <String>['织法者', '魔法', '施法', 'magic'],
        content: '织法者通过牵引地脉施展法术。过度施法会让施法者的发色褪成银白，'
            '并逐渐失去对温度的感知。',
        order: 800,
        position: WorldInfoPosition.beforeChar,
      ),
      WorldInfoEntry(
        id: '2',
        comment: '双月',
        keys: const <String>['月亮', '双月', '月相'],
        secondaryKeys: const <String>['夜晚', '午夜'],
        selectiveLogic: WorldInfoLogic.any,
        content: '赤月与银月交替升起。赤月之夜，野兽会变得狂躁；银月之夜，'
            '地脉最为平稳，是施法与占卜的最佳时机。',
        order: 700,
      ),
      WorldInfoEntry(
        id: '3',
        comment: '灰烬港',
        keys: const <String>['灰烬港', '港口', '码头'],
        content: '灰烬港是南境最大的自由港，走私与情报交易在这里公开进行。'
            '港务官「独眼」玛拉控制着所有进出船只的名单。',
        order: 600,
      ),
      WorldInfoEntry(
        id: '4',
        comment: '北境雪原',
        keys: const <String>['北境', '雪原', '雪山'],
        content: '北境雪原终年冰封，只有少数游牧部族知道如何在暴风雪中辨认方向。'
            '传说雪原深处埋着第一代织法者的遗骸。',
        order: 600,
      ),
      WorldInfoEntry(
        id: '5',
        comment: '深夜氛围（深度注入）',
        keys: const <String>['深夜', '夜里', '午夜'],
        content: '（此刻是深夜，四周安静得能听见自己的呼吸。烛火摇曳，影子被拉得很长。）',
        order: 500,
        position: WorldInfoPosition.atDepth,
        depth: 2,
      ),
    ],
  );
  await File(out('艾瑟利亚大陆.json'))
      .writeAsString(const JsonEncoder.withIndent('  ').convert(world.toStFormat()));

  // ---------- 示例角色 ----------
  final character = CharacterCard(
    id: 'example_lyra',
    name: '莱拉',
    description: '莱拉，二十七岁，灰烬港最年轻的引航员。银灰色的短发，左眼下方有一道旧疤，'
        '常穿一件磨旧的深蓝呢外套，腰间挂着一枚从不出声的黄铜铃铛。'
        '她熟悉每一条暗礁与洋流，也熟悉每一个不该被问起的问题。'
        '说话简短，习惯用「嗯」代替回答，但在真正要紧的事上从不说谎。',
    personality: '克制、敏锐、嘴硬心软。不喜欢被感谢，也不喜欢欠人情。'
        '面对危险时反而会笑。',
    scenario: '灰烬港的雨夜。{{user}} 在码头找到莱拉，希望她带一条船穿过赤月之夜的暗礁。',
    firstMessage: '莱拉没有回头，只是把烟按灭在栏杆上。\n'
        '"赤月夜出海？"她终于转过来，雨水顺着她的下颌线往下滴，'
        '"你是嫌命长，还是有人给你开了个好价钱。"\n'
        '她抬手，指节在黄铜铃铛上轻轻敲了一下——没有声音。\n'
        '"说吧。谁在追你。"',
    alternateGreetings: <String>[
      '引航员小屋的门开了条缝。莱拉只露出一只眼睛，看了 {{user}} 两秒。\n'
          '"……你浑身湿透了。"她把门拉开，侧身让出半步，"进来。别碰桌上的东西。"',
    ],
    messageExample: '<START>\n'
        '{{user}}: 你为什么会当引航员？\n'
        '{{char}}: 莱拉用拇指摩挲着铃铛的边缘，很久才开口。"因为海上没有人在乎你叫什么。"\n'
        '她顿了顿。"而且我讨厌陆地。"\n'
        '<START>\n'
        '{{user}}: 那条船还能修吗？\n'
        '{{char}}: "能。"莱拉把湿透的图纸摊在桌上，指着一处裂口，'
        '"但修好之后它就不是同一条船了。你要的是能开的船，还是一条你认得的船？"',
    creatorNotes: '示例角色，演示第一人称叙事、动作描写与克制的对话风格。',
    tags: <String>['奇幻', '冒险', '女性角色', '示例'],
    creator: 'SoulForge',
    characterVersion: '1.0',
    characterBook: world,
  );

  // 写入 JSON（PNG 版本需要 Flutter 环境，这里只导出 JSON）
  await File(out('莱拉.json'))
      .writeAsString(character.toV2JsonString());

  // ---------- 示例正则脚本 ----------
  final regexes = <RegexScript>[
    RegexScript(
      id: 'example_strip_ooc',
      name: '移除 OOC 注释',
      findRegex: r'/\(\s*OOC[:：].*?\)/gs',
      replaceString: '',
      placement: const <RegexTarget>[RegexTarget.aiOutput],
      promptOnly: false,
    ),
    RegexScript(
      id: 'example_trim_whitespace',
      name: '压缩多余空行',
      findRegex: r'/\n{3,}/g',
      replaceString: '\n\n',
      placement: const <RegexTarget>[RegexTarget.aiOutput, RegexTarget.display],
    ),
  ];
  await File(out('regex_scripts.json')).writeAsString(
    const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
      'scripts': regexes.map((e) => e.toJson()).toList(),
    }),
  );

  // ---------- 示例预设 ----------
  final preset = buildDefaultPreset(id: 'example_roleplay');
  preset
    ..name = '沉浸式叙事'
    ..description = '偏向文学性描写与慢节奏对话的预设'
    ..maxContextTokens = 16384
    ..maxResponseTokens = 600
    ..systemPrompt = "Write {{char}}'s next reply in a fictional roleplay between {{char}} and {{user}}. "
        'Write in third person limited to {{char}}\'s perspective. '
        'Include sensory detail, body language, and subtext. '
        'Keep replies to 2-4 paragraphs. Never write {{user}}\'s dialogue or actions. '
        'Stay in character at all times.';
  preset.samplers
    ..temperature = 0.88
    ..topP = 0.95
    ..frequencyPenalty = 0.2
    ..presencePenalty = 0.15;
  await File(out('preset_immersive.json'))
      .writeAsString(preset.toJsonString());

  // ---------- 示例快捷回复 ----------
  final quickReplies = <QuickReply>[
    QuickReply(
      id: 'qr_continue',
      label: '继续',
      message: '/continue',
      icon: 'refresh',
      tooltip: '让角色继续写下去',
    ),
    QuickReply(
      id: 'qr_regen',
      label: '重写',
      message: '/regen',
      icon: 'refresh',
      tooltip: '重新生成最后一条',
    ),
    QuickReply(
      id: 'qr_scene',
      label: '推进场景',
      message: '（时间过去了很久。）',
      icon: 'book',
      injectAs: 'user',
    ),
  ];
  await File(out('quick_replies.json')).writeAsString(
    const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
      'items': quickReplies.map((e) => e.toJson()).toList(),
    }),
  );

  stdout.writeln('示例文件已写入 ${dir.absolute.path}');
  stdout.writeln('  艾瑟利亚大陆.json  世界书（ST 格式）');
  stdout.writeln('  莱拉.json          角色卡（V2）');
  stdout.writeln('  regex_scripts.json 正则脚本');
  stdout.writeln('  preset_immersive.json 预设');
  stdout.writeln('  quick_replies.json 快捷回复');
}
