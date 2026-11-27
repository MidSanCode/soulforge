import 'dart:convert';

/// 插件权限。
///
/// 设计原则：**默认拒绝**。插件只有显式声明并被用户批准的能力，
/// 没有声明的能力一律不可用。危险权限需要额外的用户确认。
enum PluginPermission {
  /// 读取角色卡内容
  readCharacters,

  /// 修改角色卡
  writeCharacters,

  /// 读取对话记录
  readChats,

  /// 修改对话记录（插入/删除消息）
  writeChats,

  /// 读取世界书
  readWorlds,

  /// 修改世界书
  writeWorlds,

  /// 读取预设与设置
  readSettings,

  /// 修改设置
  writeSettings,

  /// 发送网络请求
  network,

  /// 读取本地文件系统
  filesystemRead,

  /// 写入本地文件系统
  filesystemWrite,

  /// 访问剪贴板
  clipboard,

  /// 显示通知
  notifications,

  /// 注册 UI 面板
  uiPanels,

  /// 注册斜杠命令
  slashCommands,

  /// 拦截并修改提示词（高风险：可注入任意内容）
  interceptPrompts,

  /// 拦截并修改 AI 输出（高风险）
  interceptOutput,

  /// 调用 LLM（消耗额度）
  callLlm,

  /// 语音合成
  tts,

  /// 图像生成
  imageGen,

  /// 持久化存储（插件私有）
  storage,

  /// 驱动角色立绘（Live2D 式渲染通道）
  characterSprite,

  /// 执行 AI 自迭代
  runIteration,

  /// 定时任务（后台周期执行）
  timers,

  /// 读取其他插件的数据
  crossPluginData,

  /// 把能力注册成「AI 可调用的工具」
  ///
  /// 单独一项而不是复用 [slashCommands]：斜杠命令是**用户**主动敲的，
  /// AI 工具是**模型**自己决定调的。后者意味着插件的代码会在你不知情的
  /// 情况下被反复执行（还可能带着 network 权限），风险等级不同。
  aiTools,
}

extension PluginPermissionInfo on PluginPermission {
  /// 标识符（写入 manifest 的字符串）。
  String get id {
    switch (this) {
      case PluginPermission.readCharacters:
        return 'read:characters';
      case PluginPermission.writeCharacters:
        return 'write:characters';
      case PluginPermission.readChats:
        return 'read:chats';
      case PluginPermission.writeChats:
        return 'write:chats';
      case PluginPermission.readWorlds:
        return 'read:worlds';
      case PluginPermission.writeWorlds:
        return 'write:worlds';
      case PluginPermission.readSettings:
        return 'read:settings';
      case PluginPermission.writeSettings:
        return 'write:settings';
      case PluginPermission.network:
        return 'network';
      case PluginPermission.filesystemRead:
        return 'fs:read';
      case PluginPermission.filesystemWrite:
        return 'fs:write';
      case PluginPermission.clipboard:
        return 'clipboard';
      case PluginPermission.notifications:
        return 'notifications';
      case PluginPermission.uiPanels:
        return 'ui:panels';
      case PluginPermission.slashCommands:
        return 'slash:commands';
      case PluginPermission.interceptPrompts:
        return 'intercept:prompts';
      case PluginPermission.interceptOutput:
        return 'intercept:output';
      case PluginPermission.callLlm:
        return 'llm:call';
      case PluginPermission.tts:
        return 'tts';
      case PluginPermission.imageGen:
        return 'image:gen';
      case PluginPermission.storage:
        return 'storage';
      case PluginPermission.characterSprite:
        return 'sprite:control';
      case PluginPermission.runIteration:
        return 'iteration:run';
      case PluginPermission.timers:
        return 'timers';
      case PluginPermission.crossPluginData:
        return 'plugins:shared';
      case PluginPermission.aiTools:
        return 'ai:tools';
    }
  }

