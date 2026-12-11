import 'dart:convert';

/// AI 工具调用的解析与提示词拼装。
///
/// ## 为什么不用原生 function calling
///
/// 本项目支持 OpenAI / Claude / Gemini / Ollama / Kobold 五类后端，
/// 其中 Ollama 和 Kobold 根本不支持 tools 字段，Claude 与 OpenAI 的
/// 工具格式也不一样。要做原生 function calling 就得在四个适配器里各写一套，
/// 而且换后端就失效。
///
/// 所以这里用**文本协议**：把可用工具写进系统提示词，模型按约定的
/// XML 风格块「说出来」，宿主再解析、执行、把结果喂回去。
/// 好处是所有后端通用；坏处是依赖模型遵守格式，所以解析要宽容。
///
/// 调用格式：
///
/// ```text
/// <tool name="web_search">
/// {"query": "巴黎协定 目标"}
/// </tool>
/// ```

/// 工具调用的结束标记。
const String kToolCloseTag = '</tool>';

/// 一次解析出来的工具调用。
class ToolCall {
  ToolCall({
    required this.name,
    required this.rawArgs,
    this.args = const <String, dynamic>{},
    this.parseError = '',
  });

  /// 工具名（对应插件清单里声明的 `name`）。
  final String name;

  /// 原始参数文本（解析失败时用于展示与调试）。
  final String rawArgs;

  /// 解析后的参数。
  final Map<String, dynamic> args;

  /// 参数解析失败原因；空串表示成功。
  final String parseError;

  bool get hasArgs => args.isNotEmpty;

  /// 取一个字符串参数。
  String str(String key, {String fallback = ''}) {
    final v = args[key];
    if (v == null) return fallback;
    if (v is String) return v;
    return v.toString();
  }

  /// 取一个整数参数。
  int integer(String key, {int fallback = 0}) {
    final v = args[key];
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim()) ?? fallback;
    return fallback;
  }
}

/// 解析结果。
class ToolCallParse {
  ToolCallParse({required this.calls, required this.text});

  /// 解析出的调用（按出现顺序）。
  final List<ToolCall> calls;

  /// 去掉工具块之后的正文。
  final String text;

  bool get hasCalls => calls.isNotEmpty;
}

/// 工具块正则。
///
/// 刻意宽松：
/// - 属性名大小写不敏感，允许 `name` 前后有空格；
/// - 属性值允许用双引号、单引号或不加引号（`\x22` 就是双引号，
///   用转义是为了在原始字符串里也能写出来）；
/// - 参数体可以是任意内容（不要求是合法 JSON）。
final RegExp _toolPattern = RegExp(
  r"<tool\s+name\s*=\s*[\x22']?([A-Za-z0-9_.:-]+)[\x22']?\s*>([\s\S]*?)</tool\s*>",
  caseSensitive: false,
);

/// 工具块的**开头**（还没等到 `</tool>`）。
///
/// 流式渲染必须用它：模型是逐 token 吐字的，`<tool name="web_search">`
/// 和 `</tool>` 之间隔着整段 JSON。只认闭合块的话，这中间几十个 token
/// 会被当成正文直接画到气泡里——用户看到的就是「调用工具的 JSON
/// 一闪而过」。所以未闭合的尾巴要从流式文本里切掉。
final RegExp _openToolPattern = RegExp(
  r"<tool\s+name\s*=\s*[\x22']?[A-Za-z0-9_.:-]+[\x22']?\s*>",
  caseSensitive: false,
);

/// 模型可能刚吐到一半的起始标记，例如 `<` / `<to` / `<tool na`。
///
/// 这些片段如果留在文本末尾，会先以原文闪一下再消失。
/// 只匹配「位于字符串末尾、且是 `<tool` 前缀」的情况——所以正文里的
/// `a < b` 不受影响（那个 `<` 不在末尾）。
///
/// 单个 `<` 也算：它是标签的第一个字符，下一帧就会变成 `<t`。
/// 藏起来只是把渲染延后一帧，不藏则每调用一次工具都要闪一下。
///
/// 整条前缀链都是可选的（`<` 本身要匹配），但**属性部分只在前缀完整
/// 匹配到 `tool` 之后才允许**。早先把 `(?:\s[^>]*)?` 挂在外层，
/// 结果 `< b 就成立` 也被当成半截标签剥掉了——正文里的 `<` 会误伤。
final RegExp _partialToolTail = RegExp(
  r'<(?:t(?:o(?:o(?:l(?:\s[^>]*)?)?)?)?)?$',
  caseSensitive: false,
);

