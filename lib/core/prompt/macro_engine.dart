import 'dart:math';

/// 宏展开上下文：提供宏求值所需的所有运行时数据。
class MacroContext {
  MacroContext({
    this.userName = 'User',
    this.charName = '',
    this.personaDescription = '',
    this.charDescription = '',
    this.charPersonality = '',
    this.scenario = '',
    this.charPrompt = '',
    this.charInstruction = '',
    this.exampleMessage = '',
    this.group = '',
    this.groupNotMuted = '',
    this.model = '',
    this.originalMessage = '',
    this.lastMessage = '',
    this.lastUserMessage = '',
    this.lastCharMessage = '',
    this.idleDuration = '',
    this.random = const <String, String>{},
    this.variables = const <String, String>{},
    this.localVariables = const <String, String>{},
    this.extra = const <String, String>{},
    this.maxPrompt = 0,
    this.lastGenerationType = 'normal',
    this.isGroup = false,
  });

  String userName;
  String charName;
  String personaDescription;
  String charDescription;
  String charPersonality;
  String scenario;
  String charPrompt;
  String charInstruction;
  String exampleMessage;
  String group;
  String groupNotMuted;
  String model;
  String originalMessage;
  String lastMessage;
  String lastUserMessage;
  String lastCharMessage;
  String idleDuration;
  Map<String, String> random;
  Map<String, String> variables;
  Map<String, String> localVariables;
  Map<String, String> extra;
  int maxPrompt;
  String lastGenerationType;
  bool isGroup;
}

/// SillyTavern 兼容的宏替换引擎。
///
/// 支持的语法：
/// - `{{user}}` `{{char}}` `{{description}}` 等静态宏
/// - `{{random::a,b,c}}` `{{pick::a,b}}` 随机
/// - `{{roll:1d20}}` 掷骰
/// - `{{getvar::name}}` `{{setvar::name::value}}` `{{addvar::name::value}}`
/// - `{{getglobalvar::name}}` `{{setglobalvar::name::value}}`
/// - `{{// comment}}` 注释
/// - `{{trim}}` 修剪
/// - `{{newline}}` `{{noop}}`
/// - 支持 `{{macro}}` 的大小写不敏感与嵌套展开
class MacroEngine {
  MacroEngine({this.maxDepth = 5});

  final int maxDepth;

  static final RegExp _macroPattern = RegExp(r'\{\{([^{}]*)\}\}');

  /// 已写入的变量（会话级），由调用方注入/回写。
  final Map<String, String> _pendingSets = <String, String>{};

  /// 本次展开中新设置的变量（供外部持久化）。
  Map<String, String> get pendingVariables => Map<String, String>.unmodifiable(_pendingSets);

  void clearPending() => _pendingSets.clear();

  /// 展开文本中的所有宏。
  String expand(String text, MacroContext ctx, {int depth = 0}) {
    if (text.isEmpty) return text;
    if (depth > maxDepth) return text;

    var result = text;
    var changed = true;
    var iterations = 0;

    // 反复替换，直到没有宏或达到深度限制（处理嵌套宏）
    while (changed && iterations <= maxDepth) {
      changed = false;
      iterations++;
      result = result.replaceAllMapped(_macroPattern, (match) {
        final body = match.group(1)!.trim();
        final replacement = _evaluate(body, ctx, depth + iterations);
        if (replacement == null) return match.group(0)!;
        changed = true;
        return replacement;
      });
    }
    return result;
  }

