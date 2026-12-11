import '../models/attachment.dart';
import '../models/character.dart';
import '../models/chat.dart';
import '../models/extensions.dart';
import '../models/preset.dart';
import '../models/world_info.dart';
import 'macro_engine.dart';
import 'prompt_image.dart';
import 'tokenizer.dart';
import 'world_info_scanner.dart';

/// 一条构建完成的提示词消息。
class BuiltPromptMessage {
  BuiltPromptMessage({
    required this.role,
    required this.content,
    this.source = '',
    this.isSystemPrompt = false,
    this.name = '',
    List<PromptImage>? images,
  }) : images = images ?? const <PromptImage>[];

  /// system / user / assistant
  final String role;
  final String content;

  /// 来源标识（用于提示词检查器展示）
  final String source;
  final bool isSystemPrompt;

  /// 说话者名字（Kobold 等需要前缀的后端使用）。
  final String name;

  /// 随这条消息一起发出去的图片（多模态）。为空就是纯文本消息。
  final List<PromptImage> images;

  bool get hasImages => images.isNotEmpty;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'role': role,
        'content': content,
        'source': source,
        if (name.isNotEmpty) 'name': name,
        // 检查器里不能把 base64 全打出来，否则一屏几十万字
        if (images.isNotEmpty) 'images': images.length,
      };
}

/// 构建结果，含诊断信息。
class BuiltPrompt {
  BuiltPrompt({
    required this.messages,
    required this.totalTokens,
    required this.activations,
    required this.trimmedMessages,
    required this.droppedMessages,
    this.systemPromptUsed = '',
  });

  final List<BuiltPromptMessage> messages;
  final int totalTokens;
  final List<WorldInfoActivation> activations;

  /// 因上下文预算被裁剪掉的历史消息数。
  final int trimmedMessages;
  final int droppedMessages;
  final String systemPromptUsed;

  int get messageCount => messages.length;
}

/// assistant 预填充消息的来源标记。
///
/// 单独抽成常量是因为 [injectToolMessages] 要靠它认出「最后那条 assistant
/// 是预填充，不是历史」——历史本来就可能以 assistant 结尾（重新生成时），
/// 光看 role 会把提醒塞进历史中间，把 user/assistant 配对切开。
const String kPrefillSource = 'Assistant Prefill';

/// 把「可用工具」说明块和「临门提醒」插进已经构建好的提示词。
///
/// 两条位置规则都是踩出来的，别随手改：
/// - **说明块**放系统段末尾（第一条非 system 消息之前）。放最前面会被
///   角色卡和越狱词冲淡；放历史后面又会把历史切成两半。
/// - **提醒**放历史之后、assistant prefill 之前。它是模型落笔前看到的
///   最后一条指令，专门治「入戏太深忘了查资料」——说明块离落笔隔着
///   一整段剧情，十几轮之后基本失效。
List<BuiltPromptMessage> injectToolMessages({
  required List<BuiltPromptMessage> messages,
  required String block,
  String reminder = '',
}) {
  final result = List<BuiltPromptMessage>.from(messages);
  if (block.trim().isEmpty && reminder.trim().isEmpty) return result;

  if (block.trim().isNotEmpty) {
    var index = result.indexWhere((m) => m.role != 'system');
    if (index < 0) index = result.length;
    result.insert(
      index,
      BuiltPromptMessage(
        role: 'system',
        content: block,
        source: '可用工具',
        isSystemPrompt: false,
      ),
    );
  }

  if (reminder.trim().isNotEmpty) {
    // prefill 必须留在最后，否则续写会接错地方。只认预填充这一种
    // assistant 结尾——历史以 assistant 结尾（重新生成 / 用户还没说话）
    // 时提醒要放最后，塞进历史中间会把 user/assistant 配对切开。
    var tail = result.length;
    if (tail > 0 &&
        result[tail - 1].role == 'assistant' &&
        result[tail - 1].source == kPrefillSource) {
      tail -= 1;
    }
    result.insert(
      tail,
      BuiltPromptMessage(
        role: 'system',
        content: reminder,
        source: '工具提醒',
      ),
    );
  }
  return result;
}

