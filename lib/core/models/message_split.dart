/// 把一条回复拆成「几条连发的短消息」。
///
/// 聊天模式里模型一次会返回好几条短句，用 [kChatSplitToken] 隔开。
/// 这里只做「展示层拆分」：存储里仍然是**一条**消息。
///
/// 为什么不在存储层拆成多条 ChatMessage：
/// - 重新生成 / 切换 swipes / 删除 / 编辑 全都挂在一条消息上，
///   拆成多条之后「删掉这一条」到底是删哪条、swipe 又属于谁，
///   全都要重新设计；
/// - 压缩上下文、token 统计、导出 ST JSONL 都按消息走，
///   凭空多出来的几条会污染这些逻辑。
///
/// 展示层拆分把这些麻烦全部避开，代价只是「编辑时能看到分隔符」。
library;

import '../prompt/chat_mode.dart';

/// 一条回复最多显示成几个气泡。
///
/// 上限不是怕多，是怕模型进入「每条三个字」的循环刷屏——真的刷出
/// 二十条，聊天记录会被冲得没法看。超出的部分合并进最后一条，
/// 一个字都不丢。
const int kMaxChatParts = 6;

/// 把 [raw] 拆成若干个气泡文本。
///
/// 返回值永远是「至少一个元素」的列表（空文本返回空列表）。
/// 纯函数，方便单测。
List<String> splitChatParts(String raw, {int maxParts = kMaxChatParts}) {
  final text = raw.replaceAll('\r\n', '\n');
  if (text.trim().isEmpty) return const <String>[];

  // 模型有时会写成 `<| split |>`、`<|SPLIT|>`，统一成标准写法再切
  final normalized = text.replaceAll(
    RegExp(r'<\|\s*split\s*\|>', caseSensitive: false),
    kChatSplitToken,
  );

  final parts = normalized
      .split(kChatSplitToken)
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  if (parts.isEmpty) return const <String>[];
  if (parts.length <= maxParts || maxParts <= 1) {
    return parts.length <= maxParts ? parts : <String>[parts.join('\n\n')];
  }

  final head = parts.take(maxParts - 1).toList();
  head.add(parts.skip(maxParts - 1).join('\n\n'));
  return head;
}

/// 这条文本是否包含分条标记（界面据此决定要不要走拆分路径）。
bool hasChatSplitMark(String raw) =>
    raw.contains(kChatSplitToken) ||
    RegExp(r'<\|\s*split\s*\|>', caseSensitive: false).hasMatch(raw);