  /// 求值单个宏体。返回 null 表示不认识（保留原样）。
  String? _evaluate(String body, MacroContext ctx, int depth) {
    if (body.isEmpty) return null;

    // 注释
    if (body.startsWith('//')) return '';

    final lower = body.toLowerCase();

    // 单冒号语法：{{roll:1d20}}、{{getvar:name}}
    final colonIndex = body.indexOf(':');
    if (colonIndex > 0 && !body.contains('::')) {
      final name = body.substring(0, colonIndex).trim().toLowerCase();
      final arg = body.substring(colonIndex + 1).trim();
      switch (name) {
        case 'roll':
          return _roll(arg);
        case 'getvar':
          return ctx.variables[arg] ?? ctx.localVariables[arg] ?? '';
        case 'random':
          final pool = arg.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
          if (pool.isEmpty) return '';
          return pool[Random().nextInt(pool.length)];
        case 'pick':
          final pool = arg.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
          if (pool.isEmpty) return '';
          return pool[Random().nextInt(pool.length)];
        case 'time':
          return _formatTime(DateTime.now(), arg.isEmpty ? 'HH:mm' : arg);
        case 'date':
          return _formatTime(DateTime.now(), arg.isEmpty ? 'yyyy-MM-dd' : arg);
      }
    }

    // 带参数的宏
    if (body.contains('::')) {
      final parts = body.split('::');
      final name = parts[0].trim().toLowerCase();
      final args = parts.sublist(1);

      switch (name) {
        case 'random':
          if (args.isEmpty) return '';
          // 支持 {{random::a::b::c}} 与 {{random::a,b,c}}
          final pool = args.length == 1
              ? args[0].split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
              : args.map((e) => e.trim()).toList();
          if (pool.isEmpty) return '';
          return pool[Random().nextInt(pool.length)];

        case 'pick':
          final pool = args
              .join('::')
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
          if (pool.isEmpty) return '';
          return pool[Random().nextInt(pool.length)];

        case 'roll':
          return _roll(args.isEmpty ? '1d6' : args[0].trim());

        case 'getvar':
          final key = args.isEmpty ? '' : args[0].trim();
          return ctx.variables[key] ?? ctx.localVariables[key] ?? '';

        case 'setvar':
          if (args.length < 2) return '';
          final key = args[0].trim();
          final value = expand(args.sublist(1).join('::'), ctx, depth: depth);
          _pendingSets[key] = value;
          ctx.variables[key] = value;
          return '';

        case 'addvar':
          if (args.length < 2) return '';
          final key = args[0].trim();
          final delta = int.tryParse(args[1].trim()) ?? 0;
          final current = int.tryParse(ctx.variables[key] ?? '0') ?? 0;
          final next = (current + delta).toString();
          _pendingSets[key] = next;
          ctx.variables[key] = next;
          return '';

        case 'incvar':
        case 'decvar':
          final key = args.isEmpty ? '' : args[0].trim();
          if (key.isEmpty) return '';
          final current = int.tryParse(ctx.variables[key] ?? '0') ?? 0;
          final next = (name == 'incvar' ? current + 1 : current - 1).toString();
          _pendingSets[key] = next;
          ctx.variables[key] = next;
          return '';

        case 'getglobalvar':
          final key = args.isEmpty ? '' : args[0].trim();
          return ctx.extra['globalvar::$key'] ?? '';

        case 'setglobalvar':
          if (args.length < 2) return '';
          final key = args[0].trim();
          final value = expand(args.sublist(1).join('::'), ctx, depth: depth);
          ctx.extra['globalvar::$key'] = value;
          return '';

        case 'random::':
          return '';

        case 'time':
          final now = DateTime.now();
          final fmt = args.isEmpty ? 'HH:mm' : args[0];
          return _formatTime(now, fmt);

        case 'date':
          final now = DateTime.now();
          final fmt = args.isEmpty ? 'yyyy-MM-dd' : args[0];
          return _formatTime(now, fmt);

        case 'input':
          return ctx.originalMessage;

        case 'reverse':
          return args.join('::').split('').reversed.join();

        case 'newline':
          return '\n';

        case 'trim':
          return '';

        case 'noop':
          return '';

        case 'space':
          return ' ';

        case 'pass':
          return '';

        case 'lastgenerationtype':
          return ctx.lastGenerationType;

        default:
          // 未知的带参宏，尝试从 extra 中取
          return ctx.extra[lower];
      }
    }

    // 无参宏
    switch (lower) {
      case 'user':
        return ctx.userName;
      case 'char':
        return ctx.charName;
      case 'persona':
        return ctx.personaDescription;
      case 'description':
        return ctx.charDescription;
      case 'personality':
        return ctx.charPersonality;
      case 'scenario':
        return ctx.scenario;
      case 'charprompt':
        return ctx.charPrompt;
      case 'charinstruction':
      case 'charjailbreak':
        return ctx.charInstruction;
      case 'mesexamples':
      case 'mes_example':
        return ctx.exampleMessage;
      case 'group':
        return ctx.group;
      case 'groupnotmuted':
        return ctx.groupNotMuted;
      case 'model':
        return ctx.model;
      case 'originalmessage':
        return ctx.originalMessage;
      case 'lastmessage':
        return ctx.lastMessage;
      case 'lastusermessage':
        return ctx.lastUserMessage;
      case 'lastcharmessage':
        return ctx.lastCharMessage;
      case 'idle_duration':
        return ctx.idleDuration;
      case 'maxprompt':
        return ctx.maxPrompt.toString();
      case 'isgroup':
        return ctx.isGroup ? 'true' : 'false';
      case 'newline':
        return '\n';
      case 'trim':
        return '';
      case 'noop':
      case 'pass':
        return '';
      case 'space':
        return ' ';
      case 'input':
        return ctx.originalMessage;
      case 'time':
        return _formatTime(DateTime.now(), 'HH:mm');
      case 'date':
        return _formatTime(DateTime.now(), 'yyyy-MM-dd');
      case 'isotime':
        return DateTime.now().toIso8601String();
      case 'weekday':
        return _weekdayName(DateTime.now().weekday);
      case 'random':
        return Random().nextDouble().toString();
      case 'roll':
        return _roll('1d6');
      default:
        // 静态宏表
        if (ctx.random.containsKey(lower)) return ctx.random[lower];
        if (ctx.extra.containsKey(lower)) return ctx.extra[lower];
        if (ctx.variables.containsKey(body)) return ctx.variables[body];
        return null;
    }
  }

