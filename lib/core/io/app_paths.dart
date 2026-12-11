import 'dart:convert';
import 'dart:typed_data';

import 'file_store.dart';
import 'store_factory.dart';

/// 应用数据目录管理（跨平台）。
///
/// 目录结构（对齐 ST 的 data 布局，便于导入导出）：
/// ```
/// <root>/
///   characters/<id>.png        角色卡（PNG + 内嵌卡片数据）
///   characters/<id>.json       角色卡纯 JSON（冗余备份）
///   chats/<characterId>/<chatId>.json
///   worlds/<id>.json
///   presets/<id>.json
///   personas/<id>.json
///   regex/<id>.json
///   quickreplies/<id>.json
///   extensions/<id>.json
///   plugins/<pluginId>/        插件目录（plugin.json + main.js + assets）
///   iterations/<characterId>/<batchId>.json   AI 自迭代记录
///   settings.json
///   groups.json
/// ```
class AppPaths {
  AppPaths._(this.store);

  /// 底层存储（真实文件系统或浏览器存储）。
  final FileStore store;

  static AppPaths? _instance;

  /// 当前实例（未初始化时为 null）。
  ///
  /// 给「不在 UI 层、但需要拼数据路径」的代码用（例如生图服务）。
  /// 需要保证路径可用时仍应走 [instance]。
  static AppPaths? get current => _instance;

  static Future<AppPaths> instance() async {
    if (_instance != null) return _instance!;
    final store = await StoreFactory.createAppStore();
    _instance = AppPaths._(store);
    await _instance!._ensureStructure();
    return _instance!;
  }

  /// 覆盖数据根目录（用于测试或自定义位置）。
  static Future<AppPaths> override(String path) async {
    final store = await StoreFactory.createAt(path);
    _instance = AppPaths._(store);
    await _instance!._ensureStructure();
    return _instance!;
  }

  /// 用已有存储实例构造（测试用）。
  static Future<AppPaths> fromStore(FileStore store) async {
    final paths = AppPaths._(store);
    await paths._ensureStructure();
    _instance = paths;
    return paths;
  }

  static const List<String> subDirectories = <String>[
    'characters',
    'chats',
    'worlds',
    'presets',
    'personas',
    'regex',
    'quickreplies',
    'extensions',
    'plugins',
    'iterations',
    'backups',
    'images',
    'images/generated',
    'images/stickers',
    'attachments',
  ];

  Future<void> _ensureStructure() async {
    for (final sub in subDirectories) {
      await store.ensureDir(joinPath(rootPath, sub));
    }
  }

  /// 根路径（桌面端是绝对路径，Web 端是存储前缀）。
  String get rootPath => store.label.startsWith('浏览器') ? 'soulforge' : store.label;

  static String joinPath(String a, String b) {
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    if (a.endsWith('/')) return '$a$b';
    return '$a/$b';
  }

  /// 兼容旧代码的 `paths.root.path`。
  DirectoryHandle get root => DirectoryHandle(rootPath);

  String dir(String sub) => joinPath(rootPath, sub);

  String get charactersDir => dir('characters');
  String get chatsDir => dir('chats');
  String get worldsDir => dir('worlds');
  String get presetsDir => dir('presets');
  String get personasDir => dir('personas');
  String get regexDir => dir('regex');
  String get quickRepliesDir => dir('quickreplies');
  String get extensionsDir => dir('extensions');
  String get pluginsDir => dir('plugins');
  String get iterationsDir => dir('iterations');
  String get backupsDir => dir('backups');
  String get imagesDir => dir('images');
  String get generatedImagesDir => joinPath(imagesDir, 'generated');

  /// 生成的表情包。
  String get stickersDir => joinPath(imagesDir, 'stickers');

  /// 聊天里发的图片 / 文件（原样存一份，聊天记录只存路径）。
  String get attachmentsDir => dir('attachments');

  String get settingsFile => joinPath(rootPath, 'settings.json');
  String get groupsFile => joinPath(rootPath, 'groups.json');

