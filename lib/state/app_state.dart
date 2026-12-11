import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/io/app_paths.dart';
import '../core/io/repositories.dart';
import '../core/iteration/iteration_record.dart';
import '../core/iteration/iteration_store.dart';
import '../core/models/character.dart';
import '../core/models/chat.dart';
import '../core/models/extensions.dart';
import '../core/models/preset.dart';
import '../core/models/settings.dart';
import '../core/models/world_info.dart';
import '../core/plugins/plugin_manifest.dart';
import '../core/plugins/plugin_store.dart';
import '../core/usage/quota.dart';
import '../core/usage/usage_store.dart';

/// 应用根状态：持有所有仓库与内存中的数据副本。
///
/// 设计取舍：数据量是「个人使用」级别（几十个角色、几百段对话），
/// 全量驻留内存 + 写入时落盘，比引入数据库更简单，也便于导入导出。
class AppState extends ChangeNotifier {
  AppState({
    required this.paths,
    required this.characters,
    required this.chats,
    required this.worlds,
    required this.presets,
    required this.personas,
    required this.regexScripts,
    required this.quickReplies,
    required this.extensions,
    required this.groups,
    required this.iterations,
    required this.plugins,
    required this.usage,
  });

  final AppPaths paths;
  final CharacterRepository characters;
  final ChatRepository chats;
  final WorldRepository worlds;
  final PresetRepository presets;
  final PersonaRepository personas;
  final RegexRepository regexScripts;
  final QuickReplyRepository quickReplies;
  final ExtensionRepository extensions;
  final GroupRepository groups;
  final IterationStore iterations;
  final PluginStore plugins;

  /// 用量统计存储（与聊天库共用同一个数据库文件）。
  final UsageStore usage;

  /// 额度检查。每次都重新读设置，改完立刻生效。
  late final QuotaService quota = QuotaService(
    settingsResolver: () => settings,
    usage: usage,
  );

  AppSettings settings = AppSettings();

  List<CharacterCard> characterList = <CharacterCard>[];
  List<ChatSession> chatList = <ChatSession>[];
  List<WorldInfoBook> worldList = <WorldInfoBook>[];
  List<Preset> presetList = <Preset>[];
  List<Persona> personaList = <Persona>[];
  List<RegexScript> regexList = <RegexScript>[];
  List<QuickReply> quickReplyList = <QuickReply>[];
  List<ExtensionManifest> extensionList = <ExtensionManifest>[];
  List<CharacterGroup> groupList = <CharacterGroup>[];
  List<PluginManifest> pluginList = <PluginManifest>[];

  /// 装了但读不出来的插件目录（清单损坏、重复 id 等）。
  ///
  /// 不静默丢弃：界面上要能解释「为什么装了 3 个只显示 2 个」。
  List<PluginDirProblem> pluginProblems = <PluginDirProblem>[];

  List<ConnectionProfile> connectionList = <ConnectionProfile>[];

  /// 每个角色的「头像版本号」。
  ///
  /// 头像存在角色 PNG 里，界面上那堆 [CharacterAvatar] 只在版本号变了
  /// 才会重新读文件。只比名字是不够的：换头像不改名、改名不换头像，
  /// 两种情况都会漏刷新，表现就是「设置了头像但界面纹丝不动」。
  ///
  /// 按 id 分开记而不是全局一个计数器：保存一个角色不该让整页头像
  /// 全部重新读一遍 PNG（角色卡里塞着完整 JSON，一张能有好几 MB）。
  final Map<String, int> _avatarRevisions = <String, int>{};

  /// 整表重载的代数（`loadAll()` / 恢复备份之后自增）。
  ///
  /// 重载会换掉所有卡片对象、磁盘上的图也可能全变了，光靠按 id 的计数
  /// 认不出来。返回值是个 record，`!=` 按值比较，正好能当 Widget 的
  /// 变更判据。
  int _avatarEpoch = 0;

  (int, int) avatarRevisionOf(String characterId) =>
      (_avatarEpoch, _avatarRevisions[characterId] ?? 0);

