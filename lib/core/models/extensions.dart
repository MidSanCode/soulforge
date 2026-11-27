/// 正则脚本的生效范围。
enum RegexTarget {
  /// 仅影响用户输入
  userInput,

  /// 仅影响 AI 输出
  aiOutput,

  /// 影响发送给模型的提示词
  prompt,

  /// 仅影响界面展示
  display,

  /// 影响滑动候选
  slashCommand,
}

extension RegexTargetLabel on RegexTarget {
  String get label {
    switch (this) {
      case RegexTarget.userInput:
        return '用户输入';
      case RegexTarget.aiOutput:
        return 'AI 输出';
      case RegexTarget.prompt:
        return '提示词';
      case RegexTarget.display:
        return '界面显示';
      case RegexTarget.slashCommand:
        return '斜杠命令';
    }
  }

  String get stName {
    switch (this) {
      case RegexTarget.userInput:
        return 'user_input';
      case RegexTarget.aiOutput:
        return 'ai_output';
      case RegexTarget.prompt:
        return 'prompt';
      case RegexTarget.display:
        return 'display';
      case RegexTarget.slashCommand:
        return 'slash_command';
    }
  }
}

/// 一条正则脚本（ST 的 Regex Extension）。
class RegexScript {
  RegexScript({
    required this.id,
    required this.name,
    this.findRegex = '',
    this.replaceString = '',
    this.disabled = false,
    this.markdownOnly = false,
    this.promptOnly = false,
    this.runOnEdit = false,
    this.placement = const <RegexTarget>[],
    this.substituteRegex = 0,
    this.trimStrings = const <String>[],
    this.ephemeral = 0,
    this.minDepth,
    this.maxDepth,
    this.groupId = '',
    this.groupName = '',
  });

  String id;
  String name;

  /// 查找正则（含 /pattern/flags 形式或裸 pattern）。
  String findRegex;
  String replaceString;
  bool disabled;

  /// 只对 markdown 渲染后的文本生效。
  bool markdownOnly;

  /// 只对提示词生效（不影响显示）。
  bool promptOnly;
  bool runOnEdit;
  List<RegexTarget> placement;

  /// 0 = 不替换宏；1 = 替换宏
  int substituteRegex;
  List<String> trimStrings;
  int ephemeral;
  int? minDepth;
  int? maxDepth;
  String groupId;
  String groupName;

  /// 拆出 pattern 与 flags，支持 `/abc/gi` 和 `abc` 两种写法。
  ({String pattern, bool caseSensitive, bool multiLine, bool dotAll}) parse() {
    final raw = findRegex.trim();
    if (raw.startsWith('/')) {
      final lastSlash = raw.lastIndexOf('/');
      if (lastSlash > 0) {
        final pattern = raw.substring(1, lastSlash);
        final flags = raw.substring(lastSlash + 1);
        return (
          pattern: pattern,
          caseSensitive: !flags.contains('i'),
          multiLine: flags.contains('m'),
          dotAll: flags.contains('s'),
        );
      }
    }
    return (pattern: raw, caseSensitive: false, multiLine: true, dotAll: true);
  }

  RegExp buildRegExp() {
    final p = parse();
    final buffer = StringBuffer();
    if (p.multiLine) buffer.write('m');
    if (p.dotAll) buffer.write('s');
    if (!p.caseSensitive) buffer.write('i');
    try {
      return RegExp(p.pattern, multiLine: p.multiLine, dotAll: p.dotAll, caseSensitive: p.caseSensitive);
    } catch (_) {
      // 非法正则退化为字面量匹配，避免整体崩溃
      return RegExp(RegExp.escape(p.pattern), multiLine: p.multiLine, caseSensitive: false);
    }
  }

  bool appliesTo(RegexTarget target) => !disabled && placement.contains(target);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'scriptName': name,
        'findRegex': findRegex,
        'replaceString': replaceString,
        'disabled': disabled,
        'markdownOnly': markdownOnly,
        'promptOnly': promptOnly,
        'runOnEdit': runOnEdit,
        'placement': placement.map((e) => e.stName).toList(),
        'substituteRegex': substituteRegex,
        'trimStrings': trimStrings,
        'ephemeral': ephemeral,
        'minDepth': minDepth,
        'maxDepth': maxDepth,
        'groupId': groupId,
        'groupName': groupName,
      };

  factory RegexScript.fromJson(Map<String, dynamic> json) {
    final rawPlacement = json['placement'];
    final placement = <RegexTarget>[];
    if (rawPlacement is List) {
      for (final p in rawPlacement) {
        final s = p.toString();
        for (final t in RegexTarget.values) {
          if (t.stName == s) placement.add(t);
        }
      }
    }
    if (placement.isEmpty) placement.add(RegexTarget.aiOutput);

    return RegexScript(
      id: (json['id'] ?? json['scriptName'] ?? DateTime.now().microsecondsSinceEpoch.toString()).toString(),
      name: (json['scriptName'] ?? json['name'] ?? 'Regex').toString(),
      findRegex: (json['findRegex'] ?? '').toString(),
      replaceString: (json['replaceString'] ?? '').toString(),
      disabled: json['disabled'] == true,
      markdownOnly: json['markdownOnly'] == true,
      promptOnly: json['promptOnly'] == true,
      runOnEdit: json['runOnEdit'] == true,
      placement: placement,
      substituteRegex: (json['substituteRegex'] as num?)?.toInt() ?? 0,
      trimStrings: (json['trimStrings'] is List)
          ? (json['trimStrings'] as List).map((e) => e.toString()).toList()
          : <String>[],
      ephemeral: (json['ephemeral'] as num?)?.toInt() ?? 0,
      minDepth: (json['minDepth'] as num?)?.toInt(),
      maxDepth: (json['maxDepth'] as num?)?.toInt(),
      groupId: (json['groupId'] ?? '').toString(),
      groupName: (json['groupName'] ?? '').toString(),
    );
  }
}

