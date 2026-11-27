// 诊断脚本：验证「文件数据库 + WAL + 增量写」在本机真的能跑。
//
// 跑法：dart run tool/probe_sqlite.dart
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> main() async {
  sqfliteFfiInit();
  final factory = databaseFactoryFfi;

  final dir = await Directory.systemTemp.createTemp('soulforge_probe_');
  final path = '${dir.path}/probe.db';
  print('db path: $path');

  final db = await factory.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 1,
      onConfigure: (db) async {
        await db.rawQuery('PRAGMA journal_mode = WAL');
        await db.rawQuery('PRAGMA synchronous = NORMAL');
      },
      onCreate: (db, v) async {
        await db.execute('''
          CREATE TABLE messages (
            chat_id TEXT NOT NULL,
            id TEXT NOT NULL,
            seq INTEGER NOT NULL,
            content TEXT NOT NULL DEFAULT '',
            PRIMARY KEY (chat_id, id)
          )
        ''');
        await db.execute('CREATE INDEX idx ON messages(chat_id, seq)');
      },
    ),
  );

  final version = await db.rawQuery('select sqlite_version() as v');
  print('sqlite version: ${version.first['v']}');

  final mode = await db.rawQuery('PRAGMA journal_mode');
  print('journal_mode: ${mode.first.values.first}');

  // 5000 条消息，模拟长对话首次落盘
  final sw = Stopwatch()..start();
  await db.transaction((txn) async {
    final batch = txn.batch();
    for (var i = 0; i < 5000; i++) {
      batch.insert('messages', {
        'chat_id': 'c1',
        'id': 'm$i',
        'seq': i,
        'content': '这是一条测试消息，用来撑大对话体积。' * 3,
      });
    }
    await batch.commit(noResult: true);
  });
  print('首次写入 5000 条: ${sw.elapsedMilliseconds}ms');

  // 只追加 1 条
  sw.reset();
  await db.insert('messages', {
    'chat_id': 'c1',
    'id': 'm5000',
    'seq': 5000,
    'content': '追加的一条',
  });
  print('追加 1 条: ${sw.elapsedMilliseconds}ms');

  sw.reset();
  final rows = await db.query('messages', where: 'chat_id = ?', whereArgs: ['c1']);
  print('读回 ${rows.length} 条: ${sw.elapsedMilliseconds}ms');

  final size = File(path).lengthSync();
  print('db 文件大小: ${(size / 1024).toStringAsFixed(1)}KB');

  await db.close();
  await dir.delete(recursive: true);
  print('PROBE OK');
  exit(0);
}
