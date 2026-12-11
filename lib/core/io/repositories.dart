import 'dart:convert';
import 'dart:typed_data';

import '../models/character.dart';
import '../models/chat.dart';
import '../models/extensions.dart';
import '../models/preset.dart';
import '../models/world_info.dart';
import 'app_paths.dart';
import 'chat_store.dart';
import 'png_card_codec.dart';

/// 角色卡仓库：负责 PNG/JSON 的读写、导入导出。
class CharacterRepository {
  CharacterRepository(this.paths);

  final AppPaths paths;

  /// 加载全部角色。
  Future<List<CharacterCard>> loadAll() async {
    final dir = paths.charactersDir;
    final result = <CharacterCard>[];
    final seen = <String>{};

    final files = await JsonStore.listFiles(dir);
    for (final name in files) {
      if (!name.toLowerCase().endsWith('.png')) continue;
      final id = name.substring(0, name.length - 4);
      try {
        final bytes = await JsonStore.readBytes(paths.characterPng(id));
        if (bytes == null) continue;
        final card = PngCardCodec.decode(bytes, id: id, avatarFile: paths.characterPng(id));
        if (card != null && card.hasContent) {
          result.add(card);
          seen.add(id);
        }
      } catch (_) {
        // 跳过损坏的文件
      }
    }

    // 补充只有 JSON 的角色
    for (final name in files) {
      if (!name.toLowerCase().endsWith('.json')) continue;
      final id = name.substring(0, name.length - 5);
      if (seen.contains(id)) continue;
      final json = await JsonStore.readMap(paths.characterJson(id));
      if (json == null) continue;
      final card = CharacterCard.fromJson(json, id: id);
      if (card.hasContent) result.add(card);
    }

    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  /// 保存角色（同时写 PNG 与 JSON）。
  ///
  /// [avatarBytes] 必须是 PNG：角色卡要把卡片 JSON 写进 PNG 的 tEXt 块，
  /// 拿 jpg/webp 来编码会直接抛异常。界面层应该先走
  /// `ensurePngAvatar()` 转一道；这里再挡一次，是为了让错误消息看得懂，
  /// 而不是在 `PngCardCodec.encode` 里冒出一句底层报错。
  Future<CharacterCard> save(CharacterCard card, {Uint8List? avatarBytes}) async {
    final id = card.id;
    var pngBytes = avatarBytes;

    if (pngBytes != null && !PngCardCodec.isPng(pngBytes)) {
      throw ArgumentError(
        '头像必须是 PNG 图片（收到 ${pngBytes.length} 字节的非 PNG 数据）',
      );
    }

    if (pngBytes == null) {
      // 尝试复用已有头像
      final existing = await JsonStore.readBytes(paths.characterPng(id));
      if (existing != null && PngCardCodec.isPng(existing)) {
        pngBytes = existing;
      } else {
        pngBytes = PngCardCodec.placeholderPng(size: 400);
      }
    }

    final encoded = PngCardCodec.encode(pngBytes, card);
    await JsonStore.writeBytes(paths.characterPng(id), encoded);
    await JsonStore.writeAtomic(paths.characterJson(id), card.toV2JsonString());

    card.avatarFile = paths.characterPng(id);
    return card;
  }

  Future<void> delete(String id) async {
    await JsonStore.delete(paths.characterPng(id));
    await JsonStore.delete(paths.characterJson(id));
  }

  Future<Uint8List?> readAvatar(String id) async {
    return JsonStore.readBytes(paths.characterPng(id));
  }

  /// 从字节导入：自动识别 PNG（内嵌卡片）或 JSON（V1/V2/V3）。
  Future<ImportResult> importFromBytes(Uint8List bytes, {String? fileName}) async {
    final lower = (fileName ?? '').toLowerCase();

    // PNG 角色卡
    if (PngCardCodec.isPng(bytes)) {
      final id = _newId();
      final card = PngCardCodec.decode(bytes, id: id, avatarFile: paths.characterPng(id));
      if (card == null) {
        return ImportResult.failure('PNG 中没有找到角色卡数据');
      }
      await save(card, avatarBytes: bytes);
      return ImportResult.success(<CharacterCard>[card]);
    }

    // JSON
    if (lower.isEmpty || lower.endsWith('.json') || lower.endsWith('.txt')) {
      try {
        final text = utf8.decode(bytes, allowMalformed: true);
        final decoded = jsonDecode(text);

        // 可能是角色数组
        if (decoded is List) {
          final cards = <CharacterCard>[];
          for (final item in decoded) {
            if (item is Map) {
              final card = CharacterCard.fromJson(
                Map<String, dynamic>.from(item),
                id: _newId(),
              );
              await save(card);
              cards.add(card);
            }
          }
          if (cards.isEmpty) return ImportResult.failure('JSON 数组中没有有效角色');
          return ImportResult.success(cards);
        }

        if (decoded is Map) {
          final map = Map<String, dynamic>.from(decoded);
          final card = CharacterCard.fromJson(map, id: _newId());
          if (!card.hasContent) {
            final loose = CharacterCard.fromLooseJson(map, id: _newId());
            if (!loose.hasContent) return ImportResult.failure('JSON 中没有可识别的角色字段');
            await save(loose);
            return ImportResult.success(<CharacterCard>[loose]);
          }
          await save(card);
          return ImportResult.success(<CharacterCard>[card]);
        }
      } catch (e) {
        return ImportResult.failure('JSON 解析失败: $e');
      }
    }

    return ImportResult.failure('不支持的文件格式（仅支持 PNG / JSON）');
  }

  /// 从目录批量导入（ST 的 characters 目录）。仅桌面端可用。
  Future<ImportResult> importFromDirectory(String dirPath) async {
    final names = await JsonStore.listFiles(dirPath);
    if (names.isEmpty) return ImportResult.failure('目录不存在或为空: $dirPath');
    final cards = <CharacterCard>[];
    final errors = <String>[];
    for (final name in names) {
      final lower = name.toLowerCase();
      if (!lower.endsWith('.png') && !lower.endsWith('.json')) continue;
      final path = AppPaths.joinPath(dirPath, name);
      final bytes = await JsonStore.readBytes(path);
      if (bytes == null) continue;
      final result = await importFromBytes(bytes, fileName: name);
      if (result.ok) {
        cards.addAll(result.cards);
      } else if (result.message != null) {
        errors.add('$name: ${result.message}');
      }
    }
    return ImportResult(
      cards: cards,
      errors: errors,
      message: cards.isEmpty ? '未导入任何角色' : null,
    );
  }

  /// 导出角色为 PNG（可直接被 ST 导入）。
  Future<Uint8List> exportPng(CharacterCard card, {bool writeV3 = false}) async {
    var bytes = await JsonStore.readBytes(paths.characterPng(card.id));
    if (bytes == null || !PngCardCodec.isPng(bytes)) {
      bytes = PngCardCodec.placeholderPng(size: 400);
    }
    return PngCardCodec.encode(bytes, card, writeV3: writeV3);
  }

  /// 导出角色为纯 JSON 字符串。
  String exportJson(CharacterCard card) => card.toV2JsonString();

  String _newId() => '${DateTime.now().microsecondsSinceEpoch}_${DateTime.now().microsecond % 1000}';
}

/// 导入结果。
class ImportResult {
  ImportResult({this.cards = const <CharacterCard>[], this.errors = const <String>[], this.message});

