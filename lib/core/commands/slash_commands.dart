import '../plugins/plugin_manager.dart';

/// 一条可以在输入框里补全的斜杠命令。
///
/// 只放「怎么展示、怎么匹配」这类纯数据，不碰 UI，也不碰执行——
/// 真正的执行仍然在 `_handleSlashCommand` 的 switch 里。这样补全菜单
/// 和帮助面板可以共用同一份清单，不会出现「菜单里有、敲了却提示未知命令」。
class SlashCommandSpec {
  const SlashCommandSpec({
    required this.name,
    required this.description,
    this.args = '',
    this.pluginName = '',
    this.aliases = const <String>[],
  });

  /// 带斜杠的命令名，例如 `/help`。
  final String name;

  /// 一句话说明，菜单和帮助面板都用它。
  final String description;

  /// 参数提示，例如 `<文本>`。没有参数时是空串。
  final String args;

  /// 插件命令的归属插件名；内置命令是空串。
  final String pluginName;

  /// 别名（不带斜杠）。只参与匹配，补全时仍然填 [name]。
  ///
  /// `/regenerate` 这种长短写法都能用，但菜单里只列一个，
  /// 否则一屏全是重复项。
  final List<String> aliases;

  bool get isPlugin => pluginName.isNotEmpty;

  /// 名字本身（去掉开头的斜杠）。
  String get bareName => name.startsWith('/') ? name.substring(1) : name;

  /// 展示用的完整写法，例如 `/sys <文本>`。
  String get usage => args.isEmpty ? name : '$name $args';
}

/// 内置命令清单。
///
/// 顺序就是菜单里的默认顺序：越常用的越靠前。`/help` 放第一个是因为
/// 用户第一次打开这个菜单时，最想知道的正是「都有什么」。
List<SlashCommandSpec> builtinSlashCommands() => const <SlashCommandSpec>[
      SlashCommandSpec(
        name: '/help',
        description: '显示这份命令列表',
      ),
      SlashCommandSpec(
        name: '/regen',
        description: '重新生成最后一条回复',
        aliases: <String>['regenerate'],
      ),
      SlashCommandSpec(
        name: '/continue',
        description: '接着往下写（不新增用户消息）',
      ),
      SlashCommandSpec(
        name: '/swipe',
        description: '为最后一条回复换一个候选',
      ),
      SlashCommandSpec(
        name: '/impersonate',
        description: '以你的身份生成一条消息',
      ),
      SlashCommandSpec(
        name: '/stop',
        description: '停止当前生成',
      ),
      SlashCommandSpec(
        name: '/img',
        description: '用生图模型画一张图',
        args: '[描述]',
        aliases: <String>['image'],
      ),
      SlashCommandSpec(
        name: '/sys',
        description: '插入一条系统消息',
        args: '<文本>',
        aliases: <String>['system'],
      ),
      SlashCommandSpec(
        name: '/note',
        description: '编辑作者注（Author\'s Note）',
      ),
      SlashCommandSpec(
        name: '/preset',
        description: '编辑对话预设',
      ),
      SlashCommandSpec(
        name: '/world',
        description: '选择生效的世界书',
      ),
      SlashCommandSpec(
        name: '/inspect',
        description: '查看实际发送的提示词',
      ),
      SlashCommandSpec(
        name: '/compress',
        description: '压缩上下文（旧消息折成摘要）',
      ),
      SlashCommandSpec(
        name: '/split',
        description: '开 / 关「分条发送」',
      ),
      SlashCommandSpec(
        name: '/chat',
        description: '切到聊天模式（回复很短）',
      ),
      SlashCommandSpec(
        name: '/roleplay',
        description: '切到对话模式（可写长段落）',
      ),
      SlashCommandSpec(
        name: '/branch',
        description: '从最后一条消息分叉',
      ),
      SlashCommandSpec(
        name: '/hide',
        description: '隐藏最后一条消息（不进提示词）',
      ),
      SlashCommandSpec(
        name: '/del',
        description: '删除最后一条消息',
      ),
      SlashCommandSpec(
        name: '/clear',
        description: '清空当前对话',
      ),
      SlashCommandSpec(
        name: '/logs',
        description: '查看运行日志',
      ),
    ];