  void _bumpAvatarRevision(String characterId) {
    _avatarRevisions[characterId] = (_avatarRevisions[characterId] ?? 0) + 1;
  }

  bool loading = true;
  String? lastError;

  // ---------- 初始化 ----------

  static Future<AppState> bootstrap() async {
    final paths = await AppPaths.instance();
    return buildFrom(paths);
  }

  /// 用给定路径构造并加载（测试可传入自定义 [AppPaths]）。
  static Future<AppState> buildFrom(AppPaths paths) async {
    final usage = await UsageStoreFactory.open(paths);
    final state = AppState(
      paths: paths,
      characters: CharacterRepository(paths),
      chats: ChatRepository(paths),
      worlds: WorldRepository(paths),
      presets: PresetRepository(paths),
      personas: PersonaRepository(paths),
      regexScripts: RegexRepository(paths),
      quickReplies: QuickReplyRepository(paths),
      extensions: ExtensionRepository(paths),
      groups: GroupRepository(paths),
      iterations: IterationStore(paths),
      plugins: PluginStore(paths),
      usage: usage,
    );
    await state.loadAll();
    return state;
  }

  Future<void> loadAll() async {
    loading = true;
    notifyListeners();
    try {
      final results = await Future.wait(<Future<Object>>[
        characters.loadAll(),
        worlds.loadAll(),
        presets.loadAll(),
        personas.loadAll(),
        regexScripts.loadAll(),
        quickReplies.loadAll(),
        extensions.loadAll(),
        groups.loadAll(),
        chats.listAll(),
        _loadSettings(),
        _loadConnections(),
        plugins.scan(),
      ]);
      characterList = results[0] as List<CharacterCard>;
      // 整表重载：磁盘上的头像可能全换了，让所有头像组件重新读一遍
      _avatarEpoch++;
      worldList = results[1] as List<WorldInfoBook>;
      presetList = results[2] as List<Preset>;
      personaList = results[3] as List<Persona>;
      regexList = results[4] as List<RegexScript>;
      quickReplyList = results[5] as List<QuickReply>;
      extensionList = results[6] as List<ExtensionManifest>;
      groupList = results[7] as List<CharacterGroup>;
      chatList = results[8] as List<ChatSession>;
      settings = results[9] as AppSettings;
      connectionList = results[10] as List<ConnectionProfile>;
      final pluginScan = results[11] as PluginScanResult;
      pluginList = pluginScan.plugins;
      pluginProblems = pluginScan.problems;

      // 首次启动创建默认人格与连接
      if (personaList.isEmpty) {
        final persona = Persona(
          id: 'default_persona',
          name: settings.userName,
          description: '',
          isDefault: true,
        );
        await personas.save(persona);
        personaList = <Persona>[persona];
        settings.activePersonaId = persona.id;
        await saveSettings();
      }
      if (connectionList.isEmpty) {
        final conn = ConnectionProfile(
          id: 'default_connection',
          name: 'OpenAI 兼容',
          backend: ApiBackend.openai,
          isDefault: true,
        );
        connectionList = <ConnectionProfile>[conn];
        settings.activeConnectionId = conn.id;
        await _saveConnections();
        await saveSettings();
      }
      if (settings.activePresetId == null && presetList.isNotEmpty) {
        settings.activePresetId = presetList.first.id;
        await saveSettings();
      }
      if (settings.activeConnectionId == null && connectionList.isNotEmpty) {
        settings.activeConnectionId = connectionList.first.id;
        await saveSettings();
      }
    } catch (e) {
      lastError = e.toString();
    }
    loading = false;
    notifyListeners();
  }

  Future<AppSettings> _loadSettings() async {
    final json = await JsonStore.readMap(paths.settingsFile);
    if (json == null) return AppSettings();
    try {
      return AppSettings.fromJson(json);
    } catch (_) {
      return AppSettings();
    }
  }

  Future<List<ConnectionProfile>> _loadConnections() async {
    final json = await JsonStore.readMap(paths.settingsFile);
    if (json == null) return <ConnectionProfile>[];
    final raw = json['connections'];
    if (raw is! List) return <ConnectionProfile>[];
    final result = <ConnectionProfile>[];
    for (final item in raw) {
      if (item is Map) {
        try {
          result.add(ConnectionProfile.fromJson(Map<String, dynamic>.from(item)));
        } catch (_) {}
      }
    }
    return result;
  }

