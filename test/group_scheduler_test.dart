import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/prompt/group_scheduler.dart';

void main() {
  group('GroupTurnScheduler', () {
    test('list 策略轮流发言', () {
      final scheduler = GroupTurnScheduler(
        members: <String>['Alice', 'Bob', 'Carol'],
        strategy: 'list',
      );
      final order = <String>[];
      String? last;
      for (var i = 0; i < 6; i++) {
        final next = scheduler.nextSpeaker(lastSpeaker: last);
        expect(next, isNotNull);
        scheduler.recordSpeaker(next!);
        order.add(next);
        last = next;
      }
      // 六轮下来每人两次
      expect(order.where((e) => e == 'Alice').length, 2);
      expect(order.where((e) => e == 'Bob').length, 2);
      expect(order.where((e) => e == 'Carol').length, 2);
      // 不应连续同一人
      for (var i = 1; i < order.length; i++) {
        expect(order[i], isNot(order[i - 1]));
      }
    });

    test('pooled 策略不连续同一人（除非单人）', () {
      final scheduler = GroupTurnScheduler(
        members: <String>['A', 'B', 'C'],
        strategy: 'pooled',
      );
      for (var i = 0; i < 20; i++) {
        final next = scheduler.nextSpeaker(lastSpeaker: 'A');
        expect(next, isNot('A'));
      }
    });

    test('allowSelfResponse 允许同一人连发', () {
      final scheduler = GroupTurnScheduler(
        members: <String>['A', 'B'],
        strategy: 'pooled',
        allowSelfResponse: true,
      );
      final results = <String>{};
      for (var i = 0; i < 50; i++) {
        results.add(scheduler.nextSpeaker(lastSpeaker: 'A')!);
      }
      // 开启后 A 有可能被抽到
      expect(results, contains('B'));
    });

    test('manual 策略使用显式指定', () {
      final scheduler = GroupTurnScheduler(
        members: <String>['A', 'B'],
        strategy: 'manual',
      );
      expect(scheduler.nextSpeaker(explicit: 'B'), 'B');
      expect(scheduler.nextSpeaker(explicit: 'Z'), 'A'); // 非法名字回退到首位
    });

    test('单人成员总是返回自己', () {
      final scheduler = GroupTurnScheduler(members: <String>['Solo'], strategy: 'list');
      expect(scheduler.nextSpeaker(lastSpeaker: 'Solo'), 'Solo');
    });

    test('空成员返回 null', () {
      final scheduler = GroupTurnScheduler(members: <String>[], strategy: 'natural');
      expect(scheduler.nextSpeaker(), isNull);
    });

    test('解析模型输出中的说话者', () {
      final scheduler = GroupTurnScheduler(
        members: <String>['Alice', 'Bob'],
        strategy: 'natural',
      );
      expect(scheduler.parseSpeakerFromResponse('Alice: 你好'), 'Alice');
      expect(scheduler.parseSpeakerFromResponse('Bob：我在这里'), 'Bob');
      expect(scheduler.parseSpeakerFromResponse('**Alice**: 嗯'), 'Alice');
      expect(scheduler.parseSpeakerFromResponse('没有前缀的文本', fallback: 'Alice'), 'Alice');
      // 不是成员的名字不应被误认
      expect(scheduler.parseSpeakerFromResponse('Zoe: hi', fallback: 'Bob'), 'Bob');
    });

    test('去掉说话者前缀', () {
      final scheduler = GroupTurnScheduler(
        members: <String>['Alice'],
        strategy: 'natural',
      );
      expect(scheduler.stripSpeakerPrefix('Alice: 你好', 'Alice'), '你好');
      expect(scheduler.stripSpeakerPrefix('**Alice**: 你好', 'Alice'), '你好');
      expect(scheduler.stripSpeakerPrefix('没有前缀', 'Alice'), '没有前缀');
    });

    test('群聊提示词包含成员与禁止替用户说话', () {
      final scheduler = GroupTurnScheduler(
        members: <String>['Alice', 'Bob'],
        strategy: 'natural',
      );
      final nudge = scheduler.buildGroupNudge(
        userName: '小明',
        nextSpeaker: 'Alice',
        lastSpeaker: 'Bob',
      );
      expect(nudge, contains('Alice'));
      expect(nudge, contains('小明'));
      expect(nudge, contains('不要替'));
    });
  });
}