  final List<CharacterCard> cards;
  final List<String> errors;
  final String? message;

  bool get ok => cards.isNotEmpty;
  bool get hasErrors => errors.isNotEmpty;

  factory ImportResult.success(List<CharacterCard> cards) => ImportResult(cards: cards);

  factory ImportResult.failure(String message) => ImportResult(message: message);
}

/// 聊天记录仓库。
///
/// 对外接口没变，内部把持久化委托给 [ChatStore]：
/// 桌面走 SQLite、Web 走 IndexedDB、都不可用时退回 JSON 文件。
/// 这样上层（AppState / 界面）完全不需要知道用的是哪种存储。
class ChatRepository {
  ChatRepository(this.paths, {this.storeOverride});

  final AppPaths paths;

  /// 测试或自定义场景下直接注入存储实现（为空则按平台自动选择）。
  final ChatStore? storeOverride;

  ChatStore? _store;
  Future<ChatStore>? _opening;

  /// 底层存储（首次访问时初始化，会触发一次性迁移）。
  Future<ChatStore> get store {
    final existing = _store ?? storeOverride;
    if (existing != null) return Future<ChatStore>.value(existing);
    return _opening ??= ChatStoreFactory.open(paths).then((opened) {
      _store = opened;
      return opened;
    });
  }

  /// 当前存储的自我描述，例如「SQLite（soulforge.db）」。
  String get storageLabel => _store?.label ?? '未初始化';

  Future<List<ChatSession>> listForCharacter(String characterId) async {
    return (await store).listForCharacter(characterId);
  }

  Future<List<ChatSession>> listAll() async {
    return (await store).listAll();
  }

  Future<ChatSession> save(ChatSession chat) async {
    await (await store).save(chat);
    return chat;
  }

  Future<ChatSession?> load(String characterId, String chatId) async {
    return (await store).load(characterId, chatId);
  }

