import 'dart:convert';

import '../io/app_paths.dart';
import 'iteration_record.dart';

/// 迭代记录的持久化。
///
/// 存储布局：
/// ```
/// iterations/<characterId>/<batchId>.json   一条记录一个文件
/// iterations/<characterId>/index.json       摘要索引（快速列表）
/// ```
/// 一条记录一个文件，避免单文件无限增长，也便于单条删除/恢复。
class IterationStore {
  IterationStore(this.paths);

  final AppPaths paths;

  /// 读取某角色的全部迭代记录（按时间倒序）。
  Future<IterationHistory> load(String characterId) async {
    final dir = paths.iterationDirFor(characterId);
    final names = await JsonStore.listFiles(dir);
    final records = <IterationRecord>[];
    for (final name in names) {
      if (!name.toLowerCase().endsWith('.json')) continue;
      if (name == 'index.json') continue;
      final json = await JsonStore.readMap(AppPaths.joinPath(dir, name));
      if (json == null) continue;
      try {
        records.add(IterationRecord.fromJson(json));
      } catch (_) {
        // 单条损坏不影响整体
      }
    }
    records.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return IterationHistory(records: records);
  }

  /// 追加一条记录（写入后更新索引）。
  Future<void> append(IterationRecord record) async {
    final dir = paths.iterationDirFor(record.characterId);
    await JsonStore.writeAtomic(
      AppPaths.joinPath(dir, '${record.batchId.isEmpty ? record.id : record.batchId}.json'),
      const JsonEncoder.withIndent('  ').convert(record.toJson()),
    );
    await _rewriteIndex(record.characterId);
  }

  /// 覆盖更新一条记录（用于回滚标记）。
  Future<void> update(IterationRecord record) async {
    final dir = paths.iterationDirFor(record.characterId);
    await JsonStore.writeAtomic(
      AppPaths.joinPath(dir, '${record.batchId.isEmpty ? record.id : record.batchId}.json'),
      const JsonEncoder.withIndent('  ').convert(record.toJson()),
    );
    await _rewriteIndex(record.characterId);
  }

  /// 删除一条记录（恢复用的硬删除）。
  Future<void> delete(String characterId, String batchId) async {
    final dir = paths.iterationDirFor(characterId);
    await JsonStore.delete(AppPaths.joinPath(dir, '$batchId.json'));
    await _rewriteIndex(characterId);
  }

  /// 删除某角色的全部记录。
  Future<void> deleteAll(String characterId) async {
    await JsonStore.delete(paths.iterationDirFor(characterId));
  }

  /// 生成摘要索引，便于快速展示（不参与恢复逻辑）。
  Future<void> _rewriteIndex(String characterId) async {
    final history = await load(characterId);
    final index = <String, dynamic>{
      'version': 1,
      'characterId': characterId,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
      'count': history.records.length,
      'entries': history.records
          .map((r) => <String, dynamic>{
                'batchId': r.batchId,
                'createdAt': r.createdAt,
                'instruction': r.instruction,
                'summary': r.summary,
                'applied': r.applied,
                'reverted': r.reverted,
                'failed': r.failed,
              })
          .toList(),
    };
    await JsonStore.writeAtomic(
      AppPaths.joinPath(paths.iterationDirFor(characterId), 'index.json'),
      const JsonEncoder.withIndent('  ').convert(index),
    );
  }
}