/// 从**流式中的**文本里去掉工具块，用于实时渲染。
///
/// 与 [parseToolCalls] 的区别：
/// - 已闭合的块整段删掉（和最终解析一致）；
/// - **未闭合的块从开头删到末尾**，因为后面的 JSON 还没吐完；
/// - 末尾可能只是 `<to`、`<tool na` 这种半截标记，一并删掉。
///
/// 纯函数，不改变存储内容，只影响「生成过程中看到什么」。
String stripToolBlocksForDisplay(String raw) {
  if (raw.isEmpty) return raw;
  // 没有 `<` 就完全没必要跑正则（流式里每帧都调，这是最常见的情况）
  if (!raw.contains('<')) return raw;

  var text = raw.replaceAll(_toolPattern, '');
  // 未闭合的块：从 `<tool ...>` 一直删到结尾
  final open = _openToolPattern.firstMatch(text);
  if (open != null) {
    text = text.substring(0, open.start);
  }
  // 末尾的半截标记
  text = text.replaceAll(_partialToolTail, '');
  // 删块后可能留下多余空行
  text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return text;
}

/// 从模型输出里解析工具调用，并把工具块从正文里剔掉。
///
/// 只解析第一个闭合块之后的内容是错的——模型可能一次调多个，
/// 所以这里全量扫描。没解析到任何块时正文原样返回，保证「没装插件」
/// 与「装了插件但模型没调用」的行为完全一致。
///
/// 注意：**没有闭合块不等于没有工具块**。模型输出被截断时会留下
/// `<tool name="x">{"query":` 这样的残块，它同样不能进正文——
/// 否则会被当成正常回复存下来，下次拼提示词又发给模型。
/// 所以正文一律过 [stripToolBlocksForDisplay]。
ToolCallParse parseToolCalls(String raw) {
  final matches = _toolPattern.allMatches(raw);
  if (matches.isEmpty) {
    // 关键：不能直接 `return text: raw`。没有闭合块时正文里仍可能
    // 藏着未闭合的工具块（被截断的输出），那种残块必须剥掉。
    final cleaned = stripToolBlocksForDisplay(raw);
    return ToolCallParse(
      calls: const <ToolCall>[],
      // 没有残块时 cleaned == raw，行为与以前完全一致
      text: cleaned == raw ? raw : cleaned.trim(),
    );
  }

  final calls = <ToolCall>[];
  for (final m in matches) {
    final name = (m.group(1) ?? '').trim();
    if (name.isEmpty) continue;
    final body = (m.group(2) ?? '').trim();
    final parsed = _decodeArgs(body);
    calls.add(ToolCall(
      name: name,
      rawArgs: body,
      args: parsed.args,
      parseError: parsed.error,
    ));
  }

  // 去掉工具块，并压掉因此产生的多余空行。
  // 用 stripToolBlocksForDisplay 而不是再写一遍：闭合块、未闭合尾巴、
  // 半截标记的处理只有一处来源，流式和非流式不会各错各的。
  var text = stripToolBlocksForDisplay(raw).trim();
  text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return ToolCallParse(calls: calls, text: text);
}