  /// SQLite 数据库文件（聊天记录 + 用量统计）。
  ///
  /// 角色卡/世界书仍然走各自的 JSON 文件——它们是「少而大」的对象，
  /// 塞进库里反而不好导入导出。
  String get databaseFile => joinPath(rootPath, 'soulforge.db');

  /// 老 JSON 聊天数据已迁移到数据库的标记文件。
  String get chatMigrationMarker => joinPath(chatsDir, '.migrated');

  /// 用量统计的 JSON 兜底文件（数据库不可用时才用）。
  String get usageFile => joinPath(rootPath, 'usage.json');

  String characterPng(String id) => joinPath(charactersDir, '$id.png');
  String characterJson(String id) => joinPath(charactersDir, '$id.json');

  String chatDirFor(String characterId) => joinPath(chatsDir, _sanitize(characterId));

  String chatFile(String characterId, String chatId) =>
      joinPath(chatDirFor(characterId), '${_sanitize(chatId)}.json');

  /// 某角色的迭代记录目录。
  String iterationDirFor(String characterId) =>
      joinPath(iterationsDir, _sanitize(characterId));

  /// 单条迭代记录文件。
  String iterationFile(String characterId, String batchId) =>
      joinPath(iterationDirFor(characterId), '${_sanitize(batchId)}.json');

  /// 插件目录。
  String pluginDirFor(String pluginId) => joinPath(pluginsDir, _sanitize(pluginId));

  /// 生成的图片路径（`images/generated/<id>.<ext>`）。
  String generatedImagePath(String id, String extension) =>
      joinPath(generatedImagesDir, '${_sanitize(id)}.${_sanitize(extension)}');

  /// 表情包路径（`images/stickers/<id>.<ext>`）。
  String stickerPath(String id, String extension) =>
      joinPath(stickersDir, '${_sanitize(id)}.${_sanitize(extension)}');

  /// 聊天附件路径（`attachments/<id>.<ext>`）。
  String attachmentPath(String id, String extension) =>
      joinPath(attachmentsDir, '${_sanitize(id)}.${_sanitize(extension)}');

  static String _sanitize(String value) {
    final cleaned = value.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_');
    return cleaned.isEmpty ? 'unnamed' : cleaned;
  }
}

/// 目录句柄：仅为兼容旧代码里 `paths.root.path` 的写法。
class DirectoryHandle {
  const DirectoryHandle(this.path);
  final String path;
}

/// 通用 JSON 文件读写工具（跨平台）。
///
/// 路径是相对数据根目录的绝对路径字符串；底层 [FileStore] 由
/// [AppPaths] 的单例提供，因此调用方不必层层传递。
class JsonStore {
  const JsonStore._();

  static FileStore get _store {
    final paths = AppPaths._instance;
    if (paths == null) {
      throw StateError('AppPaths 尚未初始化，无法读写数据');
    }
    return paths.store;
  }

  static Future<Map<String, dynamic>?> readMap(String path) async {
    final text = await _store.readString(path);
    if (text == null || text.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> writeMap(String path, Map<String, dynamic> data) async {
    await _store.writeString(path, const JsonEncoder.withIndent('  ').convert(data));
  }

  static Future<String?> readString(String path) => _store.readString(path);

  static Future<void> writeString(String path, String content) async {
    await _store.writeString(path, content);
  }

  static Future<Uint8List?> readBytes(String path) => _store.readBytes(path);

  static Future<void> writeBytes(String path, List<int> bytes) => _store.writeBytes(path, bytes);

  static Future<void> writeAtomic(String path, String content) =>
      _store.writeString(path, content, atomic: true);

  static Future<bool> exists(String path) => _store.exists(path);

  static Future<void> delete(String path) => _store.delete(path);

  static Future<List<String>> listFiles(String dirPath) => _store.listFileNames(dirPath);

  static Future<List<String>> listDirs(String dirPath) => _store.listDirNames(dirPath);
}