/// 提示词构建器：把角色卡、人格、世界书、预设、聊天记录组装成后端消息数组。
///
/// 对齐 SillyTavern 的构建顺序：
/// system_prompt → worldInfoBefore → charDescription → charPersonality →
/// scenario → persona → worldInfoAfter → dialogueExamples →
/// [chatHistory 按预算裁剪] → jailbreak（+ 作者注/深度注入）
class PromptBuilder {
  PromptBuilder({
    MacroEngine? macroEngine,
    WorldInfoScanner? scanner,
    Tokenizer? tokenizer,
  })  : macroEngine = macroEngine ?? MacroEngine(),
        scanner = scanner ?? WorldInfoScanner(),
        tokenizer = tokenizer ?? Tokenizer();

  final MacroEngine macroEngine;
  final WorldInfoScanner scanner;
  final Tokenizer tokenizer;

  /// 构建提示词。
  BuiltPrompt build({
    required CharacterCard character,
    required Preset preset,
    required ChatSession chat,
    Persona? persona,
    List<WorldInfoBook> worldBooks = const <WorldInfoBook>[],
    AuthorNote? authorNote,
    String userName = 'User',
    List<ChatMessage>? overrideHistory,
    List<PromptTemplate>? overridePrompts,
    int? maxContextTokens,
    String modelName = '',
    Map<String, WorldInfoRuntimeState> runtimeState = const <String, WorldInfoRuntimeState>{},
    String extraSystemPrompt = '',
    String? assistantPrefill,
    bool continueMode = false,
    String modeInstruction = '',
    Map<String, List<PromptImage>> visionImages =
        const <String, List<PromptImage>>{},
  }) {
    final history = overrideHistory ?? chat.messages;
    final prompts = overridePrompts ?? preset.prompts;
    final contextLimit = maxContextTokens ?? preset.maxContextTokens;
    final responseReserve = preset.maxResponseTokens;

    // ---------- 1. 世界书扫描 ----------
    final scanText = history.isEmpty ? '' : history.last.content;
    final activations = scanner.scan(
      books: worldBooks,
      chat: history,
      scanDepth: preset.maxContextTokens > 0 ? 4 : 4,
      tokenBudget: 0,
      recursive: false,
      extraScanText: scanText,
      includeNames: <String>{character.name, userName},
      runtimeState: runtimeState,
      currentTurn: history.length,
    );

    final wiBefore = activations
        .where((a) => a.entry.position == WorldInfoPosition.beforeChar)
        .map((a) => a.content)
        .join('\n');
    final wiAfter = activations
        .where((a) => a.entry.position == WorldInfoPosition.afterChar)
        .map((a) => a.content)
        .join('\n');
    final wiDepth = activations.where((a) => a.entry.position == WorldInfoPosition.atDepth).toList();

    // ---------- 2. 宏上下文 ----------
    final lastUserMsg = _lastMessageOf(history, MessageRole.user);
    final lastCharMsg = _lastMessageOf(history, MessageRole.assistant);

    final macroCtx = MacroContext(
      userName: userName,
      charName: character.name,
      personaDescription: persona?.description ?? '',
      charDescription: character.description,
      charPersonality: character.personality,
      scenario: character.scenario,
      charPrompt: character.systemPrompt,
      charInstruction: character.postHistoryInstructions,
      exampleMessage: character.messageExample,
      group: character.name,
      groupNotMuted: character.name,
      model: modelName,
      originalMessage: lastUserMsg,
      lastMessage: history.isEmpty ? '' : history.last.content,
      lastUserMessage: lastUserMsg,
      lastCharMessage: lastCharMsg,
      maxPrompt: contextLimit,
      isGroup: chat.groupId != null,
    );

    // ---------- 3. 逐段组装 ----------
    final built = <BuiltPromptMessage>[];
    final promptOrder = _sortPrompts(prompts);

    // 角色卡自带的 system_prompt 优先于预设主提示词
    final effectiveSystemPrompt = character.systemPrompt.trim().isNotEmpty
        ? character.systemPrompt
        : preset.systemPrompt;
    final expandedSystemPrompt = _expand(effectiveSystemPrompt, macroCtx);

    for (final p in promptOrder) {
      if (!p.enabled) continue;

      String content;
      switch (p.id) {
        case PromptIds.main:
          content = expandedSystemPrompt;
          break;
        case PromptIds.worldInfoBefore:
          content = wiBefore;
          break;
        case PromptIds.worldInfoAfter:
          content = wiAfter;
          break;
        case PromptIds.charDescription:
          content = character.description.trim().isEmpty
              ? ''
              : '{{char}} 的角色描述:\n${character.description}';
          break;
        case PromptIds.charPersonality:
          content = character.personality.trim().isEmpty
              ? ''
              : '{{char}} 的性格:\n${character.personality}';
          break;
        case PromptIds.scenario:
          content = character.scenario.trim().isEmpty ? '' : '场景:\n${character.scenario}';
          break;
        case PromptIds.personaDescription:
          content = (persona?.description.trim().isNotEmpty ?? false)
              ? '{{user}} 的描述:\n${persona!.description}'
              : '';
          break;
        case PromptIds.dialogueExamples:
          content = character.messageExample;
          break;
        case PromptIds.jailbreak:
          content = character.postHistoryInstructions.trim().isNotEmpty
              ? character.postHistoryInstructions
              : preset.jailbreak;
          break;
        case PromptIds.chatHistory:
          // 占位，稍后统一处理历史
          content = '';
          break;
        default:
          content = p.content;
      }

      if (p.id == PromptIds.chatHistory) {
        // 聊天模式的风格指令紧贴聊天记录之前插入：
        // 放最前面会被几十条角色设定冲淡，放历史后面又会变成「事后补充」。
        if (modeInstruction.trim().isNotEmpty) {
          built.add(BuiltPromptMessage(
            role: 'system',
            content: _expand(modeInstruction.trim(), macroCtx),
            source: '聊天模式',
            isSystemPrompt: true,
          ));
        }
        // 标记位置：历史插在这里
        built.add(BuiltPromptMessage(role: 'system', content: '', source: '__HISTORY__'));
        continue;
      }

      if (content.trim().isEmpty) continue;

      final expanded = _expand(content, macroCtx);
      if (expanded.trim().isEmpty) continue;

      built.add(BuiltPromptMessage(
        role: p.role,
        content: expanded.trim(),
        source: p.name.isNotEmpty ? p.name : p.id,
        isSystemPrompt: p.systemPrompt,
      ));
    }

    // 如果没有 chatHistory 占位，追加到末尾
    if (!built.any((m) => m.source == '__HISTORY__')) {
      // 预设里被删掉「Chat History」条目时也得把模式指令补上，
      // 否则聊天模式会静默失效（提示词里少了那一段，模型完全不知道）。
      if (modeInstruction.trim().isNotEmpty) {
        built.add(BuiltPromptMessage(
          role: 'system',
          content: _expand(modeInstruction.trim(), macroCtx),
          source: '聊天模式',
          isSystemPrompt: true,
        ));
      }
      built.add(BuiltPromptMessage(role: 'system', content: '', source: '__HISTORY__'));
    }

    // ---------- 4. 计算固定部分 token ----------
    final fixedTokens = built
        .where((m) => m.source != '__HISTORY__')
        .fold(0, (sum, m) => sum + tokenizer.count(m.content) + 4);

    // ---------- 5. 历史消息处理 ----------
    final historyMessages = <BuiltPromptMessage>[];
    final historyBudget = contextLimit - fixedTokens - responseReserve;
    var trimmed = 0;

    // 只发一张图、没有文字的消息也是有效内容：以前按「正文非空」过滤，
    // 会把这类消息整条丢掉，模型只看到「用户什么都没说」。
    final visibleHistory = history
        .where((m) => !m.hidden && _hasPayload(m, visionImages))
        .toList();

    // 从最新往前保留
    final kept = <ChatMessage>[];
    var used = 0;
    for (var i = visibleHistory.length - 1; i >= 0; i--) {
      final m = visibleHistory[i];
      final imgs = visionImages[m.id] ?? const <PromptImage>[];
      final formatted = _formatHistoryMessage(
        m,
        character.name,
        userName,
        preset,
        hasImages: imgs.isNotEmpty,
      );
      // 图片不进 tokenizer（它只认文字），按固定估值算，
      // 否则带几张图的上下文会严重低估、把后面的历史挤爆。
      final cost = tokenizer.count(formatted) + 4 + imgs.length * PromptImage.tokenEstimate;
      if (used + cost > historyBudget && kept.isNotEmpty) {
        trimmed = i + 1;
        break;
      }
      used += cost;
      kept.insert(0, m);
    }

    for (final m in kept) {
      final imgs = visionImages[m.id] ?? const <PromptImage>[];
      final formatted = _formatHistoryMessage(
        m,
        character.name,
        userName,
        preset,
        hasImages: imgs.isNotEmpty,
      );
      historyMessages.add(BuiltPromptMessage(
        role: m.role.name,
        content: _expand(formatted, macroCtx),
        source: m.isUser ? '用户消息' : (m.isSystem ? '系统消息' : '角色消息'),
        images: imgs,
      ));
    }

    // ---------- 6. 深度注入（作者注 + atDepth 世界书）----------
    final depthInjections = <_DepthInjection>[];

    if (authorNote != null && authorNote.enabled && authorNote.content.trim().isNotEmpty) {
      if (authorNote.insertPosition == 1) {
        depthInjections.add(_DepthInjection(
          depth: authorNote.depth,
          role: _roleName(authorNote.role),
          content: authorNote.wrap(_expand(authorNote.content, macroCtx)),
          source: '作者注',
        ));
      } else {
        // 追加到末尾
        built.add(BuiltPromptMessage(
          role: _roleName(authorNote.role),
          content: authorNote.wrap(_expand(authorNote.content, macroCtx)),
          source: '作者注(末尾)',
        ));
      }
    }

    for (final a in wiDepth) {
      depthInjections.add(_DepthInjection(
        depth: a.entry.depth,
        role: _roleName(a.entry.role),
        content: _expand(a.content, macroCtx),
        source: '世界书:${a.entry.title}',
      ));
    }

    // 把深度注入按 depth 插入历史（depth=0 表示最后）
    depthInjections.sort((a, b) => b.depth.compareTo(a.depth));
    for (final inj in depthInjections) {
      final index = (historyMessages.length - inj.depth).clamp(0, historyMessages.length);
      historyMessages.insert(index, BuiltPromptMessage(
        role: inj.role,
        content: inj.content,
        source: inj.source,
      ));
    }

    // ---------- 7. 合并 ----------
    final finalMessages = <BuiltPromptMessage>[];
    for (final m in built) {
      if (m.source == '__HISTORY__') {
        finalMessages.addAll(historyMessages);
      } else {
        finalMessages.add(m);
      }
    }

    // 额外系统提示（临时注入）
    if (extraSystemPrompt.trim().isNotEmpty) {
      finalMessages.insert(0, BuiltPromptMessage(
        role: 'system',
        content: _expand(extraSystemPrompt, macroCtx),
        source: '额外系统提示',
        isSystemPrompt: true,
      ));
    }

    // assistant prefill（续写/预填充）
    final prefill = assistantPrefill ?? preset.assistantPrefill;
    if (prefill.trim().isNotEmpty) {
      finalMessages.add(BuiltPromptMessage(
        role: 'assistant',
        content: _expand(prefill, macroCtx),
        source: kPrefillSource,
      ));
    }

    if (continueMode && preset.continueNudge.trim().isNotEmpty) {
      finalMessages.add(BuiltPromptMessage(
        role: 'system',
        content: _expand(preset.continueNudge, macroCtx),
        source: '续写提示',
      ));
    }

    // ---------- 8. 合并连续同角色系统消息，并统计 token ----------
    final merged = _mergeSystemMessages(finalMessages);
    // 图片不进 tokenizer，必须单独按估值加回去，否则界面上显示的
    // 「上下文 xxx tok」会少算好几千，用户以为还有空间，实际已经爆了。
    final totalTokens = merged.fold(
      0,
      (sum, m) =>
          sum + tokenizer.count(m.content) + 4 + m.images.length * PromptImage.tokenEstimate,
    );

    return BuiltPrompt(
      messages: merged,
      totalTokens: totalTokens,
      activations: activations,
      trimmedMessages: trimmed,
      droppedMessages: 0,
      systemPromptUsed: expandedSystemPrompt,
    );
  }

