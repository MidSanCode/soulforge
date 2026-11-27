import '../models/chat.dart';
import '../models/world_info.dart';
import 'tokenizer.dart';

/// 一次世界书扫描的激活结果。
class WorldInfoActivation {
  WorldInfoActivation({
    required this.entry,
    required this.bookName,
    required this.matchedKeys,
    required this.isConstant,
  });

  final WorldInfoEntry entry;
  final String bookName;
  final List<String> matchedKeys;
  final bool isConstant;

  int get order => entry.order;
  String get content => entry.content;
}

/// 世界书扫描器，实现 SillyTavern 的 World Info 触发逻辑：
/// - 关键词匹配（大小写、整词、主/次关键词与逻辑组合）
/// - 常驻条目
/// - 概率触发
/// - 递归扫描
/// - token 预算裁剪
/// - sticky / cooldown / delay
class WorldInfoScanner {
  WorldInfoScanner({Tokenizer? tokenizer}) : _tokenizer = tokenizer ?? Tokenizer();

  final Tokenizer _tokenizer;

  /// 扫描一次，返回被激活的条目（已按 order 降序排序）。
  ///
  /// [chat] 用于取最近消息作为扫描文本。
  /// [runtimeState] 保存 sticky/cooldown 状态（entryId -> 状态）。
  List<WorldInfoActivation> scan({
    required List<WorldInfoBook> books,
    required List<ChatMessage> chat,
    required int scanDepth,
    int tokenBudget = 2048,
    bool recursive = false,
    bool globalCaseSensitive = false,
    bool globalMatchWholeWords = false,
    String extraScanText = '',
    Set<String> includeNames = const <String>{},
    Map<String, WorldInfoRuntimeState> runtimeState = const <String, WorldInfoRuntimeState>{},
    int currentTurn = 0,
  }) {
    final activations = <WorldInfoActivation>[];
    final activatedIds = <String>{};

    // 1. 构建扫描文本
    final scanText = _buildScanText(chat, scanDepth, extraScanText, includeNames);

    // 2. 常驻条目优先
    for (final book in books) {
      for (final entry in book.entries) {
        if (!entry.enabled || !entry.hasContent) continue;
        if (!entry.constant) continue;
        if (!_passesRuntimeGate(entry, runtimeState, currentTurn)) continue;
        activations.add(WorldInfoActivation(
          entry: entry,
          bookName: book.name,
          matchedKeys: const <String>[],
          isConstant: true,
        ));
        activatedIds.add(_entryKey(book, entry));
      }
    }

    // 3. 关键词匹配
    for (final book in books) {
      for (final entry in book.entries) {
        if (!entry.enabled || !entry.hasContent) continue;
        if (entry.constant) continue;
        if (!_passesRuntimeGate(entry, runtimeState, currentTurn)) continue;
        if (!entry.hasKeys) continue;

        final matched = _matchEntry(
          entry: entry,
          text: scanText,
          caseSensitive: entry.caseSensitive || book.caseSensitive || globalCaseSensitive,
          wholeWords: entry.matchWholeWords || book.matchWholeWords || globalMatchWholeWords,
        );
        if (matched == null) continue;

        // 概率触发
        if (entry.useProbability && entry.probability < 100) {
          if (_randomInt(100) >= entry.probability) continue;
        }

        activations.add(WorldInfoActivation(
          entry: entry,
          bookName: book.name,
          matchedKeys: matched,
          isConstant: false,
        ));
        activatedIds.add(_entryKey(book, entry));
      }
    }

    // 4. 递归扫描：已激活条目的内容再次作为扫描文本
    if (recursive) {
      var guard = 0;
      var changed = true;
      while (changed && guard < 5) {
        guard++;
        changed = false;
        final buffer = StringBuffer(scanText);
        for (final a in activations) {
          buffer.write('\n');
          buffer.write(a.content);
        }
        final recursiveText = buffer.toString();

        for (final book in books) {
          for (final entry in book.entries) {
            if (!entry.enabled || !entry.hasContent) continue;
            if (entry.constant || entry.excludeRecursion) continue;
            final key = _entryKey(book, entry);
            if (activatedIds.contains(key)) continue;
            if (!_passesRuntimeGate(entry, runtimeState, currentTurn)) continue;
            if (!entry.hasKeys) continue;

            final matched = _matchEntry(
              entry: entry,
              text: recursiveText,
              caseSensitive: entry.caseSensitive || book.caseSensitive || globalCaseSensitive,
              wholeWords: entry.matchWholeWords || book.matchWholeWords || globalMatchWholeWords,
            );
            if (matched == null) continue;

            activations.add(WorldInfoActivation(
              entry: entry,
              bookName: book.name,
              matchedKeys: matched,
              isConstant: false,
            ));
            activatedIds.add(key);
            changed = true;
          }
        }
      }
    }

    // 5. 分组互斥：同组只保留 order 最高的一条
    final groupBest = <String, int>{};
    final filtered = <WorldInfoActivation>[];
    for (var i = 0; i < activations.length; i++) {
      final a = activations[i];
      final group = a.entry.group.trim();
      if (group.isEmpty) {
        filtered.add(a);
        continue;
      }
      final existing = groupBest[group];
      if (existing == null) {
        groupBest[group] = i;
        filtered.add(a);
      } else {
        final prev = activations[existing];
        if (a.order > prev.order) {
          filtered.removeWhere((x) => x.entry.id == prev.entry.id && x.entry.group == group);
          groupBest[group] = i;
          filtered.add(a);
        }
      }
    }

    // 6. 按 order 降序（ST 里 order 越大越靠前）
    filtered.sort((a, b) {
      final cmp = b.order.compareTo(a.order);
      if (cmp != 0) return cmp;
      return a.entry.id.compareTo(b.entry.id);
    });

    // 7. token 预算裁剪
    return _applyBudget(filtered, tokenBudget);
  }

