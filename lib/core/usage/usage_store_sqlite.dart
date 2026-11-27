import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../io/app_paths.dart';
import '../io/sqlite_database.dart';
import 'usage_models.dart';
import 'usage_store.dart';

/// 基于 SQLite 的用量统计（桌面 / 移动端）。
///
/// 和聊天记录共用 `soulforge.db`，表是 `usage_log`。
/// 聚合全部交给 SQL 做——用量条数会一直增长，不能全量读进内存。
class SqliteUsageStore extends UsageStore {
  SqliteUsageStore(this.paths);

  final AppPaths paths;

  Database? _db;
  Future<Database>? _opening;

  @override
  String get label => 'SQLite（soulforge.db · usage_log）';

  Future<Database> get _database {
    final existing = _db;
    if (existing != null) return Future<Database>.value(existing);
    return _opening ??= SoulForgeDatabase.forPath(paths.databaseFile).then((db) {
      _db = db;
      return db;
    });
  }

  @override
  Future<void> init() async {
    await _database;
  }

  @override
  Future<void> record(UsageRecord record) async {
    final db = await _database;
    await db.insert('usage_log', <String, Object?>{
      'ts': record.ts,
      'day': record.day,
      'month': record.month,
      'provider': record.provider,
      'model': record.model,
      'prompt_tokens': record.promptTokens,
      'completion_tokens': record.completionTokens,
      'total_tokens': record.totalTokens,
      'cost_micros': record.costMicros,
      'duration_ms': record.durationMs,
      'kind': record.kind,
      'ok': record.ok ? 1 : 0,
    });
  }

  /// 拼 where 条件。三个维度都可能为空，用参数化避免注入。
  ({String where, List<Object?> args}) _filter({
    String? day,
    String? month,
    String? model,
    String? sinceDay,
  }) {
    final conditions = <String>[];
    final args = <Object?>[];
    if (day != null && day.isNotEmpty) {
      conditions.add('day = ?');
      args.add(day);
    }
    if (month != null && month.isNotEmpty) {
      conditions.add('month = ?');
      args.add(month);
    }
    if (model != null && model.isNotEmpty) {
      conditions.add('model = ?');
      args.add(model);
    }
    if (sinceDay != null && sinceDay.isNotEmpty) {
      conditions.add('day >= ?');
      args.add(sinceDay);
    }
    return (
      where: conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}',
      args: args,
    );
  }

  @override
  Future<UsageTotals> totals({String? day, String? month, String? model}) async {
    final db = await _database;
    final filter = _filter(day: day, month: month, model: model);
    final rows = await db.rawQuery('''
      SELECT COUNT(*) AS requests,
             COALESCE(SUM(prompt_tokens), 0) AS prompt,
             COALESCE(SUM(completion_tokens), 0) AS completion,
             COALESCE(SUM(total_tokens), 0) AS total,
             COALESCE(SUM(cost_micros), 0) AS cost
      FROM usage_log ${filter.where}
    ''', filter.args);
    if (rows.isEmpty) return UsageTotals.empty;
    final row = rows.first;
    return UsageTotals(
      requests: (row['requests'] as num?)?.toInt() ?? 0,
      promptTokens: (row['prompt'] as num?)?.toInt() ?? 0,
      completionTokens: (row['completion'] as num?)?.toInt() ?? 0,
      totalTokens: (row['total'] as num?)?.toInt() ?? 0,
      costMicros: (row['cost'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<List<UsageDaily>> dailySeries({int days = 30}) async {
    final db = await _database;
    final since = DateTime.now().subtract(Duration(days: days));
    final filter = _filter(sinceDay: UsageClock.dayKey(since));
    final rows = await db.rawQuery('''
      SELECT day,
             COALESCE(SUM(total_tokens), 0) AS total,
             COALESCE(SUM(cost_micros), 0) AS cost,
             COUNT(*) AS requests
      FROM usage_log ${filter.where}
      GROUP BY day
      ORDER BY day ASC
    ''', filter.args);
    return rows
        .map((row) => UsageDaily(
              day: (row['day'] ?? '').toString(),
              totalTokens: (row['total'] as num?)?.toInt() ?? 0,
              costMicros: (row['cost'] as num?)?.toInt() ?? 0,
              requests: (row['requests'] as num?)?.toInt() ?? 0,
            ))
        .toList();
  }

  @override
  Future<List<UsageByModel>> byModel({String? day, String? month}) async {
    final db = await _database;
    final filter = _filter(day: day, month: month);
    final rows = await db.rawQuery('''
      SELECT model,
             COALESCE(SUM(total_tokens), 0) AS total,
             COALESCE(SUM(cost_micros), 0) AS cost,
             COUNT(*) AS requests
      FROM usage_log ${filter.where}
      GROUP BY model
      ORDER BY total DESC
    ''', filter.args);
    return rows
        .map((row) => UsageByModel(
              model: (row['model'] ?? '').toString(),
              totalTokens: (row['total'] as num?)?.toInt() ?? 0,
              costMicros: (row['cost'] as num?)?.toInt() ?? 0,
              requests: (row['requests'] as num?)?.toInt() ?? 0,
            ))
        .toList();
  }

  @override
  Future<List<UsageRecord>> recent({int limit = 200}) async {
    final db = await _database;
    final rows = await db.query('usage_log', orderBy: 'ts DESC', limit: limit);
    return rows
        .map((row) => UsageRecord(
              ts: (row['ts'] as num?)?.toInt() ?? 0,
              day: (row['day'] ?? '').toString(),
              month: (row['month'] ?? '').toString(),
              provider: (row['provider'] ?? '').toString(),
              model: (row['model'] ?? '').toString(),
              promptTokens: (row['prompt_tokens'] as num?)?.toInt() ?? 0,
              completionTokens: (row['completion_tokens'] as num?)?.toInt() ?? 0,
              totalTokens: (row['total_tokens'] as num?)?.toInt() ?? 0,
              costMicros: (row['cost_micros'] as num?)?.toInt() ?? 0,
              durationMs: (row['duration_ms'] as num?)?.toInt() ?? 0,
              kind: (row['kind'] ?? UsageKind.chat).toString(),
              ok: row['ok'] == 1,
            ))
        .toList();
  }

  @override
  Future<void> clear() async {
    final db = await _database;
    await db.delete('usage_log');
  }

  @override
  Future<void> close() async {
    _db = null;
    _opening = null;
  }
}
