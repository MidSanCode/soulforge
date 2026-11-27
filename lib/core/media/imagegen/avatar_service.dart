import '../../api/backend_adapter.dart';
import '../../api/llm_client.dart';
import '../../models/character.dart';
import '../../models/preset.dart';
import '../../prompt/prompt_builder.dart';
import '../../../state/app_state.dart';
import 'avatar_prompt.dart';
import 'image_gen_service.dart';
import 'image_gen_types.dart';

/// 提示词建议结果。
class AvatarPromptSuggestion {
  AvatarPromptSuggestion({
    required this.prompt,
    this.negativePrompt = kDefaultAvatarNegative,
    this.fromModel = false,
    this.note = '',
  });

  final String prompt;
  final String negativePrompt;

  /// true 表示是模型写的；false 表示走了本地模板兜底。
  final bool fromModel;

  /// 兜底原因（给界面显示，不打断流程）。
  final String note;
}

/// 一键生成角色形象。
///
/// 拆成两步而不是一步：
/// 1. [suggestPrompt] 让模型把「角色设定」翻译成「绘图提示词」；
/// 2. [generate] 拿提示词去调生图模型。
///
/// 中间那一步**必须让用户看见并可编辑**：生图是付费调用，提示词错了
/// 就是白花钱；而且模型写出来的提示词经常过于抽象（「忧郁的气质」），
/// 用户想加一句「银发红瞳」得有个地方能加。
class AvatarGenerationService {
  AvatarGenerationService({
    required this.appState,
    LlmClient? client,
    this.imageGen,
  }) : _client = client ?? LlmClient();

  final AppState appState;
  final LlmClient _client;

  /// 生图服务（为空表示宿主没接入生图）。
  final ImageGenService? imageGen;

  bool get imageGenAvailable => imageGen?.isAvailable ?? false;

  ImageGenConfig? get imageGenConfig => imageGen?.config;

  /// 让模型根据角色设定写一条绘图提示词。
  ///
  /// 没有可用连接、或者调用失败时**不报错**，直接回退到本地模板并带上
  /// [AvatarPromptSuggestion.note]——用户点按钮的目的就是要一张图，
  /// 不该因为「顺手优化一下提示词」这个附加步骤失败而卡住。
  Future<AvatarPromptSuggestion> suggestPrompt(
    CharacterCard card, {
    AvatarStyle style = AvatarStyle.anime,
    String extraHint = '',
  }) async {
    final fallback = AvatarPromptSuggestion(
      prompt: buildAvatarPrompt(card, style: style, extraHint: extraHint),
      fromModel: false,
    );

    final connection = appState.activeConnection;
    if (connection == null) {
      return AvatarPromptSuggestion(
        prompt: fallback.prompt,
        fromModel: false,
        note: '未配置 AI 连接，已用本地模板生成提示词',
      );
    }

    try {
      final request = GenerationRequest(
        messages: <BuiltPromptMessage>[
          BuiltPromptMessage(
            role: 'system',
            content: _systemPrompt(style),
            source: '头像提示词',
          ),
          BuiltPromptMessage(
            role: 'user',
            content: _userPrompt(card, extraHint: extraHint),
            source: '头像提示词',
          ),
        ],
        connection: connection,
        maxTokens: 320,
        stream: false,
        samplers: SamplerSettings(temperature: 0.7),
      );

      final raw = await _client.complete(request);
      final cleaned = _sanitize(raw);
      if (cleaned.length < 12) {
        return AvatarPromptSuggestion(
          prompt: fallback.prompt,
          fromModel: false,
          note: '模型返回的提示词太短，已用本地模板',
        );
      }
      return AvatarPromptSuggestion(
        prompt: cleaned,
        fromModel: true,
      );
    } catch (e) {
      return AvatarPromptSuggestion(
        prompt: fallback.prompt,
        fromModel: false,
        note: '生成提示词失败（$e），已用本地模板',
      );
    }
  }

  /// 调生图模型。
  Future<ImageGenOutcome> generate({
    required String prompt,
    String negativePrompt = '',
    String size = '',
    int count = 1,
    String? characterId,
  }) async {
    final service = imageGen;
    if (service == null) {
      return ImageGenOutcome.failure('生图服务未初始化');
    }
    if (!service.isAvailable) {
      return ImageGenOutcome.failure('还没配置生图引擎（设置 → 图像生成）');
    }
    return service.generate(
      prompt: prompt,
      negativePrompt: negativePrompt,
      size: size,
      count: count,
      characterId: characterId,
      // 头像最终会被角色仓库写成 PNG 角色卡，这里不落盘避免垃圾文件
      forceSave: false,
    );
  }

  String _systemPrompt(AvatarStyle style) {
    final styleLine = style == AvatarStyle.none
        ? '风格不限，选最贴合角色的。'
        : '目标风格：${style.label}（${style.promptFragment}）。';
    return '你是一名 AI 绘图提示词工程师。用户会给你一张角色卡，'
        '你要写一条**直接可以喂给生图模型**的提示词。\n\n'
        '要求：\n'
        '1. 只输出提示词本身，一行，不要解释、不要引号、不要 markdown。\n'
        '2. 内容依次是：主体（单人肖像/半身像）→ 外貌特征 → 服饰 → 表情气质 → 场景 → 风格词。\n'
        '3. 外貌必须来自角色卡，不要编造角色卡里没有的设定（发色、瞳色、体型等）。\n'
        '4. 用逗号分隔的短语，不要写完整句子。\n'
        '5. 控制在 60 个词以内。\n'
        '$styleLine';
  }

  String _userPrompt(CharacterCard card, {String extraHint = ''}) {
    final buffer = StringBuffer()..writeln('角色名：${card.name}');
    if (card.description.trim().isNotEmpty) {
      buffer.writeln('描述：${_clip(card.description, 900)}');
    }
    if (card.personality.trim().isNotEmpty) {
      buffer.writeln('性格：${_clip(card.personality, 300)}');
    }
    if (card.scenario.trim().isNotEmpty) {
      buffer.writeln('场景：${_clip(card.scenario, 300)}');
    }
    if (card.tags.isNotEmpty) {
      buffer.writeln('标签：${card.tags.join('、')}');
    }
    if (extraHint.trim().isNotEmpty) {
      buffer.writeln('额外要求（必须满足）：${extraHint.trim()}');
    }
    buffer.writeln();
    buffer.writeln('请写一条头像用的绘图提示词。');
    return buffer.toString();
  }

  /// 清掉模型爱加的引号、前缀、代码围栏。
  String _sanitize(String raw) {
    var text = raw.trim();
    final fence = RegExp(r'^```[a-zA-Z]*\s*([\s\S]*?)\s*```$');
    final m = fence.firstMatch(text);
    if (m != null) text = (m.group(1) ?? '').trim();

    // 去掉「提示词：」「Prompt:」这类前缀
    text = text.replaceFirst(
      RegExp(r'^(提示词|prompt|正向提示词|positive prompt)\s*[:：]\s*',
          caseSensitive: false),
      '',
    );
    // 去掉整段被引号包裹的情况
    if (text.length >= 2) {
      final first = text.codeUnitAt(0);
      final last = text.codeUnitAt(text.length - 1);
      if ((first == 0x22 || first == 0x27 || first == 0x300C) && first == last) {
        text = text.substring(1, text.length - 1).trim();
      }
    }
    // 只要第一行：模型偶尔会写「提示词\n\n说明」两段
    final lines = text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty);
    if (lines.isNotEmpty) text = lines.first;
    return text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  String _clip(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max)}…';

}