  Future<void> delete(String characterId, String chatId) async {
    await (await store).delete(characterId, chatId);
  }

  /// 导入 ST 的聊天 JSONL。
  Future<ChatSession> importJsonl({
    required String jsonlPath,
    required String characterId,
    String characterName = '',
  }) async {
    final text = await JsonStore.readString(jsonlPath) ?? '';
    final baseName = const AppPathsFileHelper().baseNameWithoutExt(jsonlPath);
    final chat = ChatSession.fromStJsonl(
      text,
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      characterId: characterId,
      characterName: characterName,
      title: baseName,
    );
    await save(chat);
    return chat;
  }

  /// 导出为 ST 的 JSONL（导出始终落成文件，方便直接丢回 SillyTavern）。
  Future<String> exportJsonl(ChatSession chat) async {
    final path = '${paths.chatFile(chat.characterId, chat.id)}.jsonl';
    await JsonStore.writeString(path, chat.toStJsonl());
    return path;
  }
}

/// 路径小工具。
class AppPathsFileHelper {
  const AppPathsFileHelper();

  String baseNameWithoutExt(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    return dot <= 0 ? name : name.substring(0, dot);
  }
}

/// 世界书仓库。
class WorldRepository {
  WorldRepository(this.paths);

  final AppPaths paths;

  Future<List<WorldInfoBook>> loadAll() async {
    final names = await JsonStore.listFiles(paths.worldsDir);
    final result = <WorldInfoBook>[];
    for (final name in names) {
      if (!name.toLowerCase().endsWith('.json')) continue;
      final json = await JsonStore.readMap(AppPaths.joinPath(paths.worldsDir, name));
      if (json == null) continue;
      final fileName = name.replaceAll('.json', '');
      try {
        final book = WorldInfoBook.fromJson(json, id: fileName, name: (json['name'] ?? fileName).toString());
        book.id = fileName;
        result.add(book);
      } catch (_) {}
    }
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  Future<WorldInfoBook> save(WorldInfoBook book) async {
    await JsonStore.writeAtomic(AppPaths.joinPath(paths.worldsDir, '${book.id}.json'), book.toJsonString());
    return book;
  }

  Future<void> delete(String id) async {
    await JsonStore.delete(AppPaths.joinPath(paths.worldsDir, '$id.json'));
  }

  /// 从字节导入 ST 世界书（扁平 JSON 或 {entries:{}} 格式）。
  Future<WorldInfoBook?> importBytes(Uint8List bytes, {String? name}) async {
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (decoded is Map) json = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
    if (json == null) return null;
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final book = WorldInfoBook.fromJson(json, id: id, name: name ?? 'Imported');
    await save(book);
    return book;
  }

  /// 从文件路径导入（桌面端）。
  Future<WorldInfoBook?> importFile(String filePath, {String? name}) async {
    final bytes = await JsonStore.readBytes(filePath);
    if (bytes == null) return null;
    final fallback = const AppPathsFileHelper().baseNameWithoutExt(filePath);
    return importBytes(bytes, name: name ?? fallback);
  }

  String exportSt(WorldInfoBook book) => const JsonEncoder.withIndent('  ').convert(book.toStFormat());
}

/// 预设仓库。
class PresetRepository {
  PresetRepository(this.paths);

  final AppPaths paths;

