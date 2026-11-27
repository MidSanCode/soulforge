import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/chat.dart';
import 'app_paths.dart';
import 'chat_store.dart';
import 'chat_store_migration.dart';
import 'sqlite_database.dart';

/// 基于 SQLite 的聊天存储（桌面 / 移动端）。
///
/// 核心设计：消息按行存，保存时用「内容指纹」比出真正变化的行，
/// 只写那几行。5000 条消息的对话追加一条消息，写入量是 1 行而不是 5MB 字符串。
///
/// 数据库位置：`<数据目录>/soulforge.db`。用 WAL 模式，写入不阻塞读取。
class SqliteChatStore extends ChatStore {
  SqliteChatStore(this.paths);

  final AppPaths paths;

  Database? _db;
  Future<Database>? _opening;

  /// 已落盘消息的指纹：chatId -> messageId -> fingerprint。
  ///
  /// 只存在于内存，进程重启后为空——首次保存会全量写一遍，之后走增量。
  final Map<String, Map<String, int>> _prints = <String, Map<String, int>>{};

  @override
  String get label => 'SQLite（soulforge.db）';

  Future<Database> get _database {
    final existing = _db;
    if (existing != null) return Future<Database>.value(existing);
    return _opening ??= _open().then((db) {
      _db = db;
      return db;
    });
  }

  Future<Database> _open() {
    // 连接由 SoulForgeDatabase 统一管理：用量统计用的是同一个 .db 文件，
    // 两边共享一个句柄，谁也不能单方面 close。
    return SoulForgeDatabase.forPath(paths.databaseFile);
  }

  @override
  Future<void> init() async {
    await _database;
    await migrateLegacyChats(paths, this);
  }

  @override
  Future<List<ChatSession>> listAll() async {
    final db = await _database;
    final chatRows = await db.query('chats', orderBy: 'updated_at DESC');
    if (chatRows.isEmpty) return <ChatSession>[];

    // 一次把所有消息捞出来再按 chat 分组——比每个对话单独查一次快得多，
    // 也和原来 JSON 实现「启动即全量」的行为一致。
    final msgRows = await db.query('messages', orderBy: 'chat_id ASC, seq ASC');
    final grouped = <String, List<ChatMessage>>{};
    for (final row in msgRows) {
      final chatId = (row['chat_id'] ?? '').toString();
      (grouped[chatId] ??= <ChatMessage>[]).add(_messageFromRow(row));
    }

    return chatRows
        .map((row) => _chatFromRow(row, grouped[(row['id'] ?? '').toString()] ?? <ChatMessage>[]))
        .toList();
  }

  @override
  Future<List<ChatSession>> listForCharacter(String characterId) async {
    final db = await _database;
    final chatRows = await db.query(
      'chats',
      where: 'character_id = ?',
      whereArgs: <Object?>[characterId],
      orderBy: 'updated_at DESC',
    );
    if (chatRows.isEmpty) return <ChatSession>[];

    final ids = chatRows.map((r) => (r['id'] ?? '').toString()).toList();
    final placeholders = List<String>.filled(ids.length, '?').join(',');
    final msgRows = await db.query(
      'messages',
      where: 'chat_id IN ($placeholders)',
      whereArgs: ids,
      orderBy: 'chat_id ASC, seq ASC',
    );
    final grouped = <String, List<ChatMessage>>{};
    for (final row in msgRows) {
      final chatId = (row['chat_id'] ?? '').toString();
      (grouped[chatId] ??= <ChatMessage>[]).add(_messageFromRow(row));
    }

    return chatRows
        .map((row) => _chatFromRow(row, grouped[(row['id'] ?? '').toString()] ?? <ChatMessage>[]))
        .toList();
  }

  @override
  Future<ChatSession?> load(String characterId, String chatId) async {
    final db = await _database;
    final chatRows = await db.query('chats', where: 'id = ?', whereArgs: <Object?>[chatId], limit: 1);
    if (chatRows.isEmpty) return null;

    final msgRows = await db.query(
      'messages',
      where: 'chat_id = ?',
      whereArgs: <Object?>[chatId],
      orderBy: 'seq ASC',
    );
    final messages = msgRows.map(_messageFromRow).toList();
    final session = _chatFromRow(chatRows.first, messages);

    // 记住指纹，下次保存就能走增量。
    _prints[chatId] = <String, int>{
      for (var i = 0; i < messages.length; i++) messages[i].id: _fingerprint(messages[i], i),
    };
    return session;
  }

