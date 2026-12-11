import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/models/message_split.dart';
import 'package:soulforge/core/prompt/chat_mode.dart';

void main() {
  group('splitChatParts', () {
    test('没有分隔符就是一条', () {
      expect(splitChatParts('你终于来了。'), <String>['你终于来了。']);
    });

    test('按分隔符拆成多条，并去掉首尾空白', () {
      final parts = splitChatParts('在的<|split|> 刚睡醒 <|split|>怎么了');
      expect(parts, <String>['在的', '刚睡醒', '怎么了']);
    });

    test('模型写成 <| split |> / 大写也能认', () {
      expect(splitChatParts('一<| split |>二'), <String>['一', '二']);
      expect(splitChatParts('一<|SPLIT|>二'), <String>['一', '二']);
    });

    test('连续分隔符不产生空气泡', () {
      expect(splitChatParts('一<|split|><|split|>二'), <String>['一', '二']);
      expect(splitChatParts('<|split|>一'), <String>['一']);
      expect(splitChatParts('一<|split|>'), <String>['一']);
    });

    test('空文本返回空列表', () {
      expect(splitChatParts(''), isEmpty);
      expect(splitChatParts('   \n '), isEmpty);
      expect(splitChatParts('<|split|>'), isEmpty);
    });

    test('超过上限时合并到最后一條，不丢内容', () {
      final raw = List<String>.generate(9, (i) => '第$i句').join('<|split|>');
      final parts = splitChatParts(raw, maxParts: 4);
      expect(parts.length, 4);
      // 后六句必须都在最后一条里
      expect(parts.last, contains('第4句'));
      expect(parts.last, contains('第8句'));
    });

    test('CRLF 不会留在正文里', () {
      final parts = splitChatParts('一\r\n<|split|>\r\n二');
      expect(parts, <String>['一', '二']);
    });

    test('hasChatSplitMark 只认真正的标记', () {
      expect(hasChatSplitMark('一<|split|>二'), isTrue);
      expect(hasChatSplitMark('一<| split |>二'), isTrue);
      expect(hasChatSplitMark('普通的一句话'), isFalse);
      // 竖线本身不是标记，别误拆用户正文
      expect(hasChatSplitMark('a ||| b'), isFalse);
    });
  });

  group('聊天模式提示词', () {
    test('指令里带上了分隔符，模型才知道怎么分条', () {
      expect(kChatModeInstruction, contains(kChatSplitToken));
      expect(kChatModeInstruction, contains('1~3 条'));
    });

    test('续写提醒也带分隔符', () {
      final text = chatModeInstructionFor(isChat: true, continueMode: true);
      expect(text, contains(kChatModeContinueNudge));
      expect(text, contains(kChatSplitToken));
    });

    test('对话模式不注入任何指令', () {
      expect(chatModeInstructionFor(isChat: false), isEmpty);
    });
  });
}