  String _expand(String text, MacroContext ctx) => macroEngine.expand(text, ctx);

  String _lastMessageOf(List<ChatMessage> history, MessageRole role) {
    for (var i = history.length - 1; i >= 0; i--) {
      if (history[i].role == role && !history[i].hidden) return history[i].content;
    }
    return '';
  }

  /// 按 order 排序提示词段（ST 的 prompt manager 顺序）。
  List<PromptTemplate> _sortPrompts(List<PromptTemplate> prompts) {
    final indexed = prompts.asMap().entries.toList();
    indexed.sort((a, b) {
      final cmp = a.value.injectionOrder.compareTo(b.value.injectionOrder);
      if (cmp != 0) return cmp;
      return a.key.compareTo(b.key);
    });
    return indexed.map((e) => e.value).toList();
  }

  String _formatHistoryMessage(
    ChatMessage m,
    String charName,
    String userName,
    Preset preset, {
    bool hasImages = false,
  }) {
    var text = _withDocumentBlocks(m);
    // 图片单独发过来时正文是空的。给纯文本后端留一句人话，
    // 否则它们只收到一条空消息，完全不知道发生了什么。
    if (text.isEmpty && hasImages) text = '（发送了一张图片）';
    // 表情同理：对角色来说「对方发了个表情」是个社交动作，不能当成没说话。
    if (text.isEmpty && _hasSticker(m)) text = '（发了一个表情）';
    if (m.isSystem) return text;
    if (!preset.includeNames) return text;

    final speaker = m.isUser
        ? (m.name.trim().isNotEmpty ? m.name : userName)
        : (m.name.trim().isNotEmpty ? m.name : charName);
    return '$speaker: $text';
  }

