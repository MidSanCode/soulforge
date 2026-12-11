import '../api/backend_adapter.dart';
import '../api/llm_client.dart';
import '../diagnostics/app_log.dart';
import '../models/chat.dart';
import '../models/preset.dart';
import '../models/settings.dart';
import 'prompt_builder.dart';
import 'tokenizer.dart';

/// 压缩结果。
class CompressResult {
  const CompressResult({
    required this.ok,
    this.error = '',
    this.summary = '',
    this.compressedCount = 0,
    this.tokensBefore = 0,
    this.tokensAfter = 0,
    this.summaryMessageId = '',
  });

  final bool ok;
  final String error;
  final String summary;

  /// 被折叠进摘要的消息条数。
  final int compressedCount;
  final int tokensBefore;
  final int tokensAfter;

  /// 摘要消息的 id（撤销时用）。
  final String summaryMessageId;

  int get savedTokens => tokensBefore - tokensAfter;

  factory CompressResult.failure(String error) => CompressResult(ok: false, error: error);
}

/// 手动压缩上下文。
///
/// 做法：把「较早的那一批消息」交给模型总结成一段前情摘要，然后
/// 1. 把这批消息标记为 `hidden`（不进提示词，但界面上还能翻到）；
/// 2. 在它们原来的位置插一条摘要消息（system，会进提示词）。
///
/// 为什么不直接删：删了就找不回来了。隐藏 + 摘要可以在「压缩效果不理想」
/// 时一键撤销，这对用户来说是必须的——压缩是有损的，谁也不想一按就毁档。
class ContextCompressor {
  ContextCompressor({required this.client, Tokenizer? tokenizer})
      : _tokenizer = tokenizer ?? Tokenizer();

  final LlmClient client;
  final Tokenizer _tokenizer;

  /// 至少要有这么多条可压缩消息才值得跑一次（一次模型调用是要钱的）。
  static const int minMessages = 4;

  /// 单条消息在摘要输入里最多保留多少字，防止一条超长回复吃满预算。
  static const int perMessageChars = 600;

  /// 摘要正文的 token 上限。
  static const int summaryMaxTokens = 900;

  /// 压缩前 N 条之外的最近消息保持原样（默认留 8 条原文）。
  static const int defaultKeepRecent = 8;