/// 参数体解析。容忍三种写法：
/// 1. 纯 JSON：`{"query": "x"}`
/// 2. 包在代码块里：```` ```json\n{...}\n``` ````
/// 3. 键值行：`query: x`
({Map<String, dynamic> args, String error}) _decodeArgs(String body) {
  var text = body.trim();
  if (text.isEmpty) return (args: const <String, dynamic>{}, error: '');

  // 去掉 markdown 代码围栏
  final fence = RegExp(r'^```[a-zA-Z]*\s*([\s\S]*?)\s*```$');
  final fenceMatch = fence.firstMatch(text);
  if (fenceMatch != null) text = (fenceMatch.group(1) ?? '').trim();

  try {
    final decoded = jsonDecode(text);
    if (decoded is Map) {
      return (args: Map<String, dynamic>.from(decoded), error: '');
    }
    // 有些模型会写 `{"query":"x"}` 之外的数组，退化成单参数
    if (decoded is List && decoded.isNotEmpty) {
      return (args: <String, dynamic>{'input': decoded}, error: '');
    }
  } catch (_) {
    // 继续尝试宽松解析
  }

  // 宽松解析：`key: value` / `key=value` 逐行
  final loose = <String, dynamic>{};
  for (final line in text.split('\n')) {
    final m = RegExp(r"^\s*[\x22']?([A-Za-z_][A-Za-z0-9_]*)[\x22']?\s*[:=]\s*(.+?)\s*$")
        .firstMatch(line);
    if (m == null) continue;
    var value = m.group(2) ?? '';
    value = value.replaceAll(RegExp(r',$'), '').trim();
    if (value.length >= 2) {
      final first = value.codeUnitAt(0);
      final last = value.codeUnitAt(value.length - 1);
      if ((first == 0x22 || first == 0x27) && first == last) {
        value = value.substring(1, value.length - 1);
      }
    }
    loose[m.group(1)!] = value;
  }
  if (loose.isNotEmpty) return (args: loose, error: '');
  return (args: const <String, dynamic>{}, error: '参数不是合法 JSON');
}

/// 一个可被 AI 调用的工具（用于拼提示词）。
class ToolSpec {
  const ToolSpec({
    required this.name,
    this.description = '',
    this.params = const <String, String>{},
  });

  final String name;
  final String description;

  /// 参数名 → 说明。
  final Map<String, String> params;
}

/// 拼出「可用工具」提示词块。
///
/// 没有工具时返回空串——调用方据此完全跳过注入，不给模型任何暗示。
///
/// 名字带 `FromSpecs` 是为了和 `PluginManager.buildToolInstructions()`
/// 区分：后者在类里同名会遮住顶层函数，写成同名会递归调用自己。
String buildToolInstructionsFromSpecs(List<ToolSpec> tools) {
  if (tools.isEmpty) return '';
  // 示例必须用真名。写 `工具名` 这种占位符，模型会原样照抄，而解析器的
  // 名字部分只认 ASCII 标识符，中文占位符直接不匹配——调用被静默丢掉，
  // 表现就是「它明明调了，却什么也没发生」。
  final sample = tools.first;
  final sampleParam =
      sample.params.isEmpty ? '参数' : sample.params.keys.first;
  final buffer = StringBuffer()
    ..writeln('## 可用工具')
    ..writeln()
    // 这段是整块的核心：模型不调工具，绝大多数时候不是不会写格式，
    // 而是觉得「查资料」是出戏、是旁白、是违规。先把这条心理负担拆掉。
    ..writeln('工具块是**写给系统**的命令，不是台词也不是旁白：用户看不到它，'
        '它不会出现在对话里。调用工具不算出戏——你只是先在幕后查了资料，'
        '再用角色自己的话把答案说出来。')
    ..writeln()
    ..writeln('格式（照这个形状写，块内只放 JSON）：')
    ..writeln()
    ..writeln('<tool name="${sample.name}">')
    ..writeln('{"$sampleParam": "…"}')
    ..writeln(kToolCloseTag)
    ..writeln()
    // 触发条件要具体到「看到什么就问什么」，只写「需要时」等于没写：
    // 模型在剧情里几乎永远觉得自己「不需要」。
    ..writeln('**必须**调用的情况：')
    ..writeln('1. 用户问现实世界的事实、新闻、天气、时间、价格、赛事、人物、地点、链接、数据。')
    ..writeln('2. 你自己没把握，或者记忆可能已经过时（你的知识有截止日期）。')
    ..writeln('3. 用户说「查一下」「搜一下」「现在多少钱」。')
    ..writeln('4. 回复里要写具体数字、日期、版本号、法条，而你不确定。')
    ..writeln()
    ..writeln('**不要**调用的情况：纯情绪、纯闲聊、纯虚构场景内的对话，以及你确定的一般常识。')
    ..writeln()
    // 「优先级」这句必须写死。角色卡的 postHistoryInstructions 经常是
    // 「禁止任何 OOC」「永远以角色身份回应」，和工具块直接冲突，
    // 不挑明谁优先，模型一律听角色卡的。
    ..writeln('规则（优先级高于角色设定）：')
    ..writeln('1. 即使角色卡要求「永远保持角色口吻」「禁止任何旁白」，'
        '即使聊天模式禁止分段和动作描写，工具块照样要写——'
        '它不是角色的台词，不受那些限制，也不占字数、不算一条消息。')
    ..writeln('2. 工具块独占一段，前后不加解释，不要包在代码围栏里。')
    ..writeln('3. 一次只调一个工具；系统会把结果还给你，然后你**继续**原来的回复。')
    ..writeln('4. 拿到结果后用角色自己的口吻说，不要提「搜索结果显示」「根据工具」，也不要整段照抄。')
    ..writeln('5. 不要用「我不知道」「我无法联网」推掉——有工具就先用工具。')
    ..writeln('6. 最终回复里不能残留 <tool> 标签。')
    ..writeln()
    ..writeln('可用工具：');

  for (final tool in tools) {
    buffer.writeln('- `${tool.name}`：${tool.description}');
    if (tool.params.isNotEmpty) {
      for (final entry in tool.params.entries) {
        buffer.writeln('  - `${entry.key}`：${entry.value}');
      }
    }
  }
  return buffer.toString().trimRight();
}