/// 快捷回复按钮。
class QuickReply {
  QuickReply({
    required this.id,
    required this.label,
    required this.message,
    this.icon = 'chat',
    this.tooltip = '',
    this.showLabel = true,
    this.isHidden = false,
    this.automationId = '',
    this.scope = 'global',
    this.contextList = const <String>[],
    this.injectAs = 'user',
  });

  String id;
  String label;

  /// 点击后发送/插入的内容，支持斜杠命令与宏。
  String message;
  String icon;
  String tooltip;
  bool showLabel;
  bool isHidden;
  String automationId;

  /// global / character / chat
  String scope;
  List<String> contextList;

  /// user / assistant / system
  String injectAs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'label': label,
        'message': message,
        'icon': icon,
        'tooltip': tooltip,
        'showLabel': showLabel,
        'isHidden': isHidden,
        'automationId': automationId,
        'scope': scope,
        'contextList': contextList,
        'injectAs': injectAs,
      };

  factory QuickReply.fromJson(Map<String, dynamic> json) => QuickReply(
        id: (json['id'] ?? DateTime.now().microsecondsSinceEpoch.toString()).toString(),
        label: (json['label'] ?? json['mes'] ?? '').toString(),
        message: (json['message'] ?? json['mes'] ?? '').toString(),
        icon: (json['icon'] ?? 'chat').toString(),
        tooltip: (json['tooltip'] ?? '').toString(),
        showLabel: json['showLabel'] != false,
        isHidden: json['isHidden'] == true,
        automationId: (json['automationId'] ?? '').toString(),
        scope: (json['scope'] ?? 'global').toString(),
        contextList: (json['contextList'] is List)
            ? (json['contextList'] as List).map((e) => e.toString()).toList()
            : <String>[],
        injectAs: (json['injectAs'] ?? 'user').toString(),
      );
}

/// 扩展清单（第三方扩展的 manifest）。
class ExtensionManifest {
  ExtensionManifest({
    required this.id,
    required this.name,
    this.version = '1.0.0',
    this.author = '',
    this.description = '',
    this.type = 'script',
    this.entryPoint = '',
    this.enabled = false,
    this.permissions = const <String>[],
    this.settings = const <String, dynamic>{},
    this.installedAt = 0,
    this.source = '',
  });

  String id;
  String name;
  String version;
  String author;
  String description;

  /// script / ui / prompt / connection / tts / image
  String type;
  String entryPoint;
  bool enabled;
  List<String> permissions;
  Map<String, dynamic> settings;
  int installedAt;
  String source;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'version': version,
        'author': author,
        'description': description,
        'type': type,
        'entryPoint': entryPoint,
        'enabled': enabled,
        'permissions': permissions,
        'settings': settings,
        'installedAt': installedAt,
        'source': source,
      };

  factory ExtensionManifest.fromJson(Map<String, dynamic> json) => ExtensionManifest(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? 'Extension').toString(),
        version: (json['version'] ?? '1.0.0').toString(),
        author: (json['author'] ?? '').toString(),
        description: (json['description'] ?? '').toString(),
        type: (json['type'] ?? 'script').toString(),
        entryPoint: (json['entryPoint'] ?? '').toString(),
        enabled: json['enabled'] == true,
        permissions: (json['permissions'] is List)
            ? (json['permissions'] as List).map((e) => e.toString()).toList()
            : <String>[],
        settings: json['settings'] is Map
            ? Map<String, dynamic>.from(json['settings'] as Map)
            : <String, dynamic>{},
        installedAt: (json['installedAt'] as num?)?.toInt() ?? 0,
        source: (json['source'] ?? '').toString(),
      );
}

/// 作者注（Author's Note）。
class AuthorNote {
  AuthorNote({
    this.content = '',
    this.depth = 4,
    this.role = 0,
    this.enabled = false,
    this.scanDepth = 2,
    this.insertPosition = 1,
    this.insertType = 0,
  });

  String content;

  /// 插入深度（从最新消息往前数）。
  int depth;

  /// 0=system, 1=user, 2=assistant
  int role;
  bool enabled;
  int scanDepth;

  /// 1 = 聊天内深度插入, 2 = 追加到提示词末尾
  int insertPosition;

  /// 0 = 平铺, 1 = 加方括号包裹
  int insertType;

  String wrap(String text) {
    if (insertType == 1) return '[$text]';
    return text;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'content': content,
        'depth': depth,
        'role': role,
        'enabled': enabled,
        'scanDepth': scanDepth,
        'insertPosition': insertPosition,
        'insertType': insertType,
      };

  factory AuthorNote.fromJson(Map<String, dynamic> json) => AuthorNote(
        content: (json['content'] ?? '').toString(),
        depth: (json['depth'] as num?)?.toInt() ?? 4,
        role: (json['role'] as num?)?.toInt() ?? 0,
        enabled: json['enabled'] == true,
        scanDepth: (json['scanDepth'] as num?)?.toInt() ?? 2,
        insertPosition: (json['insertPosition'] as num?)?.toInt() ?? 1,
        insertType: (json['insertType'] as num?)?.toInt() ?? 0,
      );
}
