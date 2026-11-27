import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Web 端共享的 IndexedDB 连接。
///
/// 聊天记录和用量统计在同一个库里（不同 objectStore），
/// 只开一个连接，避免多连接互相阻塞版本升级。
class IdbDatabase {
  const IdbDatabase._();

  static const String name = 'soulforge';
  static const int version = 1;

  static const String chatsStore = 'chats';
  static const String messagesStore = 'messages';
  static const String usageStore = 'usage';

  static web.IDBDatabase? _db;
  static Future<web.IDBDatabase>? _opening;

  static Future<web.IDBDatabase> open() {
    final existing = _db;
    if (existing != null) return Future<web.IDBDatabase>.value(existing);
    return _opening ??= _open();
  }

  static Future<web.IDBDatabase> _open() {
    final completer = Completer<web.IDBDatabase>();
    final request = web.window.indexedDB.open(name, version);

    request.onupgradeneeded = ((web.Event event) {
      final db = request.result as web.IDBDatabase;
      _upgrade(db);
    }).toJS;

    request.onsuccess = ((web.Event event) {
      final db = request.result as web.IDBDatabase;
      // 别的标签页要升级 schema 时主动断开，否则会一直挡住它。
      db.onversionchange = ((web.Event e) {
        db.close();
        _db = null;
        _opening = null;
      }).toJS;
      _db = db;
      completer.complete(db);
    }).toJS;

    request.onerror = ((web.Event event) {
      _opening = null;
      completer.completeError(
        StateError('无法打开 IndexedDB：${request.error?.message ?? 'unknown'}'),
      );
    }).toJS;

    request.onblocked = ((web.Event event) {
      completer.completeError(
        StateError('IndexedDB 被其他标签页占用，请关闭其他窗口后重试'),
      );
    }).toJS;

    return completer.future;
  }

  static void _upgrade(web.IDBDatabase db) {
    if (!db.objectStoreNames.contains(chatsStore)) {
      final store = db.createObjectStore(
        chatsStore,
        web.IDBObjectStoreParameters(keyPath: 'id'.toJS),
      );
      store.createIndex('by_character', 'characterId'.toJS);
      store.createIndex('by_updated', 'updatedAt'.toJS);
    }

    if (!db.objectStoreNames.contains(messagesStore)) {
      final store = db.createObjectStore(
        messagesStore,
        web.IDBObjectStoreParameters(keyPath: 'key'.toJS),
      );
      store.createIndex('by_chat', 'chatId'.toJS);
      store.createIndex('by_chat_seq', <String>['chatId', 'seq'].jsify()!);
    }

    if (!db.objectStoreNames.contains(usageStore)) {
      final store = db.createObjectStore(
        usageStore,
        web.IDBObjectStoreParameters(keyPath: 'id'.toJS, autoIncrement: true),
      );
      store.createIndex('by_day', 'day'.toJS);
      store.createIndex('by_ts', 'ts'.toJS);
      store.createIndex('by_model_day', <String>['model', 'day'].jsify()!);
    }
  }

  /// 关掉连接（测试或强制重置用）。
  static void close() {
    _db?.close();
    _db = null;
    _opening = null;
  }
}
