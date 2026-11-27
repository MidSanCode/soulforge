import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/io/app_paths.dart';
import 'package:soulforge/core/io/chat_store_json.dart';
import 'package:soulforge/core/io/chat_store_sqlite.dart';
import 'package:soulforge/core/models/chat.dart';

ChatSession buildChat({int messages = 3, String id = 'chat1'}) {
  return ChatSession(
    id: id,
    characterId: 'char1',
    characterName: '测试角色',
    title: '对话标题',
    createdAt: 1000,
    updatedAt: 2000,
    personaId: 'p1',
    presetId: 'preset1',
    worldIds: <String>['w1', 'w2'],
    groupId: 'g1',
    folder: '存档',
    metadata: <String, dynamic>{'autoIterationTurns': 2},
    messages: List<ChatMessage>.generate(
      messages,
      (i) => ChatMessage(
        id: 'm$i',
        role: i.isEven ? MessageRole.user : MessageRole.assistant,
        content: '第 $i 条消息',
        name: i.isEven ? '我' : '测试角色',
        sendDate: 1000 + i,
        swipes: <String>['第 $i 条消息', '第 $i 条备选'],
        swipeIndex: 0,
        extra: <String, dynamic>{'idx': i},
      ),
    ),
  );
}

void main() {
  late Directory temp;
  late AppPaths paths;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('soulforge_chatstore_');
    paths = await AppPaths.override(temp.path);
  });

  tearDown(() async {
    // Windows 上 sqlite 文件句柄释放略有延迟，删不掉就留给系统临时目录清理。
    try {
      if (temp.existsSync()) await temp.delete(recursive: true);
    } catch (_) {}
  });

  group('SQLite 存储', () {
    test('保存后能完整读回（含 swipe、extra、元数据）', () async {
      final store = SqliteChatStore(paths);
      await store.init();

      await store.save(buildChat(messages: 3));
      final loaded = await store.load('char1', 'chat1');

      expect(loaded, isNotNull);
      expect(loaded!.id, 'chat1');
      expect(loaded.title, '对话标题');
      expect(loaded.characterName, '测试角色');
      expect(loaded.personaId, 'p1');
      expect(loaded.presetId, 'preset1');
      expect(loaded.worldIds, <String>['w1', 'w2']);
      expect(loaded.groupId, 'g1');
      expect(loaded.folder, '存档');
      expect(loaded.metadata['autoIterationTurns'], 2);
      expect(loaded.messages.length, 3);

      final second = loaded.messages[1];
      expect(second.role, MessageRole.assistant);
      expect(second.content, '第 1 条消息');
      expect(second.swipes, <String>['第 1 条消息', '第 1 条备选']);
      expect(second.swipeIndex, 0);
      expect(second.name, '测试角色');
      expect(second.sendDate, 1001);
      expect(second.extra['idx'], 1);

      await store.close();
    });

    test('追加一条消息后只多一行，其他内容不变', () async {
      final store = SqliteChatStore(paths);
      await store.init();

      final chat = buildChat(messages: 3);
      await store.save(chat);

      chat.messages.add(ChatMessage(
        id: 'm3',
        role: MessageRole.user,
        content: '新追加的',
        sendDate: 2000,
      ));
      await store.save(chat);

      final loaded = await store.load('char1', 'chat1');
      expect(loaded!.messages.length, 4);
      expect(loaded.messages.last.content, '新追加的');
      expect(loaded.messages.first.content, '第 0 条消息');

      await store.close();
    });

    test('修改中间一条消息能落盘', () async {
      final store = SqliteChatStore(paths);
      await store.init();

      final chat = buildChat(messages: 3);
      await store.save(chat);

      chat.messages[1].setContent('改过的内容');
      chat.messages[1].isEdited = true;
      await store.save(chat);

      final loaded = await store.load('char1', 'chat1');
      expect(loaded!.messages[1].content, '改过的内容');
      expect(loaded.messages[1].isEdited, isTrue);

      await store.close();
    });

    test('删除中间一条消息后读回数量正确', () async {
      final store = SqliteChatStore(paths);
      await store.init();

      final chat = buildChat(messages: 3);
      await store.save(chat);

      chat.messages.removeAt(1);
      await store.save(chat);

      final loaded = await store.load('char1', 'chat1');
      expect(loaded!.messages.length, 2);
      expect(loaded.messages.map((m) => m.id), <String>['m0', 'm2']);

      await store.close();
    });

    test('消息顺序按 seq 而不是 sendDate', () async {
      final store = SqliteChatStore(paths);
      await store.init();

      // 故意让 sendDate 乱序
      final chat = ChatSession(
        id: 'chat1',
        characterId: 'char1',
        messages: <ChatMessage>[
          ChatMessage(id: 'a', role: MessageRole.user, content: 'A', sendDate: 999),
          ChatMessage(id: 'b', role: MessageRole.user, content: 'B', sendDate: 1),
        ],
      );
      await store.save(chat);

      final loaded = await store.load('char1', 'chat1');
      expect(loaded!.messages.map((m) => m.id), <String>['a', 'b']);

      await store.close();
    });

    test('listAll 返回全部对话并按更新时间倒序', () async {
      final store = SqliteChatStore(paths);
      await store.init();

      // touch: false 保留测试指定的更新时间，否则 save 会刷新成「现在」
      await store.save(buildChat(id: 'c1').copyForTest(updatedAt: 100), touch: false);
      await store.save(buildChat(id: 'c2').copyForTest(updatedAt: 300), touch: false);
      await store.save(buildChat(id: 'c3').copyForTest(updatedAt: 200), touch: false);

      final all = await store.listAll();
      expect(all.map((c) => c.id), <String>['c2', 'c3', 'c1']);
      expect(all.first.messages.length, 3);

      await store.close();
    });

    test('删除对话会连带清掉消息', () async {
      final store = SqliteChatStore(paths);
      await store.init();

      await store.save(buildChat());
      await store.delete('char1', 'chat1');

      expect(await store.load('char1', 'chat1'), isNull);
      expect(await store.listAll(), isEmpty);

      await store.close();
    });

    test('重新打开数据库后数据还在（持久化）', () async {
      final first = SqliteChatStore(paths);
      await first.init();
      await first.save(buildChat(messages: 5));
      await first.close();

      final second = SqliteChatStore(paths);
      await second.init();
      final loaded = await second.load('char1', 'chat1');
      expect(loaded!.messages.length, 5);
      await second.close();
    });

    test('保存空对话不报错', () async {
      final store = SqliteChatStore(paths);
      await store.init();

      final chat = ChatSession(id: 'empty', characterId: 'char1');
      await store.save(chat);

      final loaded = await store.load('char1', 'empty');
      expect(loaded, isNotNull);
      expect(loaded!.messages, isEmpty);

      await store.close();
    });
  });

  group('JSON 到 SQLite 的迁移', () {
    test('首次 init 会把老 JSON 对话搬进库，且保留原更新时间', () async {
      // 先用 JSON 存储写两份对话
      final legacy = JsonChatStore(paths);
      await legacy.init();
      await legacy.save(buildChat(id: 'old1').copyForTest(updatedAt: 555), touch: false);
      await legacy.save(buildChat(id: 'old2').copyForTest(updatedAt: 777), touch: false);

      // 换成 SQLite
      final store = SqliteChatStore(paths);
      await store.init();

      final all = await store.listAll();
      expect(all.length, 2);
      expect(
        all.map((c) => c.updatedAt).toSet(),
        <int>{555, 777},
        reason: '迁移必须保留原始时间，否则所有历史对话都会跳到最前面',
      );

      final loaded = await store.load('char1', 'old1');
      expect(loaded!.messages.length, 3);
      await store.close();
    });

    test('迁移只做一次（有标记文件就跳过）', () async {
      final legacy = JsonChatStore(paths);
      await legacy.save(buildChat(id: 'old1'));

      final store = SqliteChatStore(paths);
      await store.init();
      await store.delete('char1', 'old1');
      expect(await store.listAll(), isEmpty);

      // 再 init 一次不应该把删掉的对话又搬回来
      await store.init();
      expect(await store.listAll(), isEmpty);

      await store.close();
    });

    test('迁移不删除原始 JSON 文件', () async {
      final legacy = JsonChatStore(paths);
      await legacy.save(buildChat(id: 'old1'));

      final store = SqliteChatStore(paths);
      await store.init();
      await store.close();

      expect(await JsonStore.exists(paths.chatFile('char1', 'old1')), isTrue);
    });
  });
}

/// 测试辅助：改更新时间。
extension on ChatSession {
  ChatSession copyForTest({int? updatedAt}) {
    this.updatedAt = updatedAt ?? this.updatedAt;
    return this;
  }
}
