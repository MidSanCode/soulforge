import '../../models/character.dart';

/// 角色形象（头像）提示词的本地构造。
///
/// 两条路径：
/// 1. **AI 生成**（`AvatarGenerationService.suggestPrompt`）：让模型读角色设定
///    写一条绘图提示词，质量最好；
/// 2. **本地兜底**（本文件）：没有可用的 LLM 连接、或者调用失败时用。
///
/// 本地这版不做语义理解，只做「把设定里像外貌的句子挑出来，拼成一段描述」。
/// 它保证了一个底线：哪怕完全没配 AI，用户点「生成形象」也总能得到一张
/// 与角色设定大致相关的图，而不是一句报错。

/// 绘图风格。
enum AvatarStyle {
  /// 动漫/插画风，角色扮演场景最常用。
  anime,

  /// 写实摄影风。
  realistic,

  /// 水彩/手绘。
  watercolor,

  /// 厚涂/概念设定稿。
  concept,

  /// 不指定，交给模型或服务商默认值。
  none,
}

extension AvatarStyleInfo on AvatarStyle {
  String get label {
    switch (this) {
      case AvatarStyle.anime:
        return '动漫插画';
      case AvatarStyle.realistic:
        return '写实摄影';
      case AvatarStyle.watercolor:
        return '水彩手绘';
      case AvatarStyle.concept:
        return '概念设定稿';
      case AvatarStyle.none:
        return '不指定';
    }
  }

  String get id => name;

  /// 拼进提示词的风格片段（空串表示不加）。
  String get promptFragment {
    switch (this) {
      case AvatarStyle.anime:
        return 'anime style, clean lineart, cel shading, vibrant colors';
      case AvatarStyle.realistic:
        return 'photorealistic, cinematic lighting, 85mm lens, shallow depth of field';
      case AvatarStyle.watercolor:
        return 'watercolor painting, soft edges, paper texture, delicate washes';
      case AvatarStyle.concept:
        return 'digital painting, concept art, dramatic rim light, detailed brushwork';
      case AvatarStyle.none:
        return '';
    }
  }

  static AvatarStyle parse(String? raw) {
    for (final s in AvatarStyle.values) {
      if (s.name == raw) return s;
    }
    return AvatarStyle.anime;
  }
}

/// 通用负向提示词。
///
/// 写死一份而不是让用户填：这几项是绝大多数生图模型都会翻车的地方
/// （多手多脚、文字乱码、水印），与角色无关，属于「永远不想要」。
const String kDefaultAvatarNegative =
    'multiple heads, extra limbs, extra fingers, deformed hands, bad anatomy, '
    'text, watermark, signature, logo, jpeg artifacts, lowres, blurry, cropped';

/// 从角色卡构造一条绘图提示词（本地兜底）。
///
/// [style] 为 [AvatarStyle.none] 时不追加风格词。
/// [extraHint] 是用户额外输入的要求（会放在最前面，权重最高）。
String buildAvatarPrompt(
  CharacterCard card, {
  AvatarStyle style = AvatarStyle.anime,
  String extraHint = '',
  bool includeNegative = false,
}) {
  final parts = <String>[];

  final hint = extraHint.trim();
  if (hint.isNotEmpty) parts.add(hint);

  // 主体：单人肖像，这是「头像」的默认构图
  parts.add('1girl/1boy solo portrait, upper body, looking at viewer');

  final name = _clean(card.name);
  if (name.isNotEmpty) {
    parts.add('character: $name');
  }

  // 从描述里挑最像外貌的句子
  final visual = extractVisualCues(card.description);
  if (visual.isNotEmpty) parts.add(visual);

  final personality = _clean(card.personality);
  if (personality.isNotEmpty) {
    // 性格不直接是视觉信息，但能决定表情气质
    parts.add('expression reflecting ${_firstClause(personality)}');
  }

  final scenario = _clean(card.scenario);
  if (scenario.isNotEmpty) {
    parts.add('setting: ${_firstClause(scenario)}');
  }

  if (card.tags.isNotEmpty) {
    parts.add(card.tags.take(4).join(', '));
  }

  final fragment = style.promptFragment;
  if (fragment.isNotEmpty) parts.add(fragment);

  parts.add('high quality, detailed face, sharp focus, centered composition');

  final prompt = parts.where((p) => p.trim().isNotEmpty).join(', ');
  if (!includeNegative) return prompt;
  return '$prompt\n\nNegative: $kDefaultAvatarNegative';
}

/// 外貌相关关键词。命中越多越可能是「长相描述」。
const List<String> _appearanceKeywords = <String>[
  // 中文
  '发', '眼', '瞳', '肤', '皮肤', '身材', '身', '高', '瘦', '胖', '脸', '唇',
  '眉', '穿', '披', '戴', '着', '服饰', '裙', '袍', '甲', '帽', '耳', '尾',
  '翼', '角', '纹', '疤', '银', '金', '黑', '白', '红', '蓝', '紫', '绿',
  // 英文
  'hair', 'eye', 'eyes', 'skin', 'tall', 'slim', 'dress', 'wearing', 'robe',
  'armor', 'scar', 'tattoo', 'wings', 'horn', 'silver', 'golden', 'pale',
];

/// 从一段设定文本里挑出最像「外貌描写」的句子。
///
/// 做法很朴素：按句号/换行切句，按外貌关键词命中数打分，取分数最高的
/// 几句（保持原文顺序）。不追求理解，只要不漏掉「银发红瞳」这种关键信息。
String extractVisualCues(String text, {int maxSentences = 3, int maxChars = 220}) {
  final clean = _clean(text);
  if (clean.isEmpty) return '';

  final sentences = clean
      .split(RegExp(r'[。！？!?\n；;]+'))
      .map((s) => s.trim())
      .where((s) => s.length >= 4)
      .toList();
  if (sentences.isEmpty) return _truncate(clean, maxChars);

  final scored = <({int index, String text, int score})>[];
  for (var i = 0; i < sentences.length; i++) {
    final s = sentences[i];
    final lower = s.toLowerCase();
    var score = 0;
    for (final k in _appearanceKeywords) {
      if (lower.contains(k)) score++;
    }
    scored.add((index: i, text: s, score: score));
  }

  final picked = scored.where((e) => e.score > 0).toList()
    ..sort((a, b) => b.score.compareTo(a.score));
  if (picked.isEmpty) {
    // 一句都没命中：退回前两句，总比空着强
    return _truncate(sentences.take(2).join('，'), maxChars);
  }

  final chosen = picked.take(maxSentences).toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  return _truncate(chosen.map((e) => e.text).join('，'), maxChars);
}

/// 去掉宏与多余空白。
String _clean(String raw) {
  var text = raw
      .replaceAll('{{char}}', '')
      .replaceAll('{{user}}', '')
      .replaceAll(RegExp(r'\{\{[^}]*\}\}'), '')
      .replaceAll(RegExp(r'[\r\n]+'), ' ')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();
  // 设定里常见的 markdown 记号
  text = text.replaceAll(RegExp(r'[*_`#>]+'), '');
  return text.trim();
}

String _firstClause(String raw) {
  final clean = _clean(raw);
  if (clean.isEmpty) return '';
  final cut = clean.split(RegExp(r'[，,。.；;]')).first.trim();
  return _truncate(cut, 40);
}

String _truncate(String text, int max) =>
    text.length <= max ? text : '${text.substring(0, max)}…';