  @override
  Future<void> save(ChatSession chat, {bool touch = true}) async {
    final db = await _database;
    if (touch) chat.touch();

    final prev = _prints[chat.id] ?? const <String, int>{};
    final next = <String, int>{};
    final dirty = <int>[];

    for (var i = 0; i < chat.messages.length; i++) {
      final m = chat.messages[i];
      final fp = _fingerprint(m, i);
      next[m.id] = fp;
      if (prev[m.id] != fp) dirty.add(i);
    }
    final removed = prev.keys.where((id) => !next.containsKey(id)).toList();

    await db.transaction((txn) async {
      await txn.insert(
        'chats',
        _chatRow(chat),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      for (final id in removed) {
        await txn.delete(
          'messages',
          where: 'chat_id = ? AND id = ?',
          whereArgs: <Object?>[chat.id, id],
        );
      }

      if (dirty.isNotEmpty) {
        final batch = txn.batch();
        for (final i in dirty) {
          batch.insert(
            'messages',
            _messageRow(chat.id, i, chat.messages[i]),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }
    });

    _prints[chat.id] = next;
  }

  @override
  Future<void> delete(String characterId, String chatId) async {
    final db = await _database;
    await db.transaction((txn) async {
      await txn.delete('messages', where: 'chat_id = ?', whereArgs: <Object?>[chatId]);
      await txn.delete('chats', where: 'id = ?', whereArgs: <Object?>[chatId]);
    });
    _prints.remove(chatId);
  }

  @override
  Future<void> close() async {
    // 连接是共享的，这里只丢掉自己的引用。
    _db = null;
    _opening = null;
    _prints.clear();
  }

  // ---------- 行转换 ----------

  Map<String, Object?> _chatRow(ChatSession c) => <String, Object?>{
        'id': c.id,
        'character_id': c.characterId,
        'character_name': c.characterName,
        'title': c.title,
        'created_at': c.createdAt,
        'updated_at': c.updatedAt,
        'persona_id': c.personaId,
        'preset_id': c.presetId,
        'world_ids': jsonEncode(c.worldIds),
        'group_id': c.groupId,
        'metadata': jsonEncode(c.metadata),
        'folder': c.folder,
        'message_count': c.messages.length,
      };

  Map<String, Object?> _messageRow(String chatId, int seq, ChatMessage m) => <String, Object?>{
        'chat_id': chatId,
        'id': m.id,
        'seq': seq,
        'role': m.role.name,
        'content': m.content,
        'swipes': jsonEncode(m.swipes),
        'swipe_index': m.swipeIndex,
        'name': m.name,
        'send_date': m.sendDate,
        'is_edited': m.isEdited ? 1 : 0,
        'extra': jsonEncode(m.extra),
        'hidden': m.hidden ? 1 : 0,
      };

  ChatSession _chatFromRow(Map<String, Object?> row, List<ChatMessage> messages) {
    return ChatSession(
      id: (row['id'] ?? '').toString(),
      characterId: (row['character_id'] ?? '').toString(),
      characterName: (row['character_name'] ?? '').toString(),
      title: (row['title'] ?? '').toString(),
      messages: messages,
      createdAt: (row['created_at'] as num?)?.toInt() ?? 0,
      updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
      personaId: row['persona_id']?.toString(),
      presetId: row['preset_id']?.toString(),
      worldIds: _stringList(row['world_ids']),
      groupId: row['group_id']?.toString(),
      metadata: _map(row['metadata']),
      folder: (row['folder'] ?? '').toString(),
    );
  }

  ChatMessage _messageFromRow(Map<String, Object?> row) {
    return ChatMessage.fromJson(<String, dynamic>{
      'id': row['id'],
      'role': row['role'],
      'content': row['content'],
      'swipes': _decode(row['swipes'], <dynamic>[]),
      'swipeIndex': row['swipe_index'],
      'name': row['name'],
      'sendDate': row['send_date'],
      'isEdited': row['is_edited'] == 1,
      'extra': _decode(row['extra'], <String, dynamic>{}),
      'hidden': row['hidden'] == 1,
    });
  }

  /// 内容指纹：只要这些字段没变，就不需要重写这一行。
  ///
  /// 用 [Object.hash] 组合而不是序列化整条消息——序列化才是我们想避免的开销。
  int _fingerprint(ChatMessage m, int seq) {
    return Object.hash(
      seq,
      m.role.index,
      m.content,
      m.swipes.length,
      m.swipeIndex,
      m.name,
      m.sendDate,
      m.isEdited,
      m.hidden,
      m.extra.isEmpty ? 0 : jsonEncode(m.extra).hashCode,
    );
  }

  static dynamic _decode(Object? raw, dynamic fallback) {
    if (raw is! String || raw.isEmpty) return fallback;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return fallback;
    }
  }

  static List<String> _stringList(Object? raw) {
    final decoded = _decode(raw, <dynamic>[]);
    if (decoded is List) return decoded.map((e) => e.toString()).toList();
    return <String>[];
  }

  static Map<String, dynamic> _map(Object? raw) {
    final decoded = _decode(raw, <String, dynamic>{});
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return <String, dynamic>{};
  }
}
