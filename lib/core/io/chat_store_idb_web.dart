import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../models/chat.dart';
import 'app_paths.dart';
import 'chat_store.dart';
import 'chat_store_migration.dart';
import 'idb_database_web.dart';

/// 基于 IndexedDB 的聊天存储（Web 平台）。
///
/// 为什么不用 localStorage：单域名只有 5MB，一张 1024×1024 的 PNG 存 base64
/// 就 1.5MB，几张图就把整个应用的存储撑爆。IndexedDB 走的是磁盘配额
/// （通常几百 MB 起），而且支持事务和索引。
///
/// 结构：
/// - `chats`：一段对话一行，keyPath = id
/// - `messages`：一条消息一行，keyPath = `"<chatId>\u0001<messageId>"`
///   —— 用这个前缀拼法是为了能用 key range 一次性删掉整段对话的消息。
/// - `usage`：用量统计，见 `UsageStore`。
class IdbChatStore extends ChatStore {
  IdbChatStore(this.paths);

  final AppPaths paths;

  static const String chatsStore = IdbDatabase.chatsStore;
  static const String messagesStore = IdbDatabase.messagesStore;

  /// 消息 key 的分隔符：不可见控制字符，不会出现在 id 里。
  static const String _sep = '\u0001';

  @override
  String get label => 'IndexedDB（${IdbDatabase.name}）';

  Future<web.IDBDatabase> get _database => IdbDatabase.open();

  @override
  Future<void> init() async {
    await _database;
    await migrateLegacyChats(paths, this);
  }

  @override
  Future<List<ChatSession>> listAll() async {
    final db = await _database;
    final tx = db.transaction(
      <String>[chatsStore, messagesStore].jsify()!,
      'readonly',
    );
    final chatRows = await _rowsFromStore(tx.objectStore(chatsStore));
    if (chatRows.isEmpty) return <ChatSession>[];

    // 一次把所有消息捞出来再分组，而不是每个对话单独查一次。
    // 和 SQLite 实现保持同样的语义：listAll 返回的对话是完整的，
    // 因为列表页要靠 lastMessage 做预览，界面也可能直接拿这个对象打开聊天。
    final msgRows = await _rowsFromStore(tx.objectStore(messagesStore));
    final grouped = <String, Map<int, ChatMessage>>{};
    for (final row in msgRows) {
      final chatId = (row['chatId'] ?? '').toString();
      final msg = _messageOf(row);
      if (msg == null) continue;
      (grouped[chatId] ??= <int, ChatMessage>{})[(row['seq'] as num?)?.toInt() ?? 0] = msg;
    }

    final sessions = <ChatSession>[];
    for (final row in chatRows) {
      final data = _mapOf(row['data']);
      if (data.isEmpty) continue;
      final session = ChatSession.fromJson(data);
      final bucket = grouped[session.id];
      if (bucket != null && bucket.isNotEmpty) {
        final order = bucket.keys.toList()..sort();
        session.messages = order.map((k) => bucket[k]!).toList();
      }
      sessions.add(session);
    }
    sessions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return sessions;
  }

  @override
  Future<List<ChatSession>> listForCharacter(String characterId) async {
    final all = await listAll();
    return all.where((c) => c.characterId == characterId).toList();
  }

  @override
  Future<ChatSession?> load(String characterId, String chatId) async {
    final db = await _database;
    final tx = db.transaction(
      <String>[chatsStore, messagesStore].jsify()!,
      'readonly',
    );

    final chatRequest = tx.objectStore(chatsStore).get(chatId.toJS);
    final msgRows = await _rowsFromIndex(
      tx.objectStore(messagesStore).index('by_chat'),
      web.IDBKeyRange.only(chatId.toJS),
    );

    final chatRaw = (await _request(chatRequest)).dartify();
    if (chatRaw is! Map) return null;
    final data = _mapOf(chatRaw['data']);
    if (data.isEmpty) return null;

    // seq 才是顺序的权威来源（sendDate 可能为 0 或相同）。
    final indexed = <int, ChatMessage>{};
    for (final row in msgRows) {
      final msg = _messageOf(row);
      if (msg == null) continue;
      indexed[(row['seq'] as num?)?.toInt() ?? 0] = msg;
    }
    final order = indexed.keys.toList()..sort();

    final session = ChatSession.fromJson(data);
    session.messages = order.map((k) => indexed[k]!).toList();
    return session;
  }