  List<WorldInfoActivation> _applyBudget(List<WorldInfoActivation> activations, int budget) {
    if (budget <= 0) return activations;
    final kept = <WorldInfoActivation>[];
    var used = 0;
    for (final a in activations) {
      final cost = _tokenizer.count(a.content);
      if (used + cost > budget) {
        continue; // 跳过超预算的条目，但继续尝试更小的条目
      }
      used += cost;
      kept.add(a);
    }
    return kept;
  }

  String _buildScanText(
    List<ChatMessage> chat,
    int scanDepth,
    String extra,
    Set<String> includeNames,
  ) {
    final buffer = StringBuffer();
    if (includeNames.isNotEmpty) {
      buffer.writeln(includeNames.join(', '));
    }
    if (extra.trim().isNotEmpty) {
      buffer.writeln(extra);
    }
    final depth = scanDepth <= 0 ? chat.length : scanDepth;
    final start = (chat.length - depth).clamp(0, chat.length);
    for (var i = start; i < chat.length; i++) {
      final msg = chat[i];
      if (msg.hidden) continue;
      buffer.writeln(msg.content);
    }
    return buffer.toString();
  }

  /// 返回命中的关键词列表；null 表示未命中。
  List<String>? _matchEntry({
    required WorldInfoEntry entry,
    required String text,
    required bool caseSensitive,
    required bool wholeWords,
  }) {
    final haystack = caseSensitive ? text : text.toLowerCase();
    final matched = <String>[];

    bool hit(String key) {
      final k = key.trim();
      if (k.isEmpty) return false;
      final needle = caseSensitive ? k : k.toLowerCase();
      if (wholeWords) {
        // 整词匹配：要求前后不是字母数字（CJK 按字符边界处理）
        final escaped = RegExp.escape(needle);
        final pattern = RegExp('(?:^|[^\\p{L}\\p{N}])$escaped(?:\$|[^\\p{L}\\p{N}])', unicode: true);
        return pattern.hasMatch(haystack);
      }
      return haystack.contains(needle);
    }

    final primaryHits = <String>[];
    for (final k in entry.keys) {
      if (hit(k)) primaryHits.add(k);
    }
    final secondaryHits = <String>[];
    for (final k in entry.secondaryKeys) {
      if (hit(k)) secondaryHits.add(k);
    }

    final hasPrimary = primaryHits.isNotEmpty;
    final hasSecondary = secondaryHits.isNotEmpty;

    // 没有次关键词时，按普通关键词处理
    if (entry.secondaryKeys.isEmpty) {
      if (hasPrimary) {
        matched.addAll(primaryHits);
        return matched;
      }
      return null;
    }

    switch (entry.selectiveLogic) {
      case WorldInfoLogic.any:
        if (hasPrimary || hasSecondary) {
          matched.addAll(primaryHits);
          matched.addAll(secondaryHits);
          return matched;
        }
        return null;
      case WorldInfoLogic.all:
        if (hasPrimary && hasSecondary) {
          matched.addAll(primaryHits);
          matched.addAll(secondaryHits);
          return matched;
        }
        return null;
      case WorldInfoLogic.notAll:
        if (!(hasPrimary && hasSecondary)) {
          matched.addAll(primaryHits);
          return matched.isEmpty ? <String>['~'] : matched;
        }
        return null;
      case WorldInfoLogic.notAny:
        if (hasPrimary && !hasSecondary) {
          matched.addAll(primaryHits);
          return matched;
        }
        return null;
    }
  }

  bool _passesRuntimeGate(
    WorldInfoEntry entry,
    Map<String, WorldInfoRuntimeState> state,
    int currentTurn,
  ) {
    final s = state[entry.id];
    if (s == null) return true;

    // sticky：命中后保持 N 轮，期间无需关键词
    if (entry.sticky > 0 && s.lastActivatedTurn >= 0) {
      if (currentTurn - s.lastActivatedTurn <= entry.sticky) return true;
    }
    // cooldown：命中后 N 轮内不再触发
    if (entry.cooldown > 0 && s.lastActivatedTurn >= 0) {
      if (currentTurn - s.lastActivatedTurn <= entry.cooldown) return false;
    }
    // delay：至少 N 轮之后才能触发
    if (entry.delay > 0 && s.firstSeenTurn >= 0) {
      if (currentTurn - s.firstSeenTurn < entry.delay) return false;
    }
    return true;
  }

  String _entryKey(WorldInfoBook book, WorldInfoEntry entry) => '${book.id}::${entry.id}';

  int _randomInt(int max) {
    if (max <= 0) return 0;
    return DateTime.now().microsecondsSinceEpoch % max;
  }
}

/// 世界书条目的运行时状态（sticky/cooldown/delay）。
class WorldInfoRuntimeState {
  WorldInfoRuntimeState({
    this.lastActivatedTurn = -1,
    this.firstSeenTurn = -1,
    this.activationCount = 0,
  });

  int lastActivatedTurn;
  int firstSeenTurn;
  int activationCount;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'lastActivatedTurn': lastActivatedTurn,
        'firstSeenTurn': firstSeenTurn,
        'activationCount': activationCount,
      };

  factory WorldInfoRuntimeState.fromJson(Map<String, dynamic> json) => WorldInfoRuntimeState(
        lastActivatedTurn: (json['lastActivatedTurn'] as num?)?.toInt() ?? -1,
        firstSeenTurn: (json['firstSeenTurn'] as num?)?.toInt() ?? -1,
        activationCount: (json['activationCount'] as num?)?.toInt() ?? 0,
      );
}
