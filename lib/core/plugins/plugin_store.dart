import 'dart:convert';
import 'dart:typed_data';

import '../io/app_paths.dart';
import 'plugin_manifest.dart';

/// 插件文件与元数据的持久化。
///
/// 存储布局：
/// ```
/// plugins/<pluginId>/plugin.json   清单
/// plugins/<pluginId>/main.js       入口脚本
/// plugins/<pluginId>/...           其余脚本与资源
/// plugins/<pluginId>/data/         插件私有存储（storage 权限）
/// ```
/// 一个装不上 / 读不出来的插件目录。
///
/// 为什么要把这个报出来：以前 `loadAll` 遇到坏清单只是 `continue`，
/// 磁盘上有 3 个插件、界面上只有 2 个，而且没有任何解释——用户只会
/// 觉得「数目显示不对」。现在把这些目录连同原因一起交给界面。
class PluginDirProblem {
  const PluginDirProblem({required this.dir, required this.reason});

  /// 目录名（`plugins/<dir>`）。
  final String dir;

  /// 给人看的原因。
  final String reason;
}

/// 扫描结果：能用的插件 + 读不出来的目录。
class PluginScanResult {
  const PluginScanResult({required this.plugins, required this.problems});

  final List<PluginManifest> plugins;
  final List<PluginDirProblem> problems;
}

class PluginStore {
  PluginStore(this.paths);

  final AppPaths paths;

  /// 加载全部已安装插件（只要插件，丢掉问题目录）。
  Future<List<PluginManifest>> loadAll() async => (await scan()).plugins;

  /// 扫描插件目录，顺便把「读不出来」的目录收集出来。
  ///
  /// 三种异常都会被记成问题目录而不是静默跳过：
  /// - 目录里没有 `plugin.json`（装到一半被打断 / 用户手动塞了目录）
  /// - `plugin.json` 不是合法 JSON
  /// - 两个目录声明了同一个 id（旧版本用时间戳后缀装过两次，
  ///   会显示成两张一模一样的卡片，数目自然对不上）
  Future<PluginScanResult> scan() async {
    final dirs = await JsonStore.listDirs(paths.pluginsDir);
    final plugins = <PluginManifest>[];
    final problems = <PluginDirProblem>[];
    final seenIds = <String>{};

    for (final dir in dirs) {
      final manifestPath = AppPaths.joinPath(paths.pluginDirFor(dir), 'plugin.json');
      final json = await JsonStore.readMap(manifestPath);
      if (json == null) {
        problems.add(PluginDirProblem(dir: dir, reason: '目录里没有可读的 plugin.json'));
        continue;
      }
      PluginManifest manifest;
      try {
        manifest = PluginManifest.fromJson(json);
      } catch (e) {
        problems.add(PluginDirProblem(dir: dir, reason: '清单解析失败：$e'));
        continue;
      }
      if (manifest.id.isEmpty) manifest.id = dir;

      if (!seenIds.add(manifest.id)) {
        problems.add(PluginDirProblem(
          dir: dir,
          reason: '和已加载的插件重复（同一个 id：${manifest.id}）',
        ));
        continue;
      }
      plugins.add(manifest);
    }

    plugins.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return PluginScanResult(plugins: plugins, problems: problems);
  }

  /// 保存清单。
  Future<void> save(PluginManifest plugin) async {
    await JsonStore.writeAtomic(
      AppPaths.joinPath(paths.pluginDirFor(plugin.id), 'plugin.json'),
      plugin.toJsonString(),
    );
  }

  /// 卸载插件（删除整个目录，包括数据）。
  Future<void> delete(String id) async {
    await JsonStore.delete(paths.pluginDirFor(id));
  }

  /// 读取插件脚本内容。
  Future<String?> readScript(String pluginId, String fileName) {
    return JsonStore.readString(AppPaths.joinPath(paths.pluginDirFor(pluginId), fileName));
  }

  /// 读取插件资源（图片等）。
  Future<Uint8List?> readAsset(String pluginId, String relativePath) {
    return JsonStore.readBytes(AppPaths.joinPath(paths.pluginDirFor(pluginId), relativePath));
  }

  /// 写入插件脚本。
  Future<void> writeScript(String pluginId, String fileName, String content) {
    return JsonStore.writeAtomic(
      AppPaths.joinPath(paths.pluginDirFor(pluginId), fileName),
      content,
    );
  }

  /// 写入插件资源。
  Future<void> writeAsset(String pluginId, String relativePath, List<int> bytes) {
    return JsonStore.writeBytes(
      AppPaths.joinPath(paths.pluginDirFor(pluginId), relativePath),
      bytes,
    );
  }

  /// 列出插件目录下的文件。
  Future<List<String>> listFiles(String pluginId) {
    return JsonStore.listFiles(paths.pluginDirFor(pluginId));
  }

  // ---------- 插件私有存储（storage 权限） ----------

  String _dataPath(String pluginId, String key) => AppPaths.joinPath(
        AppPaths.joinPath(paths.pluginDirFor(pluginId), 'data'),
        '${_safeKey(key)}.json',
      );

  static String _safeKey(String key) {
    final cleaned = key.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_');
    return cleaned.isEmpty ? 'unnamed' : cleaned;
  }

