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

/// 从模型输出里解析工具调用，并把工具块从正文里剔掉。
///
/// 只解析第一个闭合块之后的内容是错的——模型可能一次调多个，
/// 所以这里全量扫描。没解析到任何块时原样返回，保证「没装插件」
/// 与「装了插件但模型没调用」的行为完全一致。
ToolCallParse parseToolCalls(String raw) {
  final matches = _toolPattern.allMatches(raw);
  if (matches.isEmpty) {
    return ToolCallParse(calls: const <ToolCall>[], text: raw);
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

  // 去掉工具块，并压掉因此产生的多余空行
  var text = raw.replaceAll(_toolPattern, '').trim();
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
  final buffer = StringBuffer()
    ..writeln('## 可用工具')
    ..writeln()
    ..writeln('你可以调用下列工具获取外部信息。需要时，在回复里**单独**写出一个工具块：')
    ..writeln()
    ..writeln('<tool name="工具名">')
    ..writeln('{"参数": "值"}')
    ..writeln(kToolCloseTag)
    ..writeln()
    ..writeln('规则：')
    ..writeln('1. 工具块必须独占一段，块内只写 JSON，不要写解释。')
    ..writeln('2. 系统会把结果返回给你，然后你**继续**完成原来的回复。')
    ..writeln('3. 一次只调用一个工具；拿到结果再决定要不要再调。')
    ..writeln('4. 不确定的事实才查，闲聊不需要调用工具。')
    ..writeln('5. 不要在最终回复里保留工具块，也不要说「我正在调用工具」。')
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
