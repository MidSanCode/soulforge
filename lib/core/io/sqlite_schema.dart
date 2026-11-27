import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 数据库 schema 版本。
///
/// 升级规则：加字段就 `ALTER TABLE ... ADD COLUMN`（SQLite 支持），
/// 需要重建表时把版本号 +1 并在 [_upgrade] 里写迁移。
const int kSchemaVersion = 1;

/// 建表语句。全部 `IF NOT EXISTS`，所以聊天库和用量库可以各自独立调用，
/// 谁先打开谁建。
const List<String> kSchemaStatements = <String>[
  '''
  CREATE TABLE IF NOT EXISTS chats (
    id TEXT PRIMARY KEY,
    character_id TEXT NOT NULL,
    character_name TEXT NOT NULL DEFAULT '',
    title TEXT NOT NULL DEFAULT '',
    created_at INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL DEFAULT 0,
    persona_id TEXT,
    preset_id TEXT,
    world_ids TEXT NOT NULL DEFAULT '[]',
    group_id TEXT,
    metadata TEXT NOT NULL DEFAULT '{}',
    folder TEXT NOT NULL DEFAULT '',
    message_count INTEGER NOT NULL DEFAULT 0
  )
  ''',
  'CREATE INDEX IF NOT EXISTS idx_chats_char ON chats(character_id, updated_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_chats_updated ON chats(updated_at DESC)',
  '''
  CREATE TABLE IF NOT EXISTS messages (
    chat_id TEXT NOT NULL,
    id TEXT NOT NULL,
    seq INTEGER NOT NULL,
    role TEXT NOT NULL DEFAULT 'assistant',
    content TEXT NOT NULL DEFAULT '',
    swipes TEXT NOT NULL DEFAULT '[]',
    swipe_index INTEGER NOT NULL DEFAULT 0,
    name TEXT NOT NULL DEFAULT '',
    send_date INTEGER NOT NULL DEFAULT 0,
    is_edited INTEGER NOT NULL DEFAULT 0,
    extra TEXT NOT NULL DEFAULT '{}',
    hidden INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (chat_id, id)
  )
  ''',
  'CREATE INDEX IF NOT EXISTS idx_messages_chat_seq ON messages(chat_id, seq)',
  '''
  CREATE TABLE IF NOT EXISTS usage_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts INTEGER NOT NULL,
    day TEXT NOT NULL,
    month TEXT NOT NULL,
    provider TEXT NOT NULL DEFAULT '',
    model TEXT NOT NULL DEFAULT '',
    prompt_tokens INTEGER NOT NULL DEFAULT 0,
    completion_tokens INTEGER NOT NULL DEFAULT 0,
    total_tokens INTEGER NOT NULL DEFAULT 0,
    cost_micros INTEGER NOT NULL DEFAULT 0,
    duration_ms INTEGER NOT NULL DEFAULT 0,
    kind TEXT NOT NULL DEFAULT 'chat',
    ok INTEGER NOT NULL DEFAULT 1
  )
  ''',
  'CREATE INDEX IF NOT EXISTS idx_usage_day ON usage_log(day)',
  'CREATE INDEX IF NOT EXISTS idx_usage_model ON usage_log(model, day)',
  'CREATE INDEX IF NOT EXISTS idx_usage_ts ON usage_log(ts)',
];

/// 打开数据库（带 WAL 等 pragma）。
Future<Database> openSoulForgeDatabase(String path) async {
  return databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: kSchemaVersion,
      onConfigure: (db) async {
        // WAL：读写不互相阻塞，崩溃后恢复更快。写入方只有我们一个进程。
        await db.rawQuery('PRAGMA journal_mode = WAL');
        // NORMAL 在 WAL 下已经足够安全，且比 FULL 快一个数量级。
        await db.rawQuery('PRAGMA synchronous = NORMAL');
        await db.rawQuery('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) => ensureSchema(db),
      onUpgrade: (db, oldVersion, newVersion) => ensureSchema(db),
    ),
  );
}

/// 幂等地建好所有表。
Future<void> ensureSchema(Database db) async {
  for (final sql in kSchemaStatements) {
    await db.execute(sql);
  }
}
