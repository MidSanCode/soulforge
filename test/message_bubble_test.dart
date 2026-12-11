import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/models/attachment.dart';
import 'package:soulforge/core/models/chat.dart';
import 'package:soulforge/state/app_state.dart';
import 'package:soulforge/state/chat_runtime.dart';
import 'package:soulforge/ui/widgets/message_bubble.dart';

import 'helpers/repo_factory.dart';
import 'helpers/widget_harness.dart';

void main() {
  group('formatMessageTime', () {
    final now = DateTime(2026, 12, 6, 20, 30);

    test('今天的消息只给时分', () {
      final ts = DateTime(2026, 12, 6, 9, 5).millisecondsSinceEpoch;
      expect(formatMessageTime(ts, now: now), '09:05');
    });

    test('今年的旧消息带月日', () {
      final ts = DateTime(2026, 3, 18, 7, 0).millisecondsSinceEpoch;
      expect(formatMessageTime(ts, now: now), '03-18 07:00');
    });

    test('往年的消息带年份', () {
      final ts = DateTime(2025, 12, 31, 23, 59).millisecondsSinceEpoch;
      expect(formatMessageTime(ts, now: now), '2025-12-31 23:59');
    });

    test('没有时间戳时返回空串，不显示 1970', () {
      expect(formatMessageTime(0, now: now), '');
      expect(formatMessageTime(-1, now: now), '');
    });
  });

  group('MessageBubble 聊天工具布局', () {
    late Directory tempDir;
    late AppState appState;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('soulforge_bubble_');
      appState = await buildAppState(tempDir.path);
    });

    tearDown(() async {
      try {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    ChatRuntime runtimeFor(List<ChatMessage> messages) {
      final chat = ChatSession(
        id: 'chat1',
        characterId: 'c1',
        characterName: '亚瑟',
        messages: messages,
      );
      return ChatRuntime(appState: appState, chat: chat);
    }

    ChatMessage msg({
      String id = 'm1',
      MessageRole role = MessageRole.assistant,
      String content = '在的，怎么了？',
      String name = '亚瑟',
      Map<String, dynamic>? extra,
    }) {
      return ChatMessage(
        id: id,
        role: role,
        content: content,
        name: name,
        sendDate: DateTime.now().millisecondsSinceEpoch,
        extra: extra,
      );
    }

    Future<void> pump(WidgetTester tester, Widget child) async {
      useScreenSize(tester, const Size(360, 780));
      await tester.pumpWidget(wrapApp(Scaffold(body: child)));
      await tester.pump();
    }

    testWidgets('显示传入的头像', (tester) async {
      final runtime = runtimeFor(<ChatMessage>[]);
      await pump(
        tester,
        MessageBubble(
          message: msg(),
          runtime: runtime,
          isStreaming: false,
          showName: true,
          avatar: const Text('AVATAR-SLOT'),
        ),
      );
      expect(find.text('AVATAR-SLOT'), findsOneWidget);
    });

    testWidgets('不传头像时不占位、也不报错', (tester) async {
      final runtime = runtimeFor(<ChatMessage>[]);
      await pump(
        tester,
        MessageBubble(
          message: msg(),
          runtime: runtime,
          isStreaming: false,
          showName: true,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('在的，怎么了？'), findsOneWidget);
    });

    testWidgets('每条消息都显示发送时间', (tester) async {
      final runtime = runtimeFor(<ChatMessage>[]);
      final time = formatMessageTime(DateTime.now().millisecondsSinceEpoch);
      await pump(
        tester,
        MessageBubble(
          message: msg(),
          runtime: runtime,
          isStreaming: false,
          // 分组里的第二条：名字可以省，时间不能省
          showName: false,
        ),
      );
      expect(find.text(time), findsOneWidget);
    });

    testWidgets('showName=false 时不显示名字', (tester) async {
      final runtime = runtimeFor(<ChatMessage>[]);
      await pump(
        tester,
        MessageBubble(
          message: msg(),
          runtime: runtime,
          isStreaming: false,
          showName: false,
        ),
      );
      expect(find.text('亚瑟'), findsNothing);
    });

    testWidgets('showName=true 时显示名字', (tester) async {
      final runtime = runtimeFor(<ChatMessage>[]);
      await pump(
        tester,
        MessageBubble(
          message: msg(),
          runtime: runtime,
          isStreaming: false,
          showName: true,
        ),
      );
      expect(find.text('亚瑟'), findsOneWidget);
    });

    testWidgets('文档附件渲染成卡片，正文不铺在气泡里', (tester) async {
      final runtime = runtimeFor(<ChatMessage>[]);
      await pump(
        tester,
        MessageBubble(
          message: msg(
            role: MessageRole.user,
            content: '看看这个',
            name: 'User',
            extra: <String, dynamic>{
              'attachments': <Map<String, dynamic>>[
                const ChatAttachment(
                  kind: AttachmentKind.document,
                  name: '王国设定.txt',
                  size: 2048,
                  text: '王国有七个骑士，他们各自守着一座塔。',
                ).toJson(),
              ],
            },
          ),
          runtime: runtime,
          isStreaming: false,
          showName: true,
        ),
      );
      expect(find.text('王国设定.txt'), findsOneWidget);
      // 正文不能直接铺开：几千字会把整个对话刷得看不见
      expect(find.textContaining('七个骑士'), findsNothing);
      // 卡片上要说明「已经交给模型」，否则用户不知道发没发出去
      expect(find.textContaining('已交给模型'), findsOneWidget);
    });

    testWidgets('图片附件先给加载占位，不会崩', (tester) async {
      final runtime = runtimeFor(<ChatMessage>[]);
      await pump(
        tester,
        MessageBubble(
          message: msg(
            role: MessageRole.user,
            content: '这张图是什么',
            name: 'User',
            extra: <String, dynamic>{
              'attachments': <Map<String, dynamic>>[
                const ChatAttachment(
                  kind: AttachmentKind.image,
                  name: 'a.png',
                  path: 'attachments/nope.png',
                  mimeType: 'image/png',
                ).toJson(),
              ],
            },
          ),
          runtime: runtime,
          isStreaming: false,
          showName: true,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      expect(find.text('这张图是什么'), findsOneWidget);
    });

    testWidgets('纯表情消息不套气泡、不显示空文字', (tester) async {
      final runtime = runtimeFor(<ChatMessage>[]);
      await pump(
        tester,
        MessageBubble(
          message: msg(
            role: MessageRole.user,
            content: '',
            name: 'User',
            extra: <String, dynamic>{
              'attachments': <Map<String, dynamic>>[
                const ChatAttachment(
                  kind: AttachmentKind.sticker,
                  name: '表情',
                  path: 'images/stickers/nope.png',
                ).toJson(),
              ],
            },
          ),
          runtime: runtime,
          isStreaming: false,
          showName: true,
        ),
      );
      expect(tester.takeException(), isNull);
      // 表情本身还在加载，但界面上不该出现「空消息」的痕迹
      expect(find.byType(SelectableText), findsNothing);
    });
  });

  group('SummaryMessageCard 压缩摘要', () {
    late Directory tempDir;
    late AppState appState;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('soulforge_summary_');
      appState = await buildAppState(tempDir.path);
    });

    tearDown(() async {
      try {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    ChatRuntime runtime() => ChatRuntime(
          appState: appState,
          chat: ChatSession(id: 'chat1', characterId: 'c1', characterName: '亚瑟'),
        );

    ChatMessage summary({int count = 12}) => ChatMessage(
          id: 'summary_1',
          role: MessageRole.system,
          content: '【前情摘要】\n两人在雨夜的酒馆相遇，约好第二天再见。',
          sendDate: DateTime.now().millisecondsSinceEpoch,
          extra: <String, dynamic>{
            'kind': 'summary',
            'compressedCount': count,
            'compressedIds': <String>['m1', 'm2'],
          },
        );

    Future<void> pump(WidgetTester tester, Widget child) async {
      useScreenSize(tester, const Size(360, 780));
      await tester.pumpWidget(wrapApp(Scaffold(body: child)));
      await tester.pump();
    }

    testWidgets('摘要用卡片渲染，不是分割线', (tester) async {
      await pump(
        tester,
        MessageBubble(
          message: summary(),
          runtime: runtime(),
          isStreaming: false,
          showName: false,
        ),
      );
      expect(find.text('前情摘要'), findsOneWidget);
      expect(find.text('已折叠 12 条消息'), findsOneWidget);
      // 系统消息原本会渲染成左右两条 Divider，摘要绝不能这样
      expect(find.byType(Divider), findsNothing);
    });

    testWidgets('摘要正文里不重复显示【前情摘要】标题', (tester) async {
      await pump(
        tester,
        MessageBubble(
          message: summary(),
          runtime: runtime(),
          isStreaming: false,
          showName: false,
        ),
      );
      expect(find.textContaining('两人在雨夜的酒馆相遇'), findsOneWidget);
      expect(find.textContaining('【前情摘要】'), findsNothing);
    });

    testWidgets('点「撤销」会回调', (tester) async {
      var undone = 0;
      await pump(
        tester,
        MessageBubble(
          message: summary(),
          runtime: runtime(),
          isStreaming: false,
          showName: false,
          onUndoCompress: () => undone++,
        ),
      );
      await tester.tap(find.text('撤销'));
      await tester.pump();
      expect(undone, 1);
    });

    testWidgets('没有回调时不显示撤销按钮', (tester) async {
      await pump(
        tester,
        MessageBubble(
          message: summary(),
          runtime: runtime(),
          isStreaming: false,
          showName: false,
        ),
      );
      expect(find.text('撤销'), findsNothing);
    });

    testWidgets('普通系统消息仍然是分割线', (tester) async {
      await pump(
        tester,
        MessageBubble(
          message: ChatMessage(
            id: 'sys1',
            role: MessageRole.system,
            content: '旁白：天亮了',
          ),
          runtime: runtime(),
          isStreaming: false,
          showName: false,
        ),
      );
      expect(find.byType(Divider), findsNWidgets(2));
      expect(find.text('旁白：天亮了'), findsOneWidget);
    });
  });
}