  Future<List<Preset>> loadAll() async {
    final result = <Preset>[];
    final names = await JsonStore.listFiles(paths.presetsDir);
    for (final name in names) {
      if (!name.toLowerCase().endsWith('.json')) continue;
      final json = await JsonStore.readMap(AppPaths.joinPath(paths.presetsDir, name));
      if (json == null) continue;
      try {
        final preset = Preset.fromJson(json);
        if (preset.id.isEmpty) preset.id = name.replaceAll('.json', '');
        result.add(preset);
      } catch (_) {}
    }
    if (result.isEmpty) {
      final def = buildDefaultPreset();
      await save(def);
      result.add(def);
    }
    result.sort((a, b) {
      if (a.builtin != b.builtin) return a.builtin ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return result;
  }

  Future<Preset> save(Preset preset) async {
    await JsonStore.writeAtomic(AppPaths.joinPath(paths.presetsDir, '${preset.id}.json'), preset.toJsonString());
    return preset;
  }

  Future<void> delete(String id) async {
    await JsonStore.delete(AppPaths.joinPath(paths.presetsDir, '$id.json'));
  }
}

/// 人格仓库。
class PersonaRepository {
  PersonaRepository(this.paths);

  final AppPaths paths;

  Future<List<Persona>> loadAll() async {
    final result = <Persona>[];
    final names = await JsonStore.listFiles(paths.personasDir);
    for (final name in names) {
      if (!name.toLowerCase().endsWith('.json')) continue;
      final json = await JsonStore.readMap(AppPaths.joinPath(paths.personasDir, name));
      if (json == null) continue;
      try {
        final persona = Persona.fromJson(json);
        if (persona.id.isEmpty) persona.id = name.replaceAll('.json', '');
        result.add(persona);
      } catch (_) {}
    }
    return result;
  }

  Future<Persona> save(Persona persona) async {
    await JsonStore.writeAtomic(
      AppPaths.joinPath(paths.personasDir, '${persona.id}.json'),
      const JsonEncoder.withIndent('  ').convert(persona.toJson()),
    );
    return persona;
  }

  Future<void> delete(String id) async {
    await JsonStore.delete(AppPaths.joinPath(paths.personasDir, '$id.json'));
  }
}

/// 正则脚本仓库。
class RegexRepository {
  RegexRepository(this.paths);

  final AppPaths paths;

  Future<List<RegexScript>> loadAll() async {
    final result = <RegexScript>[];
    final names = await JsonStore.listFiles(paths.regexDir);
    for (final name in names) {
      if (!name.toLowerCase().endsWith('.json')) continue;
      final json = await JsonStore.readMap(AppPaths.joinPath(paths.regexDir, name));
      if (json == null) continue;
      try {
        result.add(RegexScript.fromJson(json));
      } catch (_) {}
    }
    return result;
  }

  Future<RegexScript> save(RegexScript script) async {
    await JsonStore.writeAtomic(
      AppPaths.joinPath(paths.regexDir, '${script.id}.json'),
      const JsonEncoder.withIndent('  ').convert(script.toJson()),
    );
    return script;
  }

  Future<void> delete(String id) async {
    await JsonStore.delete(AppPaths.joinPath(paths.regexDir, '$id.json'));
  }
}

/// 快捷回复仓库。
class QuickReplyRepository {
  QuickReplyRepository(this.paths);

  final AppPaths paths;

  Future<List<QuickReply>> loadAll() async {
    final result = <QuickReply>[];
    final names = await JsonStore.listFiles(paths.quickRepliesDir);
    for (final name in names) {
      if (!name.toLowerCase().endsWith('.json')) continue;
      final json = await JsonStore.readMap(AppPaths.joinPath(paths.quickRepliesDir, name));
      if (json == null) continue;
      // 支持单个对象或数组
      if (json['items'] is List) {
        for (final item in json['items'] as List) {
          if (item is Map) {
            result.add(QuickReply.fromJson(Map<String, dynamic>.from(item)));
          }
        }
      } else {
        result.add(QuickReply.fromJson(json));
      }
    }
    return result;
  }

  Future<void> saveAll(List<QuickReply> items) async {
    await JsonStore.writeAtomic(
      AppPaths.joinPath(paths.quickRepliesDir, 'quickreplies.json'),
      const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
        'items': items.map((e) => e.toJson()).toList(),
      }),
    );
  }
}

/// 扩展仓库。
class ExtensionRepository {
  ExtensionRepository(this.paths);

  final AppPaths paths;

  Future<List<ExtensionManifest>> loadAll() async {
    final result = <ExtensionManifest>[];
    final names = await JsonStore.listFiles(paths.extensionsDir);
    for (final name in names) {
      if (!name.toLowerCase().endsWith('.json')) continue;
      final json = await JsonStore.readMap(AppPaths.joinPath(paths.extensionsDir, name));
      if (json == null) continue;
      try {
        result.add(ExtensionManifest.fromJson(json));
      } catch (_) {}
    }
    return result;
  }

  Future<ExtensionManifest> save(ExtensionManifest ext) async {
    await JsonStore.writeAtomic(
      AppPaths.joinPath(paths.extensionsDir, '${ext.id}.json'),
      const JsonEncoder.withIndent('  ').convert(ext.toJson()),
    );
    return ext;
  }

  Future<void> delete(String id) async {
    await JsonStore.delete(AppPaths.joinPath(paths.extensionsDir, '$id.json'));
  }
}

/// 群组仓库。
class GroupRepository {
  GroupRepository(this.paths);

  final AppPaths paths;

  Future<List<CharacterGroup>> loadAll() async {
    final json = await JsonStore.readMap(paths.groupsFile);
    if (json == null) return <CharacterGroup>[];
    final raw = json['groups'];
    if (raw is! List) return <CharacterGroup>[];
    return raw
        .whereType<Map>()
        .map((e) => CharacterGroup.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<void> saveAll(List<CharacterGroup> groups) async {
    await JsonStore.writeAtomic(
      paths.groupsFile,
      const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
        'groups': groups.map((e) => e.toJson()).toList(),
      }),
    );
  }
}
