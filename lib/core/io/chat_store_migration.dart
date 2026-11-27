import 'dart:convert';

import 'app_paths.dart';
import 'chat_store.dart';
import 'chat_store_json.dart';

/// 把老的 JSON 聊天数据一次性搬进新存储（SQLite / IndexedDB）。
///
/// 设计要点：
/// - **不删原文件**。迁移是单向的，但用户可能想回退到旧版本，或者只是想手工
///   看看原始 JSON，所以原数据原样保留，只写一个标记文件表示「搬过了」。
/// - **保留 updatedAt**。`save(touch: false)`，否则所有历史对话的排序时间都会
///   变成启动那一刻。
/// - **幂等**。标记文件存在、或目标库已有数据，都直接跳过。
///
/// 返回迁移了多少条对话（0 表示跳过）。
Future<int> migrateLegacyChats(AppPaths paths, ChatStore target) async {
  if (await JsonStore.exists(paths.chatMigrationMarker)) return 0;

  final existing = await target.listAll();
  if (existing.isNotEmpty) {
    // 目标库已经有数据了，说明不是第一次启动，只是标记文件丢了。
    await _writeMarker(paths, 0);
    return 0;
  }

  final legacy = JsonChatStore(paths);
  final sessions = await legacy.listAll();
  for (final chat in sessions) {
    await target.save(chat, touch: false);
  }

  await _writeMarker(paths, sessions.length);
  return sessions.length;
}

Future<void> _writeMarker(AppPaths paths, int count) async {
  await JsonStore.writeString(
    paths.chatMigrationMarker,
    jsonEncode(<String, dynamic>{
      'at': DateTime.now().millisecondsSinceEpoch,
      'count': count,
    }),
  );
}
