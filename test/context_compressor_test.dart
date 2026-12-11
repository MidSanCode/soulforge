import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/api/backend_adapter.dart';
import 'package:soulforge/core/api/llm_client.dart';
import 'package:soulforge/core/models/chat.dart';
import 'package:soulforge/core/models/settings.dart';
import 'package:soulforge/core/prompt/context_compressor.dart';

/// 假的模型客户端：只实现 [complete]（压缩只需要一次性补全）。
class _FakeClient extends LlmClient {
  _FakeClient({this.reply = '这是模型给的摘要，讲了两人在酒馆相遇并约好第二天再见面。'});

  final String reply;
  Object? error;
  int calls = 0;
  GenerationRequest? lastRequest;

  @override
  Future<String> complete(GenerationRequest request) async {
    calls++;
    lastRequest = request;
    final e = error;
    if (e != null) throw e;
    return reply;
  }
}

ConnectionProfile _connection({int maxContextTokens = 8192}) => ConnectionProfile(
      id: 'p1',
      name: '测试',
      model: 'gpt-test',
      maxContextTokens: maxContextTokens,
    );

ChatSession _chat(int count) {
  final chat = ChatSession(id: 'chat1', characterId: 'c1', characterName: '亚瑟');
  for (var i = 0; i < count; i++) {
    chat.messages.add(ChatMessage(
      id: 'm$i',
      role: i.isEven ? MessageRole.user : MessageRole.assistant,
      content: '第 $i 条消息的内容，这里随便写点东西凑长度。',
      name: i.isEven ? '我' : '亚瑟',
      sendDate: 1700000000000 + i * 1000,
    ));
  }
  return chat;
}