  Future<dynamic> readData(String pluginId, String key) async {
    final text = await JsonStore.readString(_dataPath(pluginId, key));
    if (text == null) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  Future<void> writeData(String pluginId, String key, dynamic value) async {
    await JsonStore.writeAtomic(_dataPath(pluginId, key), jsonEncode(value));
  }

  Future<void> deleteData(String pluginId, String key) async {
    await JsonStore.delete(_dataPath(pluginId, key));
  }

  /// 列出插件所有数据键。
  Future<List<String>> listDataKeys(String pluginId) async {
    final dir = AppPaths.joinPath(paths.pluginDirFor(pluginId), 'data');
    final names = await JsonStore.listFiles(dir);
    return names
        .where((n) => n.endsWith('.json'))
        .map((n) => n.substring(0, n.length - 5))
        .toList();
  }

  // ---------- 安装 ----------

  /// 从一个已解压到内存的插件包安装。
  ///
  /// [files] 是相对路径 → 内容的映射，必须包含 `plugin.json`。
  Future<PluginInstallResult> installFromFiles(
    Map<String, dynamic> files, {
    PluginSource source = PluginSource.local,
  }) async {
    final manifestRaw = files['plugin.json'];
    if (manifestRaw == null) {
      return PluginInstallResult.failure('插件包缺少 plugin.json');
    }

    Map<String, dynamic> manifestJson;
    try {
      final decoded = manifestRaw is String
          ? jsonDecode(manifestRaw)
          : (manifestRaw is Map ? Map<String, dynamic>.from(manifestRaw) : null);
      if (decoded is! Map) {
        return PluginInstallResult.failure('plugin.json 不是合法对象');
      }
      manifestJson = Map<String, dynamic>.from(decoded);
    } catch (e) {
      return PluginInstallResult.failure('plugin.json 解析失败: $e');
    }

    manifestJson['source'] = source.name;
    final manifest = PluginManifest.fromJson(manifestJson);

    final validation = validateManifest(manifest);
    if (validation != null) {
      return PluginInstallResult.failure(validation);
    }

    // 已存在则覆盖（保留用户的授权与开关状态）
    final existing = await _loadManifest(manifest.id);
    if (existing != null) {
      manifest
        ..grantedPermissions = existing.grantedPermissions
        ..enabled = existing.enabled
        ..installedAt = existing.installedAt
        ..warningAcknowledged = existing.warningAcknowledged;
    } else {
      manifest.installedAt = DateTime.now().millisecondsSinceEpoch;
    }

    // 落盘所有文件
    for (final entry in files.entries) {
      final name = entry.key;
      if (name == 'plugin.json') continue;
      final value = entry.value;
      final path = AppPaths.joinPath(paths.pluginDirFor(manifest.id), name);
      if (value is Uint8List) {
        await JsonStore.writeBytes(path, value);
      } else if (value is List<int>) {
        await JsonStore.writeBytes(path, value);
      } else {
        await JsonStore.writeString(path, value.toString());
      }
    }

    await save(manifest);
    return PluginInstallResult.ok(manifest, isUpdate: existing != null);
  }

  Future<PluginManifest?> _loadManifest(String id) async {
    final json = await JsonStore.readMap(
      AppPaths.joinPath(paths.pluginDirFor(id), 'plugin.json'),
    );
    if (json == null) return null;
    try {
      return PluginManifest.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  /// 校验清单的合法性，返回错误信息（null 表示通过）。
  static String? validateManifest(PluginManifest manifest) {
    if (manifest.id.trim().isEmpty) return '插件 id 不能为空';
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{1,63}$').hasMatch(manifest.id)) {
      return '插件 id 只能包含字母、数字、点、下划线与连字符（2-64 字符）';
    }
    if (manifest.name.trim().isEmpty) return '插件名不能为空';
    if (manifest.apiVersion > currentApiVersion) {
      return '插件要求 API v${manifest.apiVersion}，当前宿主只支持 v$currentApiVersion';
    }
    if (manifest.entry.trim().isEmpty) return 'entry 不能为空';
    if (manifest.entry.contains('..')) return 'entry 不能包含路径穿越';
    for (final s in manifest.scripts) {
      if (s.contains('..')) return 'scripts 不能包含路径穿越: $s';
    }
    if (manifest.timeoutMs <= 0 || manifest.timeoutMs > 60000) {
      return 'timeout_ms 必须在 1-60000 之间';
    }
    if (manifest.memoryLimitMb <= 0 || manifest.memoryLimitMb > 512) {
      return 'memory_limit_mb 必须在 1-512 之间';
    }
    for (final c in manifest.commands) {
      if (!RegExp(r'^[a-z0-9_-]{1,32}$').hasMatch(c.name)) {
        return '命令名不合法: ${c.name}（只允许小写字母、数字、- 和 _）';
      }
    }
    return null;
  }

  /// 当前宿主支持的插件 API 版本。
  static const int currentApiVersion = 2;
}

/// 插件安装结果。
class PluginInstallResult {
  PluginInstallResult({
    required this.ok,
    this.manifest,
    this.message = '',
    this.isUpdate = false,
  });

  final bool ok;
  final PluginManifest? manifest;
  final String message;

  /// 是否覆盖了同 id 的旧版本。
  final bool isUpdate;

  factory PluginInstallResult.ok(PluginManifest manifest, {bool isUpdate = false}) =>
      PluginInstallResult(
        ok: true,
        manifest: manifest,
        isUpdate: isUpdate,
        message: isUpdate ? '已更新插件「${manifest.name}」' : '已安装插件「${manifest.name}」',
      );

  factory PluginInstallResult.failure(String message) =>
      PluginInstallResult(ok: false, message: message);
}