  Future<void> _saveConnections() async {
    final map = settings.toJson();
    map['connections'] = connectionList.map((e) => e.toJson()).toList();
    await JsonStore.writeAtomic(paths.settingsFile, _encode(map));
  }

  String _encode(Map<String, dynamic> map) {
    const encoder = JsonEncoderIndent();
    return encoder.convert(map);
  }

  Future<void> saveSettings() async {
    final map = settings.toJson();
    map['connections'] = connectionList.map((e) => e.toJson()).toList();
    await JsonStore.writeAtomic(paths.settingsFile, _encode(map));
    notifyListeners();
  }

  // ---------- 便捷读取 ----------

  CharacterCard? characterById(String? id) {
    if (id == null) return null;
    for (final c in characterList) {
      if (c.id == id) return c;
    }
    return null;
  }

  WorldInfoBook? worldById(String? id) {
    if (id == null) return null;
    for (final w in worldList) {
      if (w.id == id) return w;
    }
    return null;
  }

  Preset? presetById(String? id) {
    if (id == null) return null;
    for (final p in presetList) {
      if (p.id == id) return p;
    }
    return null;
  }

  Persona? personaById(String? id) {
    if (id == null) return null;
    for (final p in personaList) {
      if (p.id == id) return p;
    }
    return null;
  }

  ConnectionProfile? connectionById(String? id) {
    if (id == null) return null;
    for (final c in connectionList) {
      if (c.id == id) return c;
    }
    return null;
  }

  PluginManifest? pluginById(String? id) {
    if (id == null) return null;
    for (final p in pluginList) {
      if (p.id == id) return p;
    }
    return null;
  }

  ConnectionProfile? get activeConnection {
    final id = settings.activeConnectionId;
    if (id != null) {
      final c = connectionById(id);
      if (c != null) return c;
    }
    return connectionList.isEmpty ? null : connectionList.first;
  }

  Preset get activePreset {
    final p = presetById(settings.activePresetId);
    if (p != null) return p;
    return presetList.isNotEmpty ? presetList.first : buildDefaultPreset();
  }

  Persona? get activePersona {
    final p = personaById(settings.activePersonaId);
    if (p != null) return p;
    for (final x in personaList) {
      if (x.isDefault) return x;
    }
    return personaList.isEmpty ? null : personaList.first;
  }

  GroupedChats get groupedChats => GroupedChats(chatList);