  String get label {
    switch (this) {
      case PluginPermission.readCharacters:
        return '读取角色卡';
      case PluginPermission.writeCharacters:
        return '修改角色卡';
      case PluginPermission.readChats:
        return '读取对话记录';
      case PluginPermission.writeChats:
        return '修改对话记录';
      case PluginPermission.readWorlds:
        return '读取世界书';
      case PluginPermission.writeWorlds:
        return '修改世界书';
      case PluginPermission.readSettings:
        return '读取设置';
      case PluginPermission.writeSettings:
        return '修改设置';
      case PluginPermission.network:
        return '访问网络';
      case PluginPermission.filesystemRead:
        return '读取文件';
      case PluginPermission.filesystemWrite:
        return '写入文件';
      case PluginPermission.clipboard:
        return '访问剪贴板';
      case PluginPermission.notifications:
        return '发送通知';
      case PluginPermission.uiPanels:
        return '添加界面面板';
      case PluginPermission.slashCommands:
        return '注册斜杠命令';
      case PluginPermission.interceptPrompts:
        return '拦截提示词';
      case PluginPermission.interceptOutput:
        return '拦截 AI 输出';
      case PluginPermission.callLlm:
        return '调用 AI 模型';
      case PluginPermission.tts:
        return '语音合成';
      case PluginPermission.imageGen:
        return '生成图片';
      case PluginPermission.storage:
        return '本地存储';
      case PluginPermission.characterSprite:
        return '控制角色立绘';
      case PluginPermission.runIteration:
        return '执行 AI 自迭代';
      case PluginPermission.timers:
        return '后台定时任务';
      case PluginPermission.crossPluginData:
        return '读写其他插件数据';
      case PluginPermission.aiTools:
        return '注册 AI 可调用的工具';
    }
  }

  String get description {
    switch (this) {
      case PluginPermission.readCharacters:
        return '读取角色的名称、描述、开场白等内容';
      case PluginPermission.writeCharacters:
        return '修改或删除你的角色卡';
      case PluginPermission.readChats:
        return '读取你与角色的对话内容';
      case PluginPermission.writeChats:
        return '在对话中插入、修改或删除消息';
      case PluginPermission.readWorlds:
        return '读取世界书的条目与关键词';
      case PluginPermission.writeWorlds:
        return '修改或删除世界书内容';
      case PluginPermission.readSettings:
        return '读取预设、连接配置等设置（不含 API 密钥）';
      case PluginPermission.writeSettings:
        return '修改应用设置';
      case PluginPermission.network:
        return '向任意服务器发送和接收数据';
      case PluginPermission.filesystemRead:
        return '读取你设备上的文件';
      case PluginPermission.filesystemWrite:
        return '在你设备上创建或修改文件';
      case PluginPermission.clipboard:
        return '读取或写入剪贴板内容';
      case PluginPermission.notifications:
        return '在系统中显示通知';
      case PluginPermission.uiPanels:
        return '在应用界面中添加自定义面板';
      case PluginPermission.slashCommands:
        return '注册可通过斜杠调用的命令';
      case PluginPermission.interceptPrompts:
        return '在发送给 AI 之前修改提示词内容';
      case PluginPermission.interceptOutput:
        return '在显示之前修改 AI 的回复';
      case PluginPermission.callLlm:
        return '调用已配置的 AI 模型（会消耗你的额度）';
      case PluginPermission.tts:
        return '使用语音合成朗读文本';
      case PluginPermission.imageGen:
        return '调用图像生成服务';
      case PluginPermission.storage:
        return '在本地保存插件自己的数据';
      case PluginPermission.characterSprite:
        return '改变角色立绘的显示状态（表情、动作、位置）';
      case PluginPermission.runIteration:
        return '让 AI 修改角色设定（每次都会留下可回滚的记录）';
      case PluginPermission.timers:
        return '在你没有操作时也在后台周期运行';
      case PluginPermission.crossPluginData:
        return '读取或修改其他插件保存的数据';
      case PluginPermission.aiTools:
        return '把功能暴露给 AI，让模型在聊天中自行调用（会真的执行插件代码）';
    }
  }

  /// 是否属于高风险权限（需要额外的强提示）。
  bool get isDangerous {
    switch (this) {
      case PluginPermission.network:
      case PluginPermission.filesystemRead:
      case PluginPermission.filesystemWrite:
      case PluginPermission.writeCharacters:
      case PluginPermission.writeChats:
      case PluginPermission.writeWorlds:
      case PluginPermission.writeSettings:
      case PluginPermission.interceptPrompts:
      case PluginPermission.interceptOutput:
      case PluginPermission.callLlm:
      case PluginPermission.runIteration:
      case PluginPermission.crossPluginData:
      case PluginPermission.aiTools:
        return true;
      default:
        return false;
    }
  }

  /// 风险等级：0 低、1 中、2 高。
  int get riskLevel {
    if (isDangerous) return 2;
    switch (this) {
      case PluginPermission.readCharacters:
      case PluginPermission.readChats:
      case PluginPermission.readWorlds:
      case PluginPermission.readSettings:
      case PluginPermission.clipboard:
      case PluginPermission.storage:
      case PluginPermission.timers:
        return 1;
      default:
        return 0;
    }
  }