/// 内置命令 + 已启用插件的命令。
///
/// 与内置命令同名的插件命令会被跳过：`_handleSlashCommand` 先走内置的
/// switch，补全出来也只会执行内置那条，列在菜单里等于骗人。
/// 真要调用插件的同名命令，仍然可以手敲 `插件id:命令名`。
List<SlashCommandSpec> buildSlashCommandSpecs(
  List<PluginCommandEntry> pluginCommands,
) {
  final list = <SlashCommandSpec>[...builtinSlashCommands()];
  final taken = <String>{for (final spec in list) spec.bareName.toLowerCase()};

  for (final entry in pluginCommands) {
    final bare = PluginManager.stripCommandPrefix(entry.command.name);
    if (bare.isEmpty) continue;
    if (!taken.add(bare.toLowerCase())) continue;
    list.add(SlashCommandSpec(
      name: '/$bare',
      description: entry.command.description.trim(),
      args: entry.command.usage.trim(),
      pluginName: entry.pluginName,
      aliases: <String>['${entry.pluginId}:$bare'],
    ));
  }
  return list;
}

/// 「用户此刻正在敲命令名」的解析结果。
class SlashQuery {
  const SlashQuery({
    required this.term,
    required this.start,
    required this.end,
  });

  /// 斜杠之后已经输入的部分（小写）。空串表示只敲了一个 `/`。
  final String term;

  /// 斜杠在整段文本里的下标（补全时的替换起点）。
  final int start;

  /// 替换终点（通常就是光标位置）。
  final int end;
}

/// 判断当前输入是不是「正在敲命令名」，是就返回替换范围。
///
/// 只在整条消息以 `/` 开头、且还没敲空格（没进入参数）时返回非空。
/// 一旦开始写参数，`/search 天气` 里的 `天气` 不该继续弹菜单。
SlashQuery? parseSlashQuery(String text, {int? caret}) {
  if (text.isEmpty) return null;

  var pos = caret ?? text.length;
  if (pos < 0 || pos > text.length) pos = text.length;

  final before = text.substring(0, pos);
  // 前面有空白就不当命令：`_send` 用的是 trim 后的文本，但补全菜单
  // 只处理「从第一个字符就是斜杠」的情况，否则 `   /he` 替换范围会错位。
  if (before.trimLeft() != before) return null;
  if (!before.startsWith('/')) return null;
  if (RegExp(r'\s').hasMatch(before)) return null;

  return SlashQuery(
    term: before.substring(1).toLowerCase(),
    start: 0,
    end: pos,
  );
}

/// 按关键词过滤并排序，最多返回 [limit] 条。
///
/// 排序规则：完全同名 > 前缀命中 > 名字包含 > 说明里包含。
/// 同级保持原有顺序（内置在前、插件在后），这样 `/` 一下先看到常用命令。
List<SlashCommandSpec> filterSlashCommands(
  List<SlashCommandSpec> all,
  String term, {
  int limit = 8,
}) {
  final query = term.trim().toLowerCase();
  if (query.isEmpty) {
    return all.take(limit).toList(growable: false);
  }

  final scored = <_ScoredCommand>[];
  for (var i = 0; i < all.length; i++) {
    final score = _scoreCommand(all[i], query);
    if (score < 0) continue;
    scored.add(_ScoredCommand(spec: all[i], score: score, order: i));
  }
  scored.sort((a, b) {
    final byScore = a.score.compareTo(b.score);
    return byScore != 0 ? byScore : a.order.compareTo(b.order);
  });
  return scored
      .take(limit)
      .map((e) => e.spec)
      .toList(growable: false);
}

/// 分数越小越靠前；负数表示不匹配。
int _scoreCommand(SlashCommandSpec spec, String query) {
  final bare = spec.bareName.toLowerCase();
  if (bare == query) return 0;
  if (bare.startsWith(query)) return 1;
  for (final alias in spec.aliases) {
    final a = alias.toLowerCase();
    if (a == query) return 0;
    if (a.startsWith(query)) return 1;
    if (a.contains(query)) return 2;
  }
  if (bare.contains(query)) return 2;
  if (spec.description.toLowerCase().contains(query)) return 3;
  if (spec.pluginName.toLowerCase().contains(query)) return 3;
  return -1;
}

class _ScoredCommand {
  const _ScoredCommand({
    required this.spec,
    required this.score,
    required this.order,
  });

  final SlashCommandSpec spec;
  final int score;
  final int order;
}
