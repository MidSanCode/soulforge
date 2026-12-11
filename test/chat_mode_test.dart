import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/models/chat.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/preset.dart';
import 'package:soulforge/core/models/world_info.dart';
import 'package:soulforge/core/prompt/chat_mode.dart';
import 'package:soulforge/core/prompt/prompt_builder.dart';

ChatSession _chat({Map<String, dynamic>? metadata}) => ChatSession(
      id: 'chat1',
      characterId: 'c1',
      characterName: '亚瑟',
      metadata: metadata,
      messages: <ChatMessage>[
        ChatMessage(id: 'm1', role: MessageRole.user, content: '在吗'),
        ChatMessage(id: 'm2', role: MessageRole.assistant, content: '在。'),
        ChatMessage(id: 'm3', role: MessageRole.user, content: '今天做什么'),
      ],
    );

void main() {
  group('ChatMode 数据模型', () {
    test('默认是对话模式', () {
      final chat = _chat();
      expect(chat.mode, ChatMode.roleplay);
      expect(chat.isChatMode, isFalse);
      expect(chat.metadata.containsKey('mode'), isFalse);
    });

    test('切到聊天模式写进 metadata，切回来把键删掉', () {
      final chat = _chat();
      chat.mode = ChatMode.chat;
      expect(chat.metadata['mode'], 'chat');
      expect(chat.isChatMode, isTrue);

      chat.mode = ChatMode.roleplay;
      // 不留残留键：metadata 会原样落进 JSON，留着 'roleplay' 只是噪音
      expect(chat.metadata.containsKey('mode'), isFalse);
    });

    test('metadata 里是垃圾值时回落到对话模式', () {
      expect(ChatModeInfo.parse('chat'), ChatMode.chat);
      expect(ChatModeInfo.parse('CHAT'), ChatMode.roleplay);
      expect(ChatModeInfo.parse('nonsense'), ChatMode.roleplay);
      expect(ChatModeInfo.parse(null), ChatMode.roleplay);
      expect(ChatModeInfo.parse(''), ChatMode.roleplay);
    });

    test('label / hint 是中文且两种模式不同', () {
      expect(ChatMode.roleplay.label, '对话模式');
      expect(ChatMode.chat.label, '聊天模式');
      expect(ChatMode.chat.hint, isNot(ChatMode.roleplay.hint));
      expect(ChatMode.chat.isChat, isTrue);
      expect(ChatMode.roleplay.isChat, isFalse);
    });
  });

  group('聊天模式提示词', () {
    test('对话模式不注入任何东西', () {
      expect(chatModeInstructionFor(isChat: false), isEmpty);
      expect(chatModeInstructionFor(isChat: false, continueMode: true), isEmpty);
    });

    test('聊天模式包含硬性字数限制', () {
      final text = chatModeInstructionFor(isChat: true);
      expect(text, contains('聊天模式'));
      expect(text, contains('40 个字'));
      expect(text, contains('不写动作'));
    });

    test('续写时追加「别变长」提醒', () {
      final plain = chatModeInstructionFor(isChat: true);
      final cont = chatModeInstructionFor(isChat: true, continueMode: true);
      expect(cont.length, greaterThan(plain.length));
      expect(cont, contains(kChatModeContinueNudge));
    });

    test('有工具时追加例外条款，没工具时一个字不提', () {
      final plain = chatModeInstructionFor(isChat: true);
      final withTools = chatModeInstructionFor(isChat: true, hasTools: true);

      // 没装插件却提「工具块」，模型会开始瞎写 <tool> 标签
      expect(plain, isNot(contains('工具块')));
      expect(withTools, contains(kChatModeToolClause));
      // 必须明确豁免字数限制，否则模型宁可编答案也不敢写块
      expect(withTools, contains('不计入 40 字'));
    });

    test('续写 + 有工具时两条附加都在', () {
      final text = chatModeInstructionFor(
        isChat: true,
        continueMode: true,
        hasTools: true,
      );
      expect(text, contains(kChatModeContinueNudge));
      expect(text, contains(kChatModeToolClause));
    });
  });

  group('PromptBuilder 注入位置', () {
    final character = CharacterCard(
      id: 'c1',
      name: '亚瑟',
      description: '一个骑士',
      firstMessage: '你好。',
    );
    final preset = Preset(id: 'p1', name: '默认');

    BuiltPrompt build({required bool isChat, bool continueMode = false}) {
      return PromptBuilder().build(
        character: character,
        preset: preset,
        chat: _chat(),
        persona: null,
        worldBooks: const <WorldInfoBook>[],
        userName: '我',
        continueMode: continueMode,
        modeInstruction: chatModeInstructionFor(
          isChat: isChat,
          continueMode: continueMode,
        ),
      );
    }

    test('对话模式下提示词里没有聊天模式指令', () {
      final built = build(isChat: false);
      expect(
        built.messages.any((m) => m.content.contains('【聊天模式】')),
        isFalse,
      );
    });

    test('聊天模式下指令出现在历史消息之前', () {
      final built = build(isChat: true);
      final index = built.messages.indexWhere(
        (m) => m.content.contains('【聊天模式】'),
      );
      expect(index, greaterThanOrEqualTo(0));

      // 关键：不能排在历史后面。模型对「最后一条」最敏感，把风格指令
      // 放在历史之后就变成「补充说明」，效果会明显变差。
      final historyStart = built.messages.indexWhere(
        (m) => m.role == 'user' && m.content.contains('在吗'),
      );
      expect(historyStart, greaterThan(index));
    });

    test('宏会被展开', () {
      final built = build(isChat: true);
      final msg = built.messages.firstWhere(
        (m) => m.content.contains('【聊天模式】'),
      );
      expect(msg.content, isNot(contains('{{user}}')));
      expect(msg.content, contains('我'));
    });
  });
}