  /// 掷骰：支持 `1d20`、`2d6+3`、`d100`。
  String _roll(String spec) {
    final m = RegExp(r'^(\d*)d(\d+)([+-]\d+)?$', caseSensitive: false).firstMatch(spec.trim());
    if (m == null) return spec;
    final count = int.tryParse(m.group(1) ?? '1') ?? 1;
    final sides = int.tryParse(m.group(2) ?? '6') ?? 6;
    final modifier = int.tryParse(m.group(3) ?? '0') ?? 0;
    if (sides <= 0 || count <= 0 || count > 1000) return spec;
    var total = modifier;
    final rnd = Random();
    for (var i = 0; i < count; i++) {
      total += rnd.nextInt(sides) + 1;
    }
    return total.toString();
  }

  String _formatTime(DateTime t, String fmt) {
    String two(int v) => v.toString().padLeft(2, '0');
    return fmt
        .replaceAll('yyyy', t.year.toString())
        .replaceAll('MM', two(t.month))
        .replaceAll('dd', two(t.day))
        .replaceAll('HH', two(t.hour))
        .replaceAll('mm', two(t.minute))
        .replaceAll('ss', two(t.second));
  }

  String _weekdayName(int weekday) {
    const names = <String>['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return names[(weekday - 1).clamp(0, 6)];
  }

  /// 检查文本中是否含有指定宏。
  bool containsMacro(String text, String name) {
    final pattern = RegExp(r'\{\{\s*' + RegExp.escape(name) + r'\s*\}\}', caseSensitive: false);
    return pattern.hasMatch(text);
  }

  /// 列出文本中出现的所有宏名（用于调试/提示词检查器）。
  Set<String> extractMacroNames(String text) {
    final names = <String>{};
    for (final m in _macroPattern.allMatches(text)) {
      final body = m.group(1)!.trim();
      if (body.isEmpty) continue;
      final name = body.contains('::') ? body.split('::').first : body;
      names.add(name.trim().toLowerCase());
    }
    return names;
  }
}
