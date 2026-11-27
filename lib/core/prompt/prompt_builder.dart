import '../models/character.dart';
import '../models/chat.dart';
import '../models/extensions.dart';
import '../models/preset.dart';
import '../models/world_info.dart';
import 'macro_engine.dart';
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
  });

  /// system / user / assistant
  final String role;
  final String content;

  /// 来源标识（用于提示词检查器展示）
  final String source;
  final bool isSystemPrompt;

  /// 说话者名字（Kobold 等需要前缀的后端使用）。
  final String name;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'role': role,
        'content': content,
        'source': source,
        if (name.isNotEmpty) 'name': name,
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

    final visibleHistory = history.where((m) => !m.hidden && m.content.trim().isNotEmpty).toList();

    // 从最新往前保留
    final kept = <ChatMessage>[];
    var used = 0;
    for (var i = visibleHistory.length - 1; i >= 0; i--) {
      final m = visibleHistory[i];
      final formatted = _formatHistoryMessage(m, character.name, userName, preset);
      final cost = tokenizer.count(formatted) + 4;
      if (used + cost > historyBudget && kept.isNotEmpty) {
        trimmed = i + 1;
        break;
      }
      used += cost;
      kept.insert(0, m);
    }

    for (final m in kept) {
      final formatted = _formatHistoryMessage(m, character.name, userName, preset);
      historyMessages.add(BuiltPromptMessage(
        role: m.role.name,
        content: _expand(formatted, macroCtx),
        source: m.isUser ? '用户消息' : (m.isSystem ? '系统消息' : '角色消息'),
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
        source: 'Assistant Prefill',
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
    final totalTokens = merged.fold(0, (sum, m) => sum + tokenizer.count(m.content) + 4);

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
    Preset preset,
  ) {
    final text = m.content.trim();
    if (m.isSystem) return text;
    if (!preset.includeNames) return text;

    final speaker = m.isUser
        ? (m.name.trim().isNotEmpty ? m.name : userName)
        : (m.name.trim().isNotEmpty ? m.name : charName);
    return '$speaker: $text';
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
      if (m.content.trim().isEmpty) continue;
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
