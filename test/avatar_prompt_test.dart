import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/media/imagegen/avatar_prompt.dart';
import 'package:soulforge/core/models/character.dart';

CharacterCard _card({
  String name = '',
  String description = '',
  String personality = '',
  String scenario = '',
  List<String> tags = const <String>[],
}) {
  return CharacterCard(
    id: 'c1',
    name: name,
    description: description,
    personality: personality,
    scenario: scenario,
    tags: tags.toList(),
  );
}

void main() {
  group('提取外貌描写', () {
    test('挑出命中关键词最多的句子，丢掉无关内容', () {
      const text = '她是王国最年轻的骑士团团长。'
          '一头银白色的长发垂到腰际，红色的瞳孔在暗处会微微发光。'
          '她讨厌阴雨天。';
      final cues = extractVisualCues(text);
      expect(cues, contains('银白'));
      expect(cues, contains('瞳孔'));
      // 无关句子不该被选中
      expect(cues, isNot(contains('骑士团团长')));
      expect(cues, isNot(contains('阴雨天')));
    });

    test('多句命中时保持原文顺序，而不是按分数排序', () {
      const text = '她穿着深蓝色的长裙。'
          '皮肤苍白得像纸。';
      final cues = extractVisualCues(text);
      final first = cues.indexOf('长裙');
      final second = cues.indexOf('苍白');
      expect(first, greaterThanOrEqualTo(0));
      expect(second, greaterThanOrEqualTo(0));
      expect(first, lessThan(second));
    });

    test('maxSentences 限制选中句数', () {
      const text = '银色的头发很长。红色的眼睛很亮。苍白的皮肤没有血色。'
          '她戴着黑色手套。';
      final one = extractVisualCues(text, maxSentences: 1);
      final three = extractVisualCues(text, maxSentences: 3);
      expect('，'.allMatches(one).length, 0); // 只有一句时没有连接符
      expect('，'.allMatches(three).length, 2); // 三句 → 两个连接符
    });

    test('一句都没命中时退回前两句，而不是返回空串', () {
      const text = '这是一段完全没有外貌词的设定。它只讲背景故事。'
          '还有第三句话在这里。';
      final cues = extractVisualCues(text);
      expect(cues, isNotEmpty);
      expect(cues, contains('完全没有外貌词'));
    });

    test('空文本返回空串', () {
      expect(extractVisualCues(''), '');
      expect(extractVisualCues('   \n\n  '), '');
    });

    test('超长结果按 maxChars 截断并加省略号', () {
      final long = '银色长发红色瞳孔苍白的皮肤' * 40;
      final cues = extractVisualCues(long, maxChars: 50);
      expect(cues.length, lessThanOrEqualTo(51));
      expect(cues, endsWith('…'));
    });

    test('宏与 markdown 记号被清掉', () {
      const text = '**{{char}}**有一头*金色*的长发。';
      final cues = extractVisualCues(text);
      expect(cues, isNot(contains('{{char}}')));
      expect(cues, isNot(contains('*')));
      expect(cues, contains('金色'));
    });

    test('英文外貌词也能命中', () {
      const text = 'He has silver hair and pale eyes. He works as a blacksmith.';
      final cues = extractVisualCues(text);
      expect(cues.toLowerCase(), contains('hair'));
    });
  });

  group('构造本地提示词', () {
    test('包含角色名、外貌线索与画质兜底词', () {
      final card = _card(
        name: '艾莉丝',
        description: '银色长发，红色瞳孔。',
        personality: '冷淡，说话很少',
        scenario: '边境小镇的酒馆',
        tags: <String>['精灵', '法师'],
      );
      final prompt = buildAvatarPrompt(card);

      expect(prompt, contains('character: 艾莉丝'));
      expect(prompt, contains('银色长发'));
      expect(prompt, contains('high quality'));
      expect(prompt, contains('portrait'));
      // 性格被转成表情描述
      expect(prompt, contains('expression reflecting'));
      expect(prompt, contains('setting: 边境小镇的酒馆'));
      expect(prompt, contains('精灵'));
    });

    test('风格片段按 AvatarStyle 追加', () {
      final card = _card(name: 'A', description: '银发。');
      expect(buildAvatarPrompt(card, style: AvatarStyle.anime),
          contains('anime style'));
      expect(buildAvatarPrompt(card, style: AvatarStyle.realistic),
          contains('photorealistic'));
      expect(buildAvatarPrompt(card, style: AvatarStyle.watercolor),
          contains('watercolor'));
      expect(buildAvatarPrompt(card, style: AvatarStyle.concept),
          contains('concept art'));
      // none 不追加任何风格词
      final none = buildAvatarPrompt(card, style: AvatarStyle.none);
      expect(none, isNot(contains('anime style')));
      expect(none, isNot(contains('photorealistic')));
    });

    test('额外要求排在最前面（权重最高）', () {
      final card = _card(name: 'A', description: '银发。');
      final prompt = buildAvatarPrompt(card, extraHint: '侧脸，逆光');
      expect(prompt.startsWith('侧脸，逆光'), isTrue);
    });

    test('includeNegative 追加负向提示词', () {
      final card = _card(name: 'A', description: '银发。');
      expect(buildAvatarPrompt(card), isNot(contains('Negative:')));
      final withNeg = buildAvatarPrompt(card, includeNegative: true);
      expect(withNeg, contains('Negative:'));
      expect(withNeg, contains(kDefaultAvatarNegative));
    });

    test('空角色卡也能产出一条可用的提示词', () {
      final prompt = buildAvatarPrompt(_card());
      expect(prompt, isNotEmpty);
      expect(prompt, contains('portrait'));
      expect(prompt, contains('high quality'));
      // 没有名字时不该出现空的 character: 段
      expect(prompt, isNot(contains('character:')));
    });

    test('标签最多取 4 个', () {
      final card = _card(
        name: 'A',
        description: '银发。',
        tags: <String>['一', '二', '三', '四', '五', '六'],
      );
      final prompt = buildAvatarPrompt(card);
      expect(prompt, contains('一, 二, 三, 四'));
      expect(prompt, isNot(contains('五')));
    });
  });

  group('AvatarStyle', () {
    test('parse 认识 id，未知值退回 anime', () {
      expect(AvatarStyleInfo.parse('realistic'), AvatarStyle.realistic);
      expect(AvatarStyleInfo.parse('watercolor'), AvatarStyle.watercolor);
      expect(AvatarStyleInfo.parse('nope'), AvatarStyle.anime);
      expect(AvatarStyleInfo.parse(null), AvatarStyle.anime);
    });

    test('每个风格都有非空标签', () {
      for (final s in AvatarStyle.values) {
        expect(s.label, isNotEmpty);
      }
    });
  });
}