  /// 这条消息有没有可发的内容（正文 / 图片 / 文档附件 / 表情）。
  bool _hasPayload(ChatMessage m, Map<String, List<PromptImage>> visionImages) {
    if (m.content.trim().isNotEmpty) return true;
    if ((visionImages[m.id] ?? const <PromptImage>[]).isNotEmpty) return true;
    for (final a in ChatAttachment.listFrom(m.extra['attachments'])) {
      if (a.isDocument && a.text.trim().isNotEmpty) return true;
      if (a.kind == AttachmentKind.sticker) return true;
    }
    return false;
  }

  bool _hasSticker(ChatMessage m) {
    for (final a in ChatAttachment.listFrom(m.extra['attachments'])) {
      if (a.kind == AttachmentKind.sticker) return true;
    }
    return false;
  }

  /// 把「文档附件」的正文拼到消息内容后面。
  ///
  /// 附件正文跟着消息存在 `extra['attachments']` 里，[PromptBuilder] 不用
  /// 读盘（它是同步的，读盘会污染整个构建链路）。
  /// 用 `[文档附件：名字]` 包裹，是为了让模型知道「这是资料，不是角色说的话」。
  String _withDocumentBlocks(ChatMessage m) {
    final attachments = ChatAttachment.listFrom(m.extra['attachments']);
    if (attachments.isEmpty) return m.content.trim();

    final buffer = StringBuffer(m.content.trim());
    for (final a in attachments) {
      if (!a.isDocument) continue;
      final body = a.text.trim();
      if (body.isEmpty) continue;
      if (buffer.isNotEmpty) buffer.write('\n\n');
      buffer.write('[文档附件：${a.name}]\n$body\n[文档结束]');
    }
    return buffer.toString();
  }