  static PluginPermission? fromId(String id) {
    for (final p in PluginPermission.values) {
      if (p.id == id) return p;
    }
    return null;
  }
}

/// 插件来源，决定信任级别。
enum PluginSource {
  /// 内置（随应用发布）
  builtin,

  /// 从本地文件安装（用户自己提供）
  local,

  /// 从 URL 安装（有签名则可信）
  remote,

  /// 从商店安装（已验证）
  store,

  /// AI 生成（最高不确定度，必须强提示）
  aiGenerated,
}

extension PluginSourceInfo on PluginSource {
  String get label {
    switch (this) {
      case PluginSource.builtin:
        return '内置';
      case PluginSource.local:
        return '本地安装';
      case PluginSource.remote:
        return '远程安装';
      case PluginSource.store:
        return '商店';
      case PluginSource.aiGenerated:
        return 'AI 生成';
    }
  }

  /// 是否默认可信（跳过未验证警告）。
  bool get isTrusted => this == PluginSource.builtin || this == PluginSource.store;
}

/// 插件清单（`plugin.json`）。
class PluginManifest {
  PluginManifest({
    required this.id,
    required this.name,
    this.version = '1.0.0',
    this.author = '',
    this.description = '',
    this.homepage = '',
    this.license = '',
    this.apiVersion = 1,
    this.minAppVersion,
    this.entry = 'main.js',
    this.permissions = const <PluginPermission>[],
    this.optionalPermissions = const <PluginPermission>[],
    this.source = PluginSource.local,
    this.signature,
    this.publicKey,
    this.tags = const <String>[],
    this.settings = const <PluginSetting>[],
    this.installedAt = 0,
    this.enabled = false,
    this.grantedPermissions = const <PluginPermission>[],
    this.warningAcknowledged = false,
    this.scripts = const <String>[],
    this.assets = const <String>[],
    this.commands = const <PluginCommand>[],
    this.tools = const <PluginTool>[],
    this.memoryLimitMb = 64,
    this.timeoutMs = 2000,
  });

  String id;
  String name;
  String version;
  String author;
  String description;
  String homepage;
  String license;

  /// 插件 API 版本，与宿主兼容性相关。
  int apiVersion;

  /// 要求的最低应用版本。
  String? minAppVersion;

  /// 入口脚本文件名。
  String entry;

  /// 必需的权限（缺失则无法启用）。
  List<PluginPermission> permissions;

  /// 可选权限（用户可拒绝，插件应能降级运行）。
  List<PluginPermission> optionalPermissions;

  PluginSource source;

  /// 作者签名（Base64）。
  String? signature;

  /// 签名公钥（PEM）。
  String? publicKey;

  List<String> tags;

  /// 插件声明的设置项。
  List<PluginSetting> settings;

  int installedAt;
  bool enabled;

  /// 用户实际批准的权限（可能是 [permissions] 的子集，或包含部分可选权限）。
  List<PluginPermission> grantedPermissions;

  /// 用户是否已确认过「未验证插件」风险提示。
  bool warningAcknowledged;

  /// 额外要加载的脚本（按顺序，entry 在最前）。
  List<String> scripts;

  /// 随插件分发的资源文件（相对路径）。
  List<String> assets;

  /// 插件注册的斜杠命令（清单里声明，实际注册由宿主校验权限）。
  List<PluginCommand> commands;

  /// 暴露给 AI 的工具（模型可自行调用）。
  ///
  /// 与 [commands] 的区别：命令由用户输入，工具由模型决定何时调用。
  List<PluginTool> tools;

  /// QuickJS 内存上限（MB）。
  int memoryLimitMb;

  /// 单次脚本执行超时（毫秒）。
  int timeoutMs;

  /// 是否有有效签名。
  bool get isSigned => signature != null && signature!.isNotEmpty && publicKey != null;

  /// 是否需要显示「未验证插件」警告。
  ///
  /// 规则：非内置/商店来源，且没有有效签名 → 必须警告。
  bool get needsWarning => !source.isTrusted && !isSigned;

  /// 是否需要强警告（AI 生成的插件风险最高）。
  bool get needsStrongWarning => source == PluginSource.aiGenerated;

  /// 用户是否已明确接受风险（未验证插件必须确认后才能启用）。
  bool get canEnableSafely => !needsWarning || warningAcknowledged;

  /// 是否已被用户授予某权限。
  bool hasPermission(PluginPermission p) => grantedPermissions.contains(p);

  /// 是否有任一危险权限。
  bool get hasDangerousPermissions => permissions.any((p) => p.isDangerous);