  Future<CompressResult> compress({
    required ChatSession chat,
    required ConnectionProfile connection,
    int keepRecent = defaultKeepRecent,
    String userName = '用户',
    String charName = '',
    int? maxContextTokens,
  }) async {
    final visible = <(int, ChatMessage)>[];
    for (var i = 0; i < chat.messages.length; i++) {
      final m = chat.messages[i];
      if (m.hidden || m.content.trim().isEmpty) continue;
      visible.add((i, m));
    }

    final keep = keepRecent < 0 ? 0 : keepRecent;
    final cut = visible.length - keep;
    if (cut < minMessages) {
      return CompressResult.failure(
        '可压缩的消息只有 ${cut < 0 ? 0 : cut} 条，太少了。'
        '至少要有 $minMessages 条（最近 $keep 条会保留原样）。',
      );
    }

    final targets = visible.take(cut).toList();
    final transcript = _buildTranscript(
      targets.map((e) => e.$2).toList(),
      userName: userName,
      charName: charName,
      budgetTokens: _transcriptBudget(connection, maxContextTokens),
    );
    if (transcript.trim().isEmpty) {
      return CompressResult.failure('没有可压缩的内容');
    }

    final before = targets.fold<int>(
      0,
      (sum, e) => sum + _tokenizer.count(e.$2.content) + 4,
    );

    String summary;
    try {
      summary = await client.complete(GenerationRequest(
        messages: <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'system', content: _systemPrompt, source: '上下文压缩'),
          BuiltPromptMessage(role: 'user', content: transcript, source: '上下文压缩'),
        ],
        connection: connection,
        maxTokens: summaryMaxTokens,
        stream: false,
        samplers: SamplerSettings(temperature: 0.3),
      ));
    } catch (e) {
      final info = AppLog.instance.logError('compress', e);
      return CompressResult.failure('压缩失败：${info.message}');
    }

    summary = _cleanSummary(summary);
    if (summary.trim().length < 8) {
      return CompressResult.failure('模型没有给出有效的摘要，换一个模型再试');
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final summaryId = 'summary_$now';
    final ids = targets.map((e) => e.$2.id).toList();
    final lastIndex = targets.last.$1;

    // 原文只做「隐藏」：内容还在，撤销时能原样恢复
    for (final entry in targets) {
      entry.$2.hidden = true;
      entry.$2.extra['compressedInto'] = summaryId;
    }

    final summaryMessage = ChatMessage(
      id: summaryId,
      role: MessageRole.system,
      content: '【前情摘要】\n$summary',
      sendDate: now,
      extra: <String, dynamic>{
        'kind': 'summary',
        'compressedIds': ids,
        'compressedCount': ids.length,
        'tokensBefore': before,
      },
    );
    chat.messages.insert(lastIndex + 1, summaryMessage);
    chat.touch();

    final after = _tokenizer.count(summaryMessage.content) + 4;
    AppLog.instance.info(
      'compress',
      '压缩 ${ids.length} 条消息，$before → $after token',
      detail: '对话 ${chat.id}',
    );

    return CompressResult(
      ok: true,
      summary: summary,
      compressedCount: ids.length,
      tokensBefore: before,
      tokensAfter: after,
      summaryMessageId: summaryId,
    );
  }

  /// 撤销一次压缩：恢复被隐藏的消息，删掉摘要。
  ///
  /// 返回恢复的条数（0 表示没找到对应摘要）。
  int undo(ChatSession chat, String summaryMessageId) {
    final index = chat.messages.indexWhere((m) => m.id == summaryMessageId);
    if (index < 0) return 0;
    final summary = chat.messages[index];
    final raw = summary.extra['compressedIds'];
    final ids = raw is List ? raw.map((e) => e.toString()).toSet() : <String>{};

    var restored = 0;
    for (final m in chat.messages) {
      if (!ids.contains(m.id)) continue;
      m.hidden = false;
      m.extra.remove('compressedInto');
      restored++;
    }
    chat.messages.removeAt(index);
    chat.touch();
    AppLog.instance.info('compress', '撤销压缩，恢复 $restored 条消息', detail: '对话 ${chat.id}');
    return restored;
  }

  /// 拼摘要输入。超出预算就从**最老的**开始丢：越近的记忆越重要。
  String _buildTranscript(
    List<ChatMessage> messages, {
    required String userName,
    required String charName,
    required int budgetTokens,
  }) {
    final lines = <String>[];
    var used = 0;
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      final text = _clip(m.content.trim());
      final speaker = m.isUser
          ? (m.name.trim().isNotEmpty ? m.name : userName)
          : (m.isSystem ? '（系统/旁白）' : (m.name.trim().isNotEmpty ? m.name : charName));
      final line = '$speaker: $text';
      final cost = _tokenizer.count(line) + 1;
      if (used + cost > budgetTokens && lines.isNotEmpty) break;
      used += cost;
      lines.insert(0, line);
    }
    if (lines.isEmpty) return '';
    final head = lines.length < messages.length
        ? '（更早的内容已省略，下面是较近的部分）\n'
        : '';
    return '$head以下是需要压缩的对话（按时间顺序）：\n\n${lines.join('\n')}';
  }

  int _transcriptBudget(ConnectionProfile connection, int? maxContextTokens) {
    final ctx = maxContextTokens ?? connection.maxContextTokens;
    if (ctx <= 0) return 4000;
    // 留一半给摘要输出与系统提示，别把输入塞到上限
    final budget = (ctx * 0.5).round();
    return budget.clamp(1200, 12000);
  }

  String _clip(String text) =>
      text.length <= perMessageChars ? text : '${text.substring(0, perMessageChars)}…';

  String _cleanSummary(String raw) {
    var text = raw.trim();
    final fence = RegExp(r'^```[a-zA-Z]*\s*([\s\S]*?)\s*```$');
    final m = fence.firstMatch(text);
    if (m != null) text = (m.group(1) ?? '').trim();
    text = text.replaceFirst(RegExp(r'^(前情摘要|摘要|总结)\s*[:：]\s*'), '');
    return text.trim();
  }

  static const String _systemPrompt = '''
你是一个对话记录压缩器。把下面这段角色扮演 / 聊天对话压缩成一段「前情摘要」，
让模型在后续对话里把它当成已经发生过的记忆。

必须保留：
- 人物之间的关系、称呼、身份变化
- 已经发生的关键事件（谁做了什么、结果如何）
- 做出的承诺、约定、约定好的下一步
- 尚未解决的悬念、冲突、待办
- 场景/时间的重要切换，角色情绪的重大转折

可以丢掉：
- 重复的寒暄和确认
- 纯粹的环境与外貌描写
- 能从上下文合理推断的细节

写法要求：
1. 第三人称陈述，像剧情简介，不评价、不续写、不加建议。
2. 300~600 字，最多 3 段，不要列点、不要标题、不要 markdown。
3. 只输出摘要正文。''';
}