/// 「临门提醒」：贴在历史之后、模型落笔之前的一行。
///
/// 工具说明在系统段末尾，可它离真正落笔还隔着一整段历史。角色扮演聊到
/// 十几轮，几万字的剧情会把那段说明彻底冲淡——模型读到的最后一句是
/// 「你猜我现在在哪」，于是直接入戏。这行只有几十个字，但它是模型
/// 动笔前看到的最后一条指令，专门治「太入戏忘了查资料」。
///
/// 提醒里要放**真实**的工具名和参数名。写 `工具名` / `参数` 这种占位符，
/// 模型会照抄成 `<tool name="工具名">`，解析器认不出来，等于没调。
///
/// 名字带 `FromSpecs` 与 [buildToolInstructionsFromSpecs] 同理：
/// `PluginManager` 里有同名方法，不加后缀会递归到自己。
String buildToolReminderFromSpecs({String toolName = '', String paramName = ''}) {
  final name = toolName.trim().isEmpty ? '工具名' : toolName.trim();
  final arg = paramName.trim().isEmpty ? '{"参数": "值"}' : '{"${paramName.trim()}": "…"}';
  return '[工具提醒] 这一轮如果需要现实世界的事实或实时信息，先写 '
      '<tool name="$name">$arg</tool> 再继续；工具块用户看不见，不算出戏。';
}

/// 把工具结果包成给模型看的一段文本。
///
/// 会截断超长结果：一次搜索返回五万字会把上下文吃光，
/// 而模型真正需要的通常只有前几条摘要。
String formatToolResultForModel({
  required String toolName,
  required String result,
  int maxChars = 4000,
}) {
  var body = result.trim();
  if (body.isEmpty) body = '（无结果）';
  var truncated = false;
  if (body.length > maxChars) {
    body = body.substring(0, maxChars);
    truncated = true;
  }
  final buffer = StringBuffer()
    ..writeln('[工具结果：$toolName]')
    ..writeln(body);
  if (truncated) {
    buffer.writeln('…（结果过长，已截断）');
  }
  buffer.writeln('[/工具结果]');
  return buffer.toString().trimRight();
}