  List<ChatSession> chatsFor(String characterId) {
    return chatList.where((c) => c.characterId == characterId).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  /// 收集某次对话生效的全部世界书。
  List<WorldInfoBook> worldBooksFor(ChatSession chat, CharacterCard? character) {
    final books = <WorldInfoBook>[];
    final seen = <String>{};

    // 角色卡内嵌世界书
    final embedded = character?.characterBook;
    if (embedded != null && embedded.entries.isNotEmpty) {
      books.add(embedded);
      seen.add(embedded.id);
    }

    // 对话级附加
    for (final id in chat.worldIds) {
      final book = worldById(id);
      if (book != null && !seen.contains(book.id)) {
        books.add(book);
        seen.add(book.id);
      }
    }

    // 全局启用
    for (final id in settings.enabledWorldIds) {
      final book = worldById(id);
      if (book != null && !seen.contains(book.id)) {
        books.add(book);
        seen.add(book.id);
      }
    }

    return books;
  }

  // ---------- 角色 ----------

  Future<void> addCharacter(CharacterCard card, {Uint8List? avatarBytes}) async {
    await characters.save(card, avatarBytes: avatarBytes);
    _bumpAvatarRevision(card.id);
    characterList = <CharacterCard>[...characterList, card]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    notifyListeners();
  }

  Future<void> updateCharacter(CharacterCard card, {Uint8List? avatarBytes}) async {
    await characters.save(card, avatarBytes: avatarBytes);
    _bumpAvatarRevision(card.id);
    final index = characterList.indexWhere((c) => c.id == card.id);
    if (index >= 0) {
      characterList[index] = card;
    } else {
      characterList = <CharacterCard>[...characterList, card];
    }
    characterList = <CharacterCard>[...characterList]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    notifyListeners();
  }

  Future<void> deleteCharacter(String id) async {
    await characters.delete(id);
    _avatarRevisions.remove(id);
    characterList = characterList.where((c) => c.id != id).toList();
    chatList = chatList.where((c) => c.characterId != id).toList();
    notifyListeners();
  }

  Future<ImportResult> importCharacterFile(String path) async {
    final bytes = await JsonStore.readBytes(path);
    if (bytes == null) return ImportResult.failure('文件不存在: $path');
    final result = await characters.importFromBytes(bytes, fileName: path);
    if (result.ok) {
      for (final c in result.cards) {
        _bumpAvatarRevision(c.id);
      }
      characterList = <CharacterCard>[...characterList, ...result.cards]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      notifyListeners();
    }
    return result;
  }

  Future<ImportResult> importCharacterBytes(Uint8List bytes, {String? fileName}) async {
    final result = await characters.importFromBytes(bytes, fileName: fileName);
    if (result.ok) {
      for (final c in result.cards) {
        _bumpAvatarRevision(c.id);
      }
      characterList = <CharacterCard>[...characterList, ...result.cards]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      notifyListeners();
    }
    return result;
  }

  Future<ImportResult> importCharacterDirectory(String path) async {
    final result = await characters.importFromDirectory(path);
    if (result.ok) {
      for (final c in result.cards) {
        _bumpAvatarRevision(c.id);
      }
      characterList = <CharacterCard>[...characterList, ...result.cards]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      notifyListeners();
    }
    return result;
  }

  // ---------- 对话 ----------

  Future<ChatSession> createChat(
    CharacterCard character, {
    String? greeting,
    String? title,
    int greetingIndex = 0,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final chat = ChatSession(
      id: 'chat_$now',
      characterId: character.id,
      characterName: character.name,
      title: title ?? character.name,
      createdAt: now,
      updatedAt: now,
      personaId: settings.activePersonaId,
      presetId: settings.activePresetId,
    );

    final greetings = character.allGreetings;
    final text = greeting ??
        (greetings.isEmpty
            ? ''
            : greetings[greetingIndex.clamp(0, greetings.length - 1)]);
    if (text.trim().isNotEmpty) {
      chat.messages.add(ChatMessage(
        id: 'msg_$now',
        role: MessageRole.assistant,
        content: text,
        name: character.name,
        sendDate: now,
      ));
    }

    await chats.save(chat);
    chatList = <ChatSession>[chat, ...chatList];
    notifyListeners();
    return chat;
  }

  Future<void> saveChat(ChatSession chat) async {
    await chats.save(chat);
    final index = chatList.indexWhere((c) => c.id == chat.id);
    if (index >= 0) {
      chatList[index] = chat;
    } else {
      chatList = <ChatSession>[chat, ...chatList];
    }
    notifyListeners();
  }

  Future<void> deleteChat(ChatSession chat) async {
    await chats.delete(chat.characterId, chat.id);
    chatList = chatList.where((c) => c.id != chat.id).toList();
    notifyListeners();
  }

  // ---------- 世界书 ----------

  Future<void> saveWorld(WorldInfoBook book) async {
    await worlds.save(book);
    final index = worldList.indexWhere((w) => w.id == book.id);
    if (index >= 0) {
      worldList[index] = book;
    } else {
      worldList = <WorldInfoBook>[...worldList, book];
    }
    worldList = <WorldInfoBook>[...worldList]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    notifyListeners();
  }

  Future<void> deleteWorld(String id) async {
    await worlds.delete(id);
    worldList = worldList.where((w) => w.id != id).toList();
    settings.enabledWorldIds = settings.enabledWorldIds.where((e) => e != id).toList();
    await saveSettings();
    notifyListeners();
  }

  Future<WorldInfoBook?> importWorld(String path) async {
    final book = await worlds.importFile(path);
    if (book != null) {
      worldList = <WorldInfoBook>[...worldList, book]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      notifyListeners();
    }
    return book;
  }

  Future<WorldInfoBook?> importWorldBytes(Uint8List bytes, {String? name}) async {
    final book = await worlds.importBytes(bytes, name: name);
    if (book != null) {
      worldList = <WorldInfoBook>[...worldList, book]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      notifyListeners();
    }
    return book;
  }

  // ---------- 预设 ----------

  Future<void> savePreset(Preset preset) async {
    await presets.save(preset);
    final index = presetList.indexWhere((p) => p.id == preset.id);
    if (index >= 0) {
      presetList[index] = preset;
    } else {
      presetList = <Preset>[...presetList, preset];
    }
    notifyListeners();
  }

  Future<void> deletePreset(String id) async {
    if (presetList.length <= 1) return;
    await presets.delete(id);
    presetList = presetList.where((p) => p.id != id).toList();
    if (settings.activePresetId == id) {
      settings.activePresetId = presetList.first.id;
      await saveSettings();
    }
    notifyListeners();
  }

  // ---------- 人格 ----------

  Future<void> savePersona(Persona persona) async {
    await personas.save(persona);
    final index = personaList.indexWhere((p) => p.id == persona.id);
    if (index >= 0) {
      personaList[index] = persona;
    } else {
      personaList = <Persona>[...personaList, persona];
    }
    if (settings.activePersonaId == null) {
      settings.activePersonaId = persona.id;
      await saveSettings();
    }
    notifyListeners();
  }

  Future<void> deletePersona(String id) async {
    await personas.delete(id);
    personaList = personaList.where((p) => p.id != id).toList();
    if (settings.activePersonaId == id) {
      settings.activePersonaId = personaList.isEmpty ? null : personaList.first.id;
      await saveSettings();
    }
    notifyListeners();
  }

  // ---------- 正则 ----------

  Future<void> saveRegex(RegexScript script) async {
    await regexScripts.save(script);
    final index = regexList.indexWhere((r) => r.id == script.id);
    if (index >= 0) {
      regexList[index] = script;
    } else {
      regexList = <RegexScript>[...regexList, script];
    }
    notifyListeners();
  }

  Future<void> deleteRegex(String id) async {
    await regexScripts.delete(id);
    regexList = regexList.where((r) => r.id != id).toList();
    notifyListeners();
  }

  // ---------- 快捷回复 ----------

  Future<void> saveQuickReplies(List<QuickReply> items) async {
    quickReplyList = items;
    await quickReplies.saveAll(items);
    notifyListeners();
  }

  // ---------- 扩展 ----------

  Future<void> saveExtension(ExtensionManifest ext) async {
    await extensions.save(ext);
    final index = extensionList.indexWhere((e) => e.id == ext.id);
    if (index >= 0) {
      extensionList[index] = ext;
    } else {
      extensionList = <ExtensionManifest>[...extensionList, ext];
    }
    notifyListeners();
  }

  Future<void> deleteExtension(String id) async {
    await extensions.delete(id);
    extensionList = extensionList.where((e) => e.id != id).toList();
    notifyListeners();
  }

  // ---------- 插件 ----------

  Future<void> savePlugin(PluginManifest plugin) async {
    await plugins.save(plugin);
    final index = pluginList.indexWhere((p) => p.id == plugin.id);
    if (index >= 0) {
      pluginList[index] = plugin;
    } else {
      pluginList = <PluginManifest>[...pluginList, plugin];
    }
    notifyListeners();
  }

  Future<void> deletePlugin(String id) async {
    await plugins.delete(id);
    pluginList = pluginList.where((p) => p.id != id).toList();
    pluginProblems = pluginProblems.where((p) => p.dir != id).toList();
    notifyListeners();
  }

  /// 重新扫一遍插件目录。
  ///
  /// 用在「清掉一个读不出来的目录」之后：那种目录不在 pluginList 里，
  /// 只能整表重扫才能把它从问题列表里去掉。
  Future<void> reloadPlugins() async {
    final scan = await plugins.scan();
    pluginList = scan.plugins;
    pluginProblems = scan.problems;
    notifyListeners();
  }

  // ---------- 迭代记录 ----------

  /// 加载某角色的迭代历史。
  Future<IterationHistory> iterationHistoryFor(String characterId) =>
      iterations.load(characterId);

  /// 追加一条迭代记录。
  Future<void> saveIterationRecord(IterationRecord record) async {
    await iterations.append(record);
  }

  // ---------- 群组 ----------

  Future<void> saveGroup(CharacterGroup group) async {
    final index = groupList.indexWhere((g) => g.id == group.id);
    if (index >= 0) {
      groupList[index] = group;
    } else {
      groupList = <CharacterGroup>[...groupList, group];
    }
    await groups.saveAll(groupList);
    notifyListeners();
  }

  Future<void> deleteGroup(String id) async {
    groupList = groupList.where((g) => g.id != id).toList();
    await groups.saveAll(groupList);
    notifyListeners();
  }

  // ---------- 连接 ----------

  Future<void> saveConnection(ConnectionProfile profile) async {
    final index = connectionList.indexWhere((c) => c.id == profile.id);
    if (index >= 0) {
      connectionList[index] = profile;
    } else {
      connectionList = <ConnectionProfile>[...connectionList, profile];
    }
    await _saveConnections();
    notifyListeners();
  }

  Future<void> deleteConnection(String id) async {
    if (connectionList.length <= 1) return;
    connectionList = connectionList.where((c) => c.id != id).toList();
    if (settings.activeConnectionId == id) {
      settings.activeConnectionId = connectionList.first.id;
    }
    await _saveConnections();
    await saveSettings();
    notifyListeners();
  }

  /// 备份全部数据为一个 JSON 字符串。
  ///
  /// 头像单独以 base64 塞进 `soulforge_avatar`：角色卡的 V2 JSON 里没有图，
  /// 只备份 JSON 的话恢复出来全是占位图。角色 id 也一并存下来，
  /// 否则对话记录会找不到归属。
  Future<String> exportBackup() async {
    final charMaps = <Map<String, dynamic>>[];
    for (final card in characterList) {
      final map = card.toV2Json();
      map['soulforge_id'] = card.id;
      final avatar = await characters.readAvatar(card.id);
      if (avatar != null && avatar.isNotEmpty) {
        map['soulforge_avatar'] = base64Encode(avatar);
      }
      charMaps.add(map);
    }

    final map = <String, dynamic>{
      'version': 2,
      'exportedAt': DateTime.now().toIso8601String(),
      'settings': settings.toJson(),
      'connections': connectionList.map((e) => e.toJson()).toList(),
      'characters': charMaps,
      'worlds': worldList.map((e) => e.toJson()).toList(),
      'presets': presetList.map((e) => e.toJson()).toList(),
      'personas': personaList.map((e) => e.toJson()).toList(),
      'regex': regexList.map((e) => e.toJson()).toList(),
      'quickReplies': quickReplyList.map((e) => e.toJson()).toList(),
      'groups': groupList.map((e) => e.toJson()).toList(),
      'chats': chatList.map((e) => e.toJson()).toList(),
    };
    return _encode(map);
  }

  /// 从备份 JSON 恢复数据。
  ///
  /// 采用「按 id 覆盖合并」：同名同 id 的条目被备份里的版本替换，
  /// 备份里没有的本地数据保留。这样在已有数据的设备上恢复也不会把
  /// 本机新建的角色冲掉，代价是备份里已删除的条目不会被删掉。
  Future<BackupImportResult> importBackup(String json) async {
    Object? decoded;
    try {
      decoded = jsonDecode(json);
    } catch (e) {
      return BackupImportResult.failure('不是合法的 JSON：$e');
    }
    if (decoded is! Map) {
      return BackupImportResult.failure('备份文件格式不对（顶层不是对象）');
    }
    final root = Map<String, dynamic>.from(decoded);
    final counts = <String, int>{};
    final errors = <String>[];

    // ---------- 角色（含头像） ----------
    var n = 0;
    for (final raw in _asMapList(root['characters'])) {
      try {
        final map = Map<String, dynamic>.from(raw);
        final id = (map.remove('soulforge_id') as String?) ??
            'char_${DateTime.now().microsecondsSinceEpoch}_$n';
        final avatarRaw = map.remove('soulforge_avatar');
        final card = CharacterCard.fromJson(map, id: id);
        if (!card.hasContent) continue;
        Uint8List? avatar;
        if (avatarRaw is String && avatarRaw.isNotEmpty) {
          try {
            avatar = base64Decode(avatarRaw);
          } catch (_) {
            // 图片坏了不影响角色本身
          }
        }
        await characters.save(card, avatarBytes: avatar);
        n++;
      } catch (e) {
        errors.add('角色：$e');
      }
    }
    counts['角色'] = n;

    // ---------- 世界书 ----------
    n = 0;
    for (final raw in _asMapList(root['worlds'])) {
      try {
        final book = WorldInfoBook.fromJson(Map<String, dynamic>.from(raw));
        await worlds.save(book);
        n++;
      } catch (e) {
        errors.add('世界书：$e');
      }
    }
    counts['世界书'] = n;

    // ---------- 预设 ----------
    n = 0;
    for (final raw in _asMapList(root['presets'])) {
      try {
        await presets.save(Preset.fromJson(Map<String, dynamic>.from(raw)));
        n++;
      } catch (e) {
        errors.add('预设：$e');
      }
    }
    counts['预设'] = n;

    // ---------- 人格 ----------
    n = 0;
    for (final raw in _asMapList(root['personas'])) {
      try {
        await personas.save(Persona.fromJson(Map<String, dynamic>.from(raw)));
        n++;
      } catch (e) {
        errors.add('人格：$e');
      }
    }
    counts['人格'] = n;

    // ---------- 正则 ----------
    n = 0;
    for (final raw in _asMapList(root['regex'])) {
      try {
        await regexScripts.save(RegexScript.fromJson(Map<String, dynamic>.from(raw)));
        n++;
      } catch (e) {
        errors.add('正则：$e');
      }
    }
    counts['正则'] = n;

    // ---------- 快捷回复 ----------
    final replies = <QuickReply>[];
    for (final raw in _asMapList(root['quickReplies'])) {
      try {
        replies.add(QuickReply.fromJson(Map<String, dynamic>.from(raw)));
      } catch (e) {
        errors.add('快捷回复：$e');
      }
    }
    if (replies.isNotEmpty) {
      final merged = <String, QuickReply>{
        for (final r in quickReplyList) r.id: r,
        for (final r in replies) r.id: r,
      };
      await quickReplies.saveAll(merged.values.toList());
    }
    counts['快捷回复'] = replies.length;

    // ---------- 角色分组 ----------
    final groupsIn = <CharacterGroup>[];
    for (final raw in _asMapList(root['groups'])) {
      try {
        groupsIn.add(CharacterGroup.fromJson(Map<String, dynamic>.from(raw)));
      } catch (e) {
        errors.add('分组：$e');
      }
    }
    if (groupsIn.isNotEmpty) {
      final merged = <String, CharacterGroup>{
        for (final g in groupList) g.id: g,
        for (final g in groupsIn) g.id: g,
      };
      await groups.saveAll(merged.values.toList());
    }
    counts['分组'] = groupsIn.length;

    // ---------- 对话 ----------
    n = 0;
    for (final raw in _asMapList(root['chats'])) {
      try {
        final chat = ChatSession.fromJson(Map<String, dynamic>.from(raw));
        await chats.save(chat);
        n++;
      } catch (e) {
        errors.add('对话：$e');
      }
    }
    counts['对话'] = n;

    // ---------- 连接与设置 ----------
    final conns = <ConnectionProfile>[];
    for (final raw in _asMapList(root['connections'])) {
      try {
        conns.add(ConnectionProfile.fromJson(Map<String, dynamic>.from(raw)));
      } catch (e) {
        errors.add('连接：$e');
      }
    }
    if (conns.isNotEmpty) {
      final merged = <String, ConnectionProfile>{
        for (final c in connectionList) c.id: c,
        for (final c in conns) c.id: c,
      };
      connectionList = merged.values.toList();
      counts['连接'] = conns.length;
    }

    final settingsRaw = root['settings'];
    if (settingsRaw is Map) {
      try {
        final restored = AppSettings.fromJson(Map<String, dynamic>.from(settingsRaw));
        // 引用不到已存在的连接时保留原来的选择，避免设置成空
        if (restored.activeConnectionId != null &&
            !connectionList.any((c) => c.id == restored.activeConnectionId)) {
          restored.activeConnectionId = settings.activeConnectionId;
        }
        settings = restored;
        counts['设置'] = 1;
      } catch (e) {
        errors.add('设置：$e');
      }
    }
    await _saveConnections();

    // 内存里的列表直接按磁盘重读一遍，避免增量维护出错
    await loadAll();

    return BackupImportResult(counts: counts, errors: errors);
  }

  List<Map<dynamic, dynamic>> _asMapList(Object? raw) {
    if (raw is! List) return const <Map<dynamic, dynamic>>[];
    return raw.whereType<Map<dynamic, dynamic>>().toList();
  }
}

/// 备份恢复的结果统计。
class BackupImportResult {
  const BackupImportResult({required this.counts, required this.errors});

  BackupImportResult.failure(String message)
      : counts = const <String, int>{},
        errors = <String>[message];

  final Map<String, int> counts;
  final List<String> errors;

  int get total => counts.values.fold(0, (a, b) => a + b);
  bool get ok => total > 0;

  /// 形如「角色 12、对话 40、世界书 3」。
  String get summary {
    final parts = counts.entries
        .where((e) => e.value > 0)
        .map((e) => '${e.key} ${e.value}')
        .toList();
    return parts.isEmpty ? '没有可导入的数据' : parts.join('、');
  }
}

/// 简单的缩进 JSON 编码器（避免重复 import dart:convert 到各处）。
class JsonEncoderIndent {
  const JsonEncoderIndent();
  String convert(Object? value) => _prettyEncode(value, 0);
}

String _prettyEncode(Object? value, int indent) {
  final pad = '  ' * indent;
  final padInner = '  ' * (indent + 1);
  if (value == null) return 'null';
  if (value is String) return _escapeJson(value);
  if (value is num || value is bool) return value.toString();
  if (value is Map) {
    if (value.isEmpty) return '{}';
    final entries = value.entries
        .map((e) => '$padInner${_escapeJson(e.key.toString())}: ${_prettyEncode(e.value, indent + 1)}')
        .join(',\n');
    return '{\n$entries\n$pad}';
  }
  if (value is List) {
    if (value.isEmpty) return '[]';
    final items = value.map((e) => '$padInner${_prettyEncode(e, indent + 1)}').join(',\n');
    return '[\n$items\n$pad]';
  }
  return _escapeJson(value.toString());
}

String _escapeJson(String s) {
  final buffer = StringBuffer('"');
  for (final rune in s.runes) {
    final ch = String.fromCharCode(rune);
    switch (ch) {
      case '"':
        buffer.write(r'\"');
        break;
      case '\\':
        buffer.write(r'\\');
        break;
      case '\n':
        buffer.write(r'\n');
        break;
      case '\r':
        buffer.write(r'\r');
        break;
      case '\t':
        buffer.write(r'\t');
        break;
      default:
        if (rune < 0x20) {
          buffer.write('\\u${rune.toRadixString(16).padLeft(4, '0')}');
        } else {
          buffer.write(ch);
        }
    }
  }
  buffer.write('"');
  return buffer.toString();
}

/// 按时间分组的对话列表。
class GroupedChats {
  GroupedChats(List<ChatSession> chats) : _chats = chats;

  final List<ChatSession> _chats;

  List<ChatSession> get recent {
    final cutoff = DateTime.now().subtract(const Duration(days: 7)).millisecondsSinceEpoch;
    return _chats.where((c) => c.updatedAt >= cutoff).toList();
  }

  List<ChatSession> get older {
    final cutoff = DateTime.now().subtract(const Duration(days: 7)).millisecondsSinceEpoch;
    return _chats.where((c) => c.updatedAt < cutoff).toList();
  }
}