  /// 危险权限列表。
  List<PluginPermission> get dangerousPermissions =>
      allPermissions.where((p) => p.isDangerous).toList();

  /// 所有权限（必需 + 可选）。
  List<PluginPermission> get allPermissions =>
      <PluginPermission>{...permissions, ...optionalPermissions}.toList();

  /// 缺少的必需权限。
  List<PluginPermission> get missingRequiredPermissions =>
      permissions.where((p) => !grantedPermissions.contains(p)).toList();

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'version': version,
        'author': author,
        'description': description,
        'homepage': homepage,
        'license': license,
        'api_version': apiVersion,
        if (minAppVersion != null) 'min_app_version': minAppVersion,
        'entry': entry,
        'permissions': permissions.map((p) => p.id).toList(),
        'optional_permissions': optionalPermissions.map((p) => p.id).toList(),
        'source': source.name,
        if (signature != null) 'signature': signature,
        if (publicKey != null) 'public_key': publicKey,
        'tags': tags,
        'settings': settings.map((s) => s.toJson()).toList(),
        'installed_at': installedAt,
        'enabled': enabled,
        'granted_permissions': grantedPermissions.map((p) => p.id).toList(),
        'warning_acknowledged': warningAcknowledged,
        'scripts': scripts,
        'assets': assets,
        'commands': commands.map((c) => c.toJson()).toList(),
        'tools': tools.map((t) => t.toJson()).toList(),
        'memory_limit_mb': memoryLimitMb,
        'timeout_ms': timeoutMs,
      };

  String toJsonString() => const JsonEncoder.withIndent('\t').convert(toJson());

  factory PluginManifest.fromJson(Map<String, dynamic> json) {
    List<PluginPermission> parsePerms(String key) {
      final raw = json[key];
      if (raw is! List) return <PluginPermission>[];
      final result = <PluginPermission>[];
      for (final item in raw) {
        final p = PluginPermissionInfo.fromId(item.toString());
        if (p != null) result.add(p);
      }
      return result;
    }

    return PluginManifest(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      version: (json['version'] ?? '1.0.0').toString(),
      author: (json['author'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      homepage: (json['homepage'] ?? '').toString(),
      license: (json['license'] ?? '').toString(),
      apiVersion: (json['api_version'] as num?)?.toInt() ?? 1,
      minAppVersion: json['min_app_version']?.toString(),
      entry: (json['entry'] ?? 'main.js').toString(),
      permissions: parsePerms('permissions'),
      optionalPermissions: parsePerms('optional_permissions'),
      source: PluginSource.values.firstWhere(
        (s) => s.name == (json['source'] ?? 'local').toString(),
        orElse: () => PluginSource.local,
      ),
      signature: json['signature']?.toString(),
      publicKey: json['public_key']?.toString(),
      tags: (json['tags'] is List)
          ? (json['tags'] as List).map((e) => e.toString()).toList()
          : <String>[],
      settings: (json['settings'] is List)
          ? (json['settings'] as List)
              .whereType<Map>()
              .map((e) => PluginSetting.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : <PluginSetting>[],
      installedAt: (json['installed_at'] as num?)?.toInt() ?? 0,
      enabled: json['enabled'] == true,
      grantedPermissions: parsePerms('granted_permissions'),
      warningAcknowledged: json['warning_acknowledged'] == true,
      scripts: (json['scripts'] is List)
          ? (json['scripts'] as List).map((e) => e.toString()).toList()
          : <String>[],
      assets: (json['assets'] is List)
          ? (json['assets'] as List).map((e) => e.toString()).toList()
          : <String>[],
      commands: (json['commands'] is List)
          ? (json['commands'] as List)
              .whereType<Map>()
              .map((e) => PluginCommand.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : <PluginCommand>[],
      tools: (json['tools'] is List)
          ? (json['tools'] as List)
              .whereType<Map>()
              .map((e) => PluginTool.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : <PluginTool>[],
      memoryLimitMb: (json['memory_limit_mb'] as num?)?.toInt() ?? 64,
      timeoutMs: (json['timeout_ms'] as num?)?.toInt() ?? 2000,
    );
  }
}

/// 插件声明的斜杠命令。
class PluginCommand {
  PluginCommand({
    required this.name,
    this.description = '',
    this.usage = '',
    this.requires = const <PluginPermission>[],
  });

  /// 不带斜杠的命令名，例如 `weather`。
  final String name;
  final String description;
  final String usage;

  /// 执行该命令需要具备的权限（宿主二次校验）。
  final List<PluginPermission> requires;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'description': description,
        'usage': usage,
        'requires': requires.map((p) => p.id).toList(),
      };

  factory PluginCommand.fromJson(Map<String, dynamic> json) => PluginCommand(
        name: (json['name'] ?? '').toString(),
        description: (json['description'] ?? '').toString(),
        usage: (json['usage'] ?? '').toString(),
        requires: (json['requires'] is List)
            ? (json['requires'] as List)
                .map((e) => PluginPermissionInfo.fromId(e.toString()))
                .whereType<PluginPermission>()
                .toList()
            : <PluginPermission>[],
      );
}

/// 插件声明的「AI 可调用工具」。
///
/// 清单里只写元数据（名字、说明、参数），真正的实现是 JS 函数
/// [jsFunction]。宿主把它拼进系统提示词，模型按约定格式调用。
class PluginTool {
  PluginTool({
    required this.name,
    this.description = '',
    this.jsFunction = '',
    this.params = const <PluginToolParam>[],
    this.requires = const <PluginPermission>[],
  });

  /// 工具名，模型调用时用它匹配。建议蛇形：`web_search`。
  final String name;

  /// 给模型看的说明。写清楚「什么时候该用」，比写参数更重要。
  final String description;

  /// 实现该工具的 JS 函数名。留空则默认 `tool_<name>`。
  final String jsFunction;

  final List<PluginToolParam> params;

  /// 执行该工具额外要求的权限（宿主二次校验）。
  final List<PluginPermission> requires;

  String get effectiveFunction =>
      jsFunction.trim().isEmpty ? 'tool_$name' : jsFunction.trim();

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'description': description,
        if (jsFunction.isNotEmpty) 'function': jsFunction,
        'params': params.map((p) => p.toJson()).toList(),
        'requires': requires.map((p) => p.id).toList(),
      };

  factory PluginTool.fromJson(Map<String, dynamic> json) => PluginTool(
        name: (json['name'] ?? '').toString(),
        description: (json['description'] ?? '').toString(),
        jsFunction: (json['function'] ?? '').toString(),
        params: (json['params'] is List)
            ? (json['params'] as List)
                .whereType<Map>()
                .map((e) => PluginToolParam.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : <PluginToolParam>[],
        requires: (json['requires'] is List)
            ? (json['requires'] as List)
                .map((e) => PluginPermissionInfo.fromId(e.toString()))
                .whereType<PluginPermission>()
                .toList()
            : <PluginPermission>[],
      );
}

/// 工具的一个参数。
class PluginToolParam {
  PluginToolParam({
    required this.name,
    this.description = '',
    this.type = 'string',
    this.required = true,
  });

  final String name;
  final String description;

  /// `string` / `number` / `boolean`。
  final String type;
  final bool required;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'description': description,
        'type': type,
        'required': required,
      };

  factory PluginToolParam.fromJson(Map<String, dynamic> json) => PluginToolParam(
        name: (json['name'] ?? '').toString(),
        description: (json['description'] ?? '').toString(),
        type: (json['type'] ?? 'string').toString(),
        required: json['required'] != false,
      );
}

/// 插件声明的设置项。
class PluginSetting {
  PluginSetting({
    required this.key,
    required this.label,
    this.type = PluginSettingType.string,
    this.defaultValue,
    this.description = '',
    this.options = const <String>[],
    this.min,
    this.max,
  });

  final String key;
  final String label;
  final PluginSettingType type;
  final dynamic defaultValue;
  final String description;
  final List<String> options;
  final double? min;
  final double? max;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'key': key,
        'label': label,
        'type': type.name,
        if (defaultValue != null) 'default': defaultValue,
        'description': description,
        if (options.isNotEmpty) 'options': options,
        if (min != null) 'min': min,
        if (max != null) 'max': max,
      };

  factory PluginSetting.fromJson(Map<String, dynamic> json) => PluginSetting(
        key: (json['key'] ?? '').toString(),
        label: (json['label'] ?? '').toString(),
        type: PluginSettingType.values.firstWhere(
          (t) => t.name == (json['type'] ?? 'string').toString(),
          orElse: () => PluginSettingType.string,
        ),
        defaultValue: json['default'],
        description: (json['description'] ?? '').toString(),
        options: (json['options'] is List)
            ? (json['options'] as List).map((e) => e.toString()).toList()
            : <String>[],
        min: (json['min'] as num?)?.toDouble(),
        max: (json['max'] as num?)?.toDouble(),
      );
}

enum PluginSettingType { string, number, boolean, select, text }