void main() {
  group('ContextCompressor 压缩', () {
    test('消息太少时拒绝，不调模型', () async {
      final client = _FakeClient();
      final chat = _chat(5);
      final result = await ContextCompressor(client: client).compress(
        chat: chat,
        connection: _connection(),
        keepRecent: 8,
      );

      expect(result.ok, isFalse);
      expect(result.error, contains('至少'));
      // 钱不能白花：没到阈值就别发请求
      expect(client.calls, 0);
      expect(chat.messages.length, 5);
    });

    test('正常压缩：原文被隐藏、摘要插在被压消息之后', () async {
      final client = _FakeClient();
      final chat = _chat(20);
      final result = await ContextCompressor(client: client).compress(
        chat: chat,
        connection: _connection(),
        keepRecent: 8,
        userName: '我',
        charName: '亚瑟',
      );

      expect(result.ok, isTrue, reason: result.error);
      expect(client.calls, 1);
      expect(result.compressedCount, 12);

      // 前 12 条被隐藏，后 8 条保持原样
      for (var i = 0; i < 12; i++) {
        expect(chat.messages[i].hidden, isTrue, reason: '第 $i 条应被隐藏');
        expect(chat.messages[i].extra['compressedInto'], result.summaryMessageId);
      }
      for (var i = 12; i < 20; i++) {
        expect(chat.messages[i].hidden, isFalse, reason: '第 $i 条应保留');
      }

      // 摘要插在第 12 条之后（index 12），并且是 system 消息
      final summary = chat.messages[12];
      expect(summary.id, result.summaryMessageId);
      expect(summary.role, MessageRole.system);
      expect(summary.content, startsWith('【前情摘要】'));
      expect(summary.extra['kind'], 'summary');
      expect(summary.extra['compressedCount'], 12);
      expect((summary.extra['compressedIds'] as List).length, 12);

      // 原文一条都没删
      expect(chat.messages.length, 21);
    });

    test('token 统计：压完一定比压之前少', () async {
      final client = _FakeClient();
      final chat = _chat(30);
      final result = await ContextCompressor(client: client).compress(
        chat: chat,
        connection: _connection(),
        keepRecent: 8,
      );
      expect(result.ok, isTrue);
      expect(result.tokensBefore, greaterThan(0));
      expect(result.savedTokens, greaterThan(0));
      expect(result.tokensAfter, lessThan(result.tokensBefore));
    });

    test('keepRecent = 0 时全部压掉', () async {
      final client = _FakeClient();
      final chat = _chat(6);
      final result = await ContextCompressor(client: client).compress(
        chat: chat,
        connection: _connection(),
        keepRecent: 0,
      );
      expect(result.ok, isTrue);
      expect(result.compressedCount, 6);
    });

    test('模型报错时不改对话', () async {
      final client = _FakeClient()..error = BackendException('boom', statusCode: 500);
      final chat = _chat(20);
      final result = await ContextCompressor(client: client).compress(
        chat: chat,
        connection: _connection(),
      );

      expect(result.ok, isFalse);
      expect(result.error, isNotEmpty);
      expect(chat.messages.length, 20);
      expect(chat.messages.any((m) => m.hidden), isFalse);
    });

    test('模型返回空摘要时放弃，不留半成品', () async {
      final client = _FakeClient(reply: '   ');
      final chat = _chat(20);
      final result = await ContextCompressor(client: client).compress(
        chat: chat,
        connection: _connection(),
      );
      expect(result.ok, isFalse);
      expect(chat.messages.length, 20);
      expect(chat.messages.any((m) => m.hidden), isFalse);
    });

    test('剥掉代码围栏和「摘要：」前缀', () async {
      final client = _FakeClient(reply: '```\n摘要：两人在雨夜分开。\n```');
      final chat = _chat(12);
      final result = await ContextCompressor(client: client).compress(
        chat: chat,
        connection: _connection(),
        keepRecent: 4,
      );
      expect(result.ok, isTrue);
      expect(result.summary, '两人在雨夜分开。');
      expect(result.summary, isNot(contains('```')));
    });

    test('压缩请求本身是「系统提示 + 转写文本」两条，且关了流式', () async {
      final client = _FakeClient();
      await ContextCompressor(client: client).compress(
        chat: _chat(20),
        connection: _connection(),
      );
      final req = client.lastRequest!;
      expect(req.messages.length, 2);
      expect(req.messages.first.role, 'system');
      expect(req.messages.last.content, contains('亚瑟'));
      expect(req.stream, isFalse);
    });

    test('隐藏消息不会被重复压缩', () async {
      final client = _FakeClient();
      final compressor = ContextCompressor(client: client);
      final chat = _chat(20);
      final first = await compressor.compress(
        chat: chat,
        connection: _connection(),
        keepRecent: 8,
      );
      expect(first.ok, isTrue);

      final second = await compressor.compress(
        chat: chat,
        connection: _connection(),
        keepRecent: 8,
      );
      // 剩下 8 条 + 1 条摘要，再留 8 条 → 不够压，应该被拒绝
      expect(second.ok, isFalse);
    });
  });

  group('ContextCompressor 撤销', () {
    test('撤销后原文恢复、摘要消失', () async {
      final client = _FakeClient();
      final compressor = ContextCompressor(client: client);
      final chat = _chat(20);
      final result = await compressor.compress(
        chat: chat,
        connection: _connection(),
        keepRecent: 8,
      );
      expect(result.ok, isTrue);

      final restored = compressor.undo(chat, result.summaryMessageId);
      expect(restored, 12);
      expect(chat.messages.length, 20);
      expect(chat.messages.any((m) => m.hidden), isFalse);
      expect(chat.messages.any((m) => m.extra['kind'] == 'summary'), isFalse);
      expect(
        chat.messages.any((m) => m.extra.containsKey('compressedInto')),
        isFalse,
      );
    });

    test('撤销不存在的摘要返回 0', () {
      final chat = _chat(4);
      expect(ContextCompressor(client: _FakeClient()).undo(chat, 'nope'), 0);
      expect(chat.messages.length, 4);
    });
  });
}
