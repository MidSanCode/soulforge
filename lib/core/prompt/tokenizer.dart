import 'dart:math';

/// 轻量 tokenizer。
///
/// SillyTavern 用后端返回的 token 数或 tiktoken；这里实现一个
/// 兼容 CJK 的估算器，在无法获得真实 tokenizer 时给出足够准确的近似值，
/// 并支持按 token 预算裁剪上下文。
class Tokenizer {
  Tokenizer({this.model = 'default'});

  final String model;

  /// 中文/日文/韩文等 CJK 字符大致 1 字 ≈ 1 token（多数 BPE 词表如此）。
  static final RegExp _cjk = RegExp(
    r'[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uac00-\ud7af]',
  );

  /// 英文单词/符号片段。
  static final RegExp _wordish = RegExp(r'[A-Za-z0-9]+|[^\sA-Za-z0-9]');

  /// 估算一段文本的 token 数。
  int count(String text) {
    if (text.isEmpty) return 0;
    var cjkCount = 0;
    final stripped = StringBuffer();
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      if (_cjk.hasMatch(ch)) {
        cjkCount++;
        stripped.write(' ');
      } else {
        stripped.write(ch);
      }
    }
    final rest = stripped.toString();
    var wordTokens = 0;
    for (final m in _wordish.allMatches(rest)) {
      final piece = m.group(0)!;
      if (RegExp(r'^[A-Za-z0-9]+$').hasMatch(piece)) {
        // 英文按 ~4 字符一个 token 估算
        wordTokens += max(1, (piece.length / 4).ceil());
      } else {
        wordTokens += 1;
      }
    }
    return cjkCount + wordTokens;
  }

  /// 估算一组文本的总 token。
  int countAll(Iterable<String> texts) => texts.fold(0, (sum, t) => sum + count(t));

  /// 按 token 预算从尾部保留文本（返回保留的条目）。
  ///
  /// [items] 按从旧到新排列；[perItem] 返回该条目的 token 数。
  /// 保留时优先保留最新的条目，直到预算耗尽。
  List<T> trimToBudget<T>(
    List<T> items, {
    required int budget,
    required int Function(T) perItem,
    int reserve = 0,
  }) {
    final available = budget - reserve;
    if (available <= 0) return <T>[];
    final kept = <T>[];
    var used = 0;
    for (var i = items.length - 1; i >= 0; i--) {
      final cost = perItem(items[i]);
      if (used + cost > available) break;
      used += cost;
      kept.insert(0, items[i]);
    }
    return kept;
  }
}