  @override
  Future<void> save(ChatSession chat, {bool touch = true}) async {
    final db = await _database;
    if (touch) chat.touch();

    final tx = db.transaction(
      <String>[chatsStore, messagesStore].jsify()!,
      'readwrite',
    );
    final chatStore = tx.objectStore(chatsStore);
    final msgStore = tx.objectStore(messagesStore);

    chatStore.put(<String, dynamic>{
      'id': chat.id,
      'characterId': chat.characterId,
      'updatedAt': chat.updatedAt,
      'data': _chatMeta(chat),
    }.jsify()!);

    // 先清掉旧消息再全量写。IDB 事务是原子的，中途失败不会留下半份数据；
    // 几千条消息在一个事务里 put 完通常只要几毫秒。
    msgStore.delete(_chatKeyRange(chat.id));
    for (var i = 0; i < chat.messages.length; i++) {
      msgStore.put(_messageRecord(chat.id, i, chat.messages[i]));
    }

    await _transactionDone(tx);
  }

  @override
  Future<void> delete(String characterId, String chatId) async {
    final db = await _database;
    final tx = db.transaction(
      <String>[chatsStore, messagesStore].jsify()!,
      'readwrite',
    );
    tx.objectStore(chatsStore).delete(chatId.toJS);
    tx.objectStore(messagesStore).delete(_chatKeyRange(chatId));
    await _transactionDone(tx);
  }

  @override
  Future<void> close() async {
    // 连接是聊天库和用量库共享的，这里不做实际关闭。
  }

  // ---------- 记录构造 ----------

  /// 对话元数据（不含 messages，避免重复存储）。
  Map<String, dynamic> _chatMeta(ChatSession c) => <String, dynamic>{
        'id': c.id,
        'characterId': c.characterId,
        'characterName': c.characterName,
        'title': c.title,
        'createdAt': c.createdAt,
        'updatedAt': c.updatedAt,
        'personaId': c.personaId,
        'presetId': c.presetId,
        'worldIds': c.worldIds,
        'groupId': c.groupId,
        'metadata': c.metadata,
        'folder': c.folder,
        'messages': <dynamic>[],
      };

  JSAny _messageRecord(String chatId, int seq, ChatMessage m) {
    return <String, dynamic>{
      'key': '$chatId$_sep${m.id}',
      'chatId': chatId,
      'seq': seq,
      'data': m.toJson(),
    }.jsify()!;
  }

  ChatMessage? _messageOf(Map<String, dynamic> row) {
    final data = _mapOf(row['data']);
    if (data.isEmpty) return null;
    try {
      return ChatMessage.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  web.IDBKeyRange _chatKeyRange(String chatId) {
    return web.IDBKeyRange.bound('$chatId$_sep'.toJS, '$chatId$_sep\uffff'.toJS);
  }

  // ---------- JS 互操作辅助 ----------

  Future<JSAny?> _request(web.IDBRequest request) {
    final completer = Completer<JSAny?>();
    request.onsuccess = ((web.Event e) {
      if (!completer.isCompleted) completer.complete(request.result);
    }).toJS;
    request.onerror = ((web.Event e) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError('IndexedDB 操作失败：${request.error?.message ?? 'unknown'}'),
        );
      }
    }).toJS;
    return completer.future;
  }

  Future<List<Map<String, dynamic>>> _rowsFromStore(
    web.IDBObjectStore store, [
    web.IDBKeyRange? range,
  ]) async {
    return _rows(await _request(store.getAll(range)));
  }

  Future<List<Map<String, dynamic>>> _rowsFromIndex(
    web.IDBIndex index, [
    web.IDBKeyRange? range,
  ]) async {
    return _rows(await _request(index.getAll(range)));
  }

  List<Map<String, dynamic>> _rows(JSAny? result) {
    final raw = result.dartify();
    if (raw is! List) return <Map<String, dynamic>>[];
    return raw.map(_mapOf).where((m) => m.isNotEmpty).toList();
  }

  Future<void> _transactionDone(web.IDBTransaction tx) {
    final completer = Completer<void>();
    tx.oncomplete = ((web.Event e) {
      if (!completer.isCompleted) completer.complete();
    }).toJS;
    tx.onerror = ((web.Event e) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('IndexedDB 事务失败'));
      }
    }).toJS;
    tx.onabort = ((web.Event e) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('IndexedDB 事务被中止'));
      }
    }).toJS;
    return completer.future;
  }

  static Map<String, dynamic> _mapOf(Object? raw) {
    if (raw is Map) {
      try {
        return Map<String, dynamic>.from(raw);
      } catch (_) {
        return <String, dynamic>{};
      }
    }
    return <String, dynamic>{};
  }
}
