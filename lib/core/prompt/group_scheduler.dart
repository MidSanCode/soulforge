import 'dart:math';

import '../models/chat.dart';

/// 群聊发言调度器。
///
/// 对齐 SillyTavern 的 group activation 语义：
/// - `natural`：由模型决定谁说话（通过提示词要求以某个名字开头）
/// - `list`：按成员顺序轮流
/// - `manual`：用户手动指定
/// - `pooled`：从成员中随机抽取
class GroupTurnScheduler {
  GroupTurnScheduler({
    required this.members,
    required this.strategy,
    this.allowSelfResponse = false,
  });

  /// 群成员名字（按顺序）。
  final List<String> members;
  final String strategy;
  final bool allowSelfResponse;

  /// 已发言次数（用于 list 策略的轮转）。
  final Map<String, int> _speakCount = <String, int>{};

  /// 决定下一位发言者。
  ///
  /// [lastSpeaker] 是上一条消息的发言者名字，[explicit] 是用户手动指定的名字。
  String? nextSpeaker({String? lastSpeaker, String? explicit}) {
    if (members.isEmpty) return null;

    switch (strategy) {
      case 'manual':
        if (explicit != null && members.contains(explicit)) return explicit;
        return members.first;

      case 'list':
        // 找发言次数最少的下一位（并列时按成员顺序）
        var best = members.first;
        var bestCount = _speakCount[best] ?? 0;
        for (final m in members) {
          final count = _speakCount[m] ?? 0;
          if (count < bestCount) {
            best = m;
            bestCount = count;
          }
        }
        // 避免连续同一人（除非只有一个人）
        if (best == lastSpeaker && members.length > 1) {
          final index = members.indexOf(best);
          best = members[(index + 1) % members.length];
        }
        return best;

      case 'pooled':
        final pool = members.where((m) => allowSelfResponse || m != lastSpeaker).toList();
        if (pool.isEmpty) return members.first;
        return pool[Random().nextInt(pool.length)];

      case 'natural':
      default:
        // 自然模式由模型输出决定，这里给一个默认候选
        final pool = members.where((m) => allowSelfResponse || m != lastSpeaker).toList();
        if (pool.isEmpty) return members.first;
        return pool.first;
    }
  }

  /// 记录某人发言。
  void recordSpeaker(String name) {
    _speakCount[name] = (_speakCount[name] ?? 0) + 1;
  }

  /// 从模型输出中解析出实际发言者。
  ///
  /// 自然模式下模型被要求以 `Name:` 开头，这里做前缀匹配。
  String? parseSpeakerFromResponse(String response, {String? fallback}) {
    final trimmed = response.trimLeft();
    // 按名字长度降序，避免短名字误匹配长名字的前缀
    final sorted = List<String>.from(members)
      ..sort((a, b) => b.length.compareTo(a.length));

    for (final name in sorted) {
      for (final sep in <String>[': ', '：', ':', ' ：']) {
        final prefix = '$name$sep';
        if (trimmed.toLowerCase().startsWith(prefix.toLowerCase())) {
          return name;
        }
      }
    }

    // 也支持 markdown 加粗的名字前缀，如 **Name**: 
    final boldMatch = RegExp(r'^\*\*(.+?)\*\*\s*[:：]').firstMatch(trimmed);
    if (boldMatch != null) {
      final candidate = boldMatch.group(1)!.trim();
      for (final name in members) {
        if (name.toLowerCase() == candidate.toLowerCase()) return name;
      }
    }

    return fallback;
  }

  /// 去掉回复开头的说话者前缀。
  String stripSpeakerPrefix(String response, String speaker) {
    var result = response.trimLeft();
    for (final sep in <String>[': ', '：', ':', ' ：']) {
      final prefix = '$speaker$sep';
      if (result.toLowerCase().startsWith(prefix.toLowerCase())) {
        result = result.substring(prefix.length);
        break;
      }
    }
    final boldPrefix = RegExp('^\\*\\*${RegExp.escape(speaker)}\\*\\*\\s*[:：]\\s*');
    result = result.replaceFirst(boldPrefix, '');
    return result.trimLeft();
  }

  /// 生成群聊提示词片段（告诉模型当前有哪些成员、应该谁说话）。
  String buildGroupNudge({
    required String userName,
    String? nextSpeaker,
    String? lastSpeaker,
  }) {
    final others = members.where((m) => m != lastSpeaker).toList();
    final buffer = StringBuffer();

    if (nextSpeaker != null) {
      buffer.writeln('现在由 $nextSpeaker 发言。请以 "$nextSpeaker: " 开头写出 $nextSpeaker 的回应。');
    } else {
      buffer.writeln('群聊成员：${members.join('、')}。');
      if (others.isNotEmpty) {
        buffer.writeln('接下来应由 ${others.first} 或群内其他角色回应。');
      }
      buffer.writeln('每次只写一个角色的回应，以 "角色名: " 开头。');
    }
    buffer.writeln('不要替 $userName 说话，也不要同时写出多个角色的台词。');
    return buffer.toString();
  }

  /// 发言统计（用于调试与界面展示）。
  Map<String, int> get statistics => Map<String, int>.unmodifiable(_speakCount);
}

/// 从群聊对话元数据中还原调度器。
GroupTurnScheduler? schedulerFor(ChatSession chat, List<String> memberNames) {
  if (chat.groupId == null) return null;
  final strategy = (chat.metadata['activationStrategy'] ?? 'natural').toString();
  final allowSelf = chat.metadata['allowSelfResponse'] == true;
  return GroupTurnScheduler(
    members: memberNames,
    strategy: strategy,
    allowSelfResponse: allowSelf,
  );
}
