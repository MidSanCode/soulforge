import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/io/png_card_codec.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/chat.dart';
import 'package:soulforge/core/models/preset.dart';
import 'package:soulforge/core/models/world_info.dart';
import 'package:soulforge/core/prompt/macro_engine.dart';
import 'package:soulforge/core/prompt/prompt_builder.dart';
import 'package:soulforge/core/prompt/tokenizer.dart';
import 'package:soulforge/core/prompt/world_info_scanner.dart';

void main() {
  group('CharacterCard', () {
    test('解析 V2 卡片', () {
      final json = <String, dynamic>{
        'spec': 'chara_card_v2',
        'spec_version': '2.0',
        'data': <String, dynamic>{
          'name': '艾莉娅',
          'description': '一位精灵游侠',
          'personality': '冷静',
          'scenario': '森林',
          'first_mes': '你好，旅行者。',
          'mes_example': '<START>\n{{user}}: 你好',
          'alternate_greetings': <String>['第二段开场', '第三段'],
          'tags': <String>['fantasy', 'elf'],
          'character_book': <String, dynamic>{
            'name': '精灵传说',
            'entries': <dynamic>[
              <String, dynamic>{
                'keys': <String>['精灵'],
                'content': '精灵是古老的种族。',
                'comment': '精灵设定',
              },
            ],
          },
        },
      };

      final card = CharacterCard.fromJson(json, id: 'test');
      expect(card.name, '艾莉娅');
      expect(card.firstMessage, '你好，旅行者。');
      expect(card.alternateGreetings.length, 2);
      expect(card.allGreetings.length, 3);
      expect(card.tags, contains('elf'));
      expect(card.characterBook, isNotNull);
      expect(card.characterBook!.entries.length, 1);
    });

    test('解析 V1 扁平卡片', () {
      final card = CharacterCard.fromJson(<String, dynamic>{
        'name': 'OldCard',
        'description': 'desc',
        'first_mes': 'hi',
      });
      expect(card.name, 'OldCard');
      expect(card.specVersion, '2.0');
    });

    test('导出再导入保持一致', () {
      final original = CharacterCard(
        id: 'x',
        name: 'Test',
        description: 'D',
        personality: 'P',
        scenario: 'S',
        firstMessage: 'F',
        alternateGreetings: <String>['A1'],
        tags: <String>['t1'],
      );
      final json = original.toV2Json();
      final restored = CharacterCard.fromJson(json);
      expect(restored.name, original.name);
      expect(restored.alternateGreetings, original.alternateGreetings);
      expect(restored.tags, original.tags);
    });
  });

  group('PngCardCodec', () {
    test('占位 PNG 是有效 PNG 且能写入读回卡片', () {
      final card = CharacterCard(
        id: 'png_test',
        name: 'PNG角色',
        description: '通过 PNG 传输',
        firstMessage: '你好',
      );

      final png = PngCardCodec.placeholderPng(size: 64);
      expect(PngCardCodec.isPng(png), isTrue);

      final encoded = PngCardCodec.encode(png, card);
      expect(PngCardCodec.isPng(encoded), isTrue);

      final chunks = PngCardCodec.readTextChunks(encoded);
      expect(chunks.containsKey('chara'), isTrue);

      final decoded = PngCardCodec.decode(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.name, 'PNG角色');
      expect(decoded.description, '通过 PNG 传输');
      expect(decoded.firstMessage, '你好');
    });

    test('重复写入不会累积旧块', () {
      var png = PngCardCodec.placeholderPng(size: 32);
      for (var i = 0; i < 3; i++) {
        png = PngCardCodec.encode(
          png,
          CharacterCard(id: 'c', name: 'v$i'),
        );
      }
      final chunks = PngCardCodec.readTextChunks(png);
      expect(chunks['chara'], isNotNull);
      final decoded = PngCardCodec.decode(png);
      expect(decoded!.name, 'v2');
    });

    test('base64 编码的 chara 块能正确解码', () {
      final png = PngCardCodec.placeholderPng(size: 32);
      final cardJson = jsonEncode(<String, dynamic>{
        'spec': 'chara_card_v2',
        'data': <String, dynamic>{'name': 'Base64Card', 'first_mes': 'hello'},
      });
      final payload = base64.encode(utf8.encode(cardJson));
      final encoded = PngCardCodec.encode(
        png,
        CharacterCard(id: 'tmp', name: 'ignored'),
        overwriteJson: cardJson,
      );
      expect(PngCardCodec.readTextChunks(encoded)['chara'], payload);
      final decoded = PngCardCodec.decode(encoded);
      expect(decoded!.name, 'Base64Card');
    });
  });

  group('WorldInfoScanner', () {
    WorldInfoEntry entry(String id, List<String> keys, String content,
        {int order = 100, bool constant = false}) {
      return WorldInfoEntry(
        id: id,
        comment: id,
        keys: keys,
        content: content,
        order: order,
        constant: constant,
      );
    }

    test('关键词命中激活条目', () {
      final book = WorldInfoBook(
        id: 'b1',
        name: '测试',
        entries: <WorldInfoEntry>[
          entry('e1', <String>['魔法'], '魔法是存在的。'),
          entry('e2', <String>['剑'], '剑是武器。'),
        ],
      );

      final scanner = WorldInfoScanner();
      final chat = <ChatMessage>[
        ChatMessage(id: '1', role: MessageRole.user, content: '我想学魔法'),
      ];

      final result = scanner.scan(books: <WorldInfoBook>[book], chat: chat, scanDepth: 4);
      expect(result.length, 1);
      expect(result.first.entry.id, 'e1');
    });

    test('常驻条目总是激活', () {
      final book = WorldInfoBook(
        id: 'b1',
        name: '测试',
        entries: <WorldInfoEntry>[
          entry('e1', <String>[], '总是出现。', constant: true),
        ],
      );
      final scanner = WorldInfoScanner();
      final result = scanner.scan(books: <WorldInfoBook>[book], chat: <ChatMessage>[], scanDepth: 4);
      expect(result.length, 1);
      expect(result.first.isConstant, isTrue);
    });

    test('order 大的排在前面', () {
      final book = WorldInfoBook(
        id: 'b1',
        name: '测试',
        entries: <WorldInfoEntry>[
          entry('low', <String>['关键词'], '低优先级', order: 10),
          entry('high', <String>['关键词'], '高优先级', order: 900),
        ],
      );
      final scanner = WorldInfoScanner();
      final chat = <ChatMessage>[
        ChatMessage(id: '1', role: MessageRole.user, content: '关键词出现了'),
      ];
      final result = scanner.scan(books: <WorldInfoBook>[book], chat: chat, scanDepth: 4);
      expect(result.first.entry.id, 'high');
    });

    test('token 预算限制注入量', () {
      final book = WorldInfoBook(
        id: 'b1',
        name: '测试',
        entries: <WorldInfoEntry>[
          entry('big', <String>['关键词'], 'x' * 5000),
          entry('small', <String>['关键词'], '短内容'),
        ],
      );
      final scanner = WorldInfoScanner();
      final chat = <ChatMessage>[
        ChatMessage(id: '1', role: MessageRole.user, content: '关键词'),
      ];
      final result = scanner.scan(
        books: <WorldInfoBook>[book],
        chat: chat,
        scanDepth: 4,
        tokenBudget: 100,
      );
      expect(result.length, 1);
      expect(result.first.entry.id, 'small');
    });

    test('ST 扁平世界书格式解析', () {
      final json = <String, dynamic>{
        '0': <String, dynamic>{
          'uid': 0,
          'key': <String>['龙'],
          'content': '龙是古老的生物。',
          'comment': '龙',
        },
        '1': <String, dynamic>{
          'uid': 1,
          'key': <String>['骑士'],
          'content': '骑士守护王国。',
        },
      };
      final book = WorldInfoBook.fromJson(json, name: 'ST世界书');
      expect(book.entries.length, 2);
      expect(book.entries.first.keys, contains('龙'));
    });
  });

  group('MacroEngine', () {
    final engine = MacroEngine();
    final ctx = MacroContext(
      userName: '小明',
      charName: '艾莉娅',
      charDescription: '精灵游侠',
      scenario: '森林',
      variables: <String, String>{'hp': '100'},
    );

    test('替换基础宏', () {
      expect(engine.expand('{{user}} 遇见了 {{char}}', ctx), '小明 遇见了 艾莉娅');
      expect(engine.expand('{{description}}', ctx), '精灵游侠');
    });

    test('未知宏保持原样', () {
      expect(engine.expand('{{unknown_macro}}', ctx), '{{unknown_macro}}');
    });

    test('random 从候选里取值', () {
      final result = engine.expand('{{random::a,b,c}}', ctx);
      expect(<String>['a', 'b', 'c'], contains(result));
    });

    test('roll 掷骰返回数字', () {
      final result = engine.expand('{{roll:1d6}}', ctx);
      final value = int.parse(result);
      expect(value, inInclusiveRange(1, 6));
    });

    test('getvar 读取变量', () {
      expect(engine.expand('HP: {{getvar::hp}}', ctx), 'HP: 100');
    });

    test('setvar 写入变量', () {
      engine.expand('{{setvar::mp::50}}', ctx);
      expect(ctx.variables['mp'], '50');
      expect(engine.pendingVariables['mp'], '50');
    });

    test('注释被移除', () {
      expect(engine.expand('前{{// 注释}}后', ctx), '前后');
    });

    test('嵌套宏展开', () {
      final result = engine.expand('{{getvar::name_{{user}}}}', ctx);
      // 内层先展开成 getvar::name_小明，未定义则返回空
      expect(result, isNot(contains('{{')));
    });
  });

  group('Tokenizer', () {
    final tokenizer = Tokenizer();

    test('中文按字计数', () {
      expect(tokenizer.count('你好世界'), 4);
    });

    test('英文按词块计数', () {
      expect(tokenizer.count('hello world'), greaterThan(0));
      expect(tokenizer.count('hello world'), lessThan(10));
    });

    test('空字符串为 0', () {
      expect(tokenizer.count(''), 0);
    });

    test('trimToBudget 保留最新条目', () {
      final items = <String>['a' * 100, 'b' * 100, 'c' * 100];
      final kept = tokenizer.trimToBudget<String>(
        items,
        budget: 60,
        perItem: (s) => tokenizer.count(s),
      );
      expect(kept.length, lessThan(items.length));
      expect(kept.last, 'c' * 100);
    });
  });

  group('PromptBuilder', () {
    test('构建包含角色描述与历史的提示词', () {
      final character = CharacterCard(
        id: 'c1',
        name: '艾莉娅',
        description: '精灵游侠',
        personality: '冷静',
        scenario: '森林',
        firstMessage: '你好',
      );
      final preset = buildDefaultPreset();
      final chat = ChatSession(
        id: 'chat1',
        characterId: 'c1',
        characterName: '艾莉娅',
        messages: <ChatMessage>[
          ChatMessage(id: '1', role: MessageRole.assistant, content: '你好', name: '艾莉娅'),
          ChatMessage(id: '2', role: MessageRole.user, content: '你好啊', name: 'User'),
        ],
      );

      final builder = PromptBuilder();
      final built = builder.build(
        character: character,
        preset: preset,
        chat: chat,
        userName: 'User',
      );

      expect(built.messages, isNotEmpty);
      final allText = built.messages.map((m) => m.content).join('\n');
      expect(allText, contains('精灵游侠'));
      expect(allText, contains('你好啊'));
      expect(allText, isNot(contains('{{char}}')));
      expect(built.totalTokens, greaterThan(0));
    });

    test('世界书条目被注入提示词', () {
      final character = CharacterCard(id: 'c1', name: '艾莉娅', description: 'desc');
      final preset = buildDefaultPreset();
      final book = WorldInfoBook(
        id: 'w1',
        name: '传说',
        entries: <WorldInfoEntry>[
          WorldInfoEntry(
            id: 'e1',
            keys: <String>['魔法'],
            content: '魔法源自星辰。',
            position: WorldInfoPosition.beforeChar,
          ),
        ],
      );
      final chat = ChatSession(
        id: 'chat1',
        characterId: 'c1',
        messages: <ChatMessage>[
          ChatMessage(id: '1', role: MessageRole.user, content: '教我魔法'),
        ],
      );

      final built = PromptBuilder().build(
        character: character,
        preset: preset,
        chat: chat,
        worldBooks: <WorldInfoBook>[book],
      );

      expect(built.activations.length, 1);
      final allText = built.messages.map((m) => m.content).join('\n');
      expect(allText, contains('魔法源自星辰'));
    });

    test('超长历史被裁剪', () {
      final character = CharacterCard(id: 'c1', name: 'A', description: 'd');
      final preset = buildDefaultPreset();
      preset.maxContextTokens = 1200;
      preset.maxResponseTokens = 200;

      final messages = <ChatMessage>[];
      for (var i = 0; i < 100; i++) {
        messages.add(ChatMessage(
          id: '$i',
          role: i.isEven ? MessageRole.user : MessageRole.assistant,
          content: '这是一条比较长的测试消息，用来填充上下文窗口。' * 3,
        ));
      }
      final chat = ChatSession(id: 'c', characterId: 'c1', messages: messages);

      final built = PromptBuilder().build(
        character: character,
        preset: preset,
        chat: chat,
        maxContextTokens: 1200,
      );

      expect(built.trimmedMessages, greaterThan(0));
      expect(built.messages.length, lessThan(100));
    });
  });

  group('ChatSession', () {
    test('JSONL 往返', () {
      final chat = ChatSession(
        id: 'c1',
        characterId: 'char1',
        messages: <ChatMessage>[
          ChatMessage(id: '1', role: MessageRole.user, content: 'hi', name: 'User'),
          ChatMessage(id: '2', role: MessageRole.assistant, content: 'hello', name: 'AI'),
        ],
      );
      final jsonl = chat.toStJsonl();
      expect(jsonl.trim().split('\n').length, 2);

      final restored = ChatSession.fromStJsonl(
        jsonl,
        id: 'c1',
        characterId: 'char1',
      );
      expect(restored.messages.length, 2);
      expect(restored.messages.first.content, 'hi');
      expect(restored.messages[1].role, MessageRole.assistant);
    });

    test('分叉保留前缀消息', () {
      final chat = ChatSession(
        id: 'c1',
        characterId: 'char1',
        messages: List<ChatMessage>.generate(
          5,
          (i) => ChatMessage(id: '$i', role: MessageRole.user, content: 'm$i'),
        ),
      );
      final branch = chat.fork('c2', upToIndex: 2);
      expect(branch.messages.length, 3);
      expect(branch.id, 'c2');
      expect(branch.messages.last.content, 'm2');
    });

    test('swipe 切换', () {
      final msg = ChatMessage(
        id: '1',
        role: MessageRole.assistant,
        content: 'a',
        swipes: <String>['a', 'b', 'c'],
      );
      expect(msg.nextSwipe(), isTrue);
      expect(msg.content, 'b');
      expect(msg.swipeIndex, 1);
      expect(msg.prevSwipe(), isTrue);
      expect(msg.content, 'a');
    });
  });

  group('Preset', () {
    test('默认预设包含必要提示词段', () {
      final preset = buildDefaultPreset();
      final ids = preset.prompts.map((p) => p.id).toList();
      expect(ids, contains(PromptIds.main));
      expect(ids, contains(PromptIds.charDescription));
      expect(ids, contains(PromptIds.chatHistory));
      expect(ids, contains(PromptIds.jailbreak));
    });

    test('序列化往返', () {
      final preset = buildDefaultPreset(id: 'p1');
      preset.maxContextTokens = 4096;
      preset.samplers.temperature = 0.65;
      final json = jsonDecode(preset.toJsonString()) as Map<String, dynamic>;
      final restored = Preset.fromJson(json);
      expect(restored.maxContextTokens, 4096);
      expect(restored.samplers.temperature, closeTo(0.65, 0.001));
      expect(restored.prompts.length, preset.prompts.length);
    });
  });
}