  String _roleName(int role) {
    switch (role) {
      case 1:
        return 'user';
      case 2:
        return 'assistant';
      default:
        return 'system';
    }
  }

  /// 合并相邻的同 role 系统消息，避免后端拒绝连续 system。
  List<BuiltPromptMessage> _mergeSystemMessages(List<BuiltPromptMessage> messages) {
    final result = <BuiltPromptMessage>[];
    for (final m in messages) {
      // 空正文但有图的消息不能丢：多模态后端靠 images 就能理解，
      // 丢掉等于把用户发的那张图吃掉。
      if (m.content.trim().isEmpty && !m.hasImages) continue;
      if (result.isNotEmpty &&
          result.last.role == 'system' &&
          m.role == 'system' &&
          !m.isSystemPrompt &&
          !result.last.isSystemPrompt) {
        result[result.length - 1] = BuiltPromptMessage(
          role: 'system',
          content: '${result.last.content}\n\n${m.content}',
          source: '${result.last.source} + ${m.source}',
          isSystemPrompt: false,
        );
      } else {
        result.add(m);
      }
    }
    return result;
  }
}

class _DepthInjection {
  _DepthInjection({
    required this.depth,
    required this.role,
    required this.content,
    required this.source,
  });

  final int depth;
  final String role;
  final String content;
  final String source;
}
