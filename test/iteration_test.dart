import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/iteration/iteration_engine.dart';
import 'package:soulforge/core/iteration/iteration_record.dart';
import 'package:soulforge/core/iteration/iteration_service.dart';
import 'package:soulforge/core/iteration/iteration_store.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/io/app_paths.dart';
import 'package:soulforge/state/app_state.dart';

import 'helpers/repo_factory.dart';

CharacterCard makeCharacter({
  String id = 'char_test',
  String name = '莱拉',
  String description = '一位在旧书店工作的少女。',
  String personality = '安静、细心',
  String firstMessage = '「欢迎光临。」她抬起头。',
}) {
  return CharacterCard(
    id: id,
    name: name,
    description: description,
    personality: personality,
    scenario: '废土世界的旧书店',
    firstMessage: firstMessage,
    messageExample: '<START>\n{{user}}: 有什么推荐吗？\n{{char}}: 这本吧。',
  );
}

void main() {
  late Directory tempDir;
  late AppState app;
  late IterationStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('iteration_test_');
    app = await buildAppState(tempDir.path);
    store = app.iterations;
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  group('IterationEngine 提示词与解析', () {
    final engine = IterationEngine();

    test('提示词包含角色内容与输出格式要求', () {
      final prompt = engine.buildPrompt(
        character: makeCharacter(),
        request: IterationRequest(instruction: '让她更冷淡'),
      );
      expect(prompt, contains('莱拉'));
      expect(prompt, contains('让她更冷淡'));
      expect(prompt, contains('"changes"'));
      expect(prompt, contains(CharacterFields.description));
    });

    test('preserveFields 会从提示词里排除该字段内容', () {
      final prompt = engine.buildPrompt(
        character: makeCharacter(personality: '独特的性格文本XYZ'),
        request: IterationRequest(
          instruction: '改一下',
          preserveFields: <String>[CharacterFields.personality],
        ),
      );
      expect(prompt, isNot(contains('独特的性格文本XYZ')));
      expect(prompt, contains('禁止修改'));
    });

    test('解析标准 JSON 提案', () {
      final response = jsonEncode(<String, dynamic>{
        'reasoning': '更冷淡',
        'changes': <Map<String, dynamic>>[
          <String, dynamic>{'field': 'personality', 'after': '冷淡、疏离'},
        ],
      });
      final proposal = engine.parseResponse(response, makeCharacter());
      expect(proposal.changes.length, 1);
      expect(proposal.changes.first.field, CharacterFields.personality);
      expect(proposal.changes.first.after, '冷淡、疏离');
      expect(proposal.reasoning, '更冷淡');
    });

    test('解析被 markdown 包裹的 JSON', () {
      const response = '好的，结果如下：\n```json\n'
          '{"reasoning":"x","changes":[{"field":"scenario","after":"雨夜"}]}\n'
          '```\n希望满意。';
      final proposal = engine.parseResponse(response, makeCharacter());
      expect(proposal.changes.length, 1);
      expect(proposal.changes.first.after, '雨夜');
    });

    test('未知字段被忽略', () {
      const response = '{"changes":[{"field":"nonexistent","after":"x"}]}';
      final proposal = engine.parseResponse(response, makeCharacter());
      expect(proposal.changes, isEmpty);
      expect(proposal.isEmpty, isTrue);
    });

    test('内容未变的字段被跳过', () {
      final response = jsonEncode(<String, dynamic>{
        'changes': <Map<String, dynamic>>[
          <String, dynamic>{'field': 'personality', 'after': '安静、细心'},
        ],
      });
      final proposal = engine.parseResponse(response, makeCharacter());
      expect(proposal.changes, isEmpty);
    });

    test('非法 JSON 返回空提案而不抛异常', () {
      final proposal = engine.parseResponse('完全不是 JSON', makeCharacter());
      expect(proposal.isEmpty, isTrue);
    });

    test('apply 与 revert 互逆', () {
      final card = makeCharacter();
      final changes = <FieldChange>[
        FieldChange(
          field: CharacterFields.personality,
          before: card.personality,
          after: '冷淡',
        ),
      ];
      final applied = engine.apply(card, changes);
      expect(applied.personality, '冷淡');
      final reverted = engine.revert(applied, changes);
      expect(reverted.personality, card.personality);
    });

    test('revertConflicts 检测手动改动', () {
      final card = makeCharacter();
      final changes = <FieldChange>[
        FieldChange(field: CharacterFields.personality, before: '旧', after: '新'),
      ];
      // 当前值不等于 after，说明被改过
      final conflicts = engine.revertConflicts(card, changes);
      expect(conflicts, contains(CharacterFields.personality));
    });
  });

  group('CharacterForge 本地分析', () {
    final forge = CharacterForge();

    test('空角色给出高优先级建议', () {
      final card = CharacterCard(id: 'empty');
      final suggestions = forge.analyze(card);
      expect(suggestions, isNotEmpty);
      expect(suggestions.first.priority, 1);
    });

    test('完整角色完整度更高', () {
      final empty = CharacterCard(id: 'a');
      final full = makeCharacter();
      expect(forge.completeness(full), greaterThan(forge.completeness(empty)));
      expect(forge.completeness(full), greaterThanOrEqualTo(70));
    });

    test('描述里只有 user 没 char 时给出提示', () {
      final card = makeCharacter(description: '{{user}} 会遇见一个人。' * 3);
      final suggestions = forge.analyze(card);
      expect(
        suggestions.any((s) => s.reason.contains('{{char}}')),
        isTrue,
      );
    });

    test('创建提示词包含概念与输出字段', () {
      final prompt = forge.buildCreationPrompt(concept: '废土书店少女');
      expect(prompt, contains('废土书店少女'));
      expect(prompt, contains('"firstMessage"'));
      expect(prompt, contains('"messageExample"'));
    });

    test('解析创建响应', () {
      final response = jsonEncode(<String, dynamic>{
        'name': '艾拉',
        'description': '书店少女',
        'firstMessage': '欢迎',
        'tags': <String>['废土', '治愈'],
      });
      final card = forge.parseCreation(response, id: 'new_id');
      expect(card, isNotNull);
      expect(card!.name, '艾拉');
      expect(card.id, 'new_id');
      expect(card.tags, contains('废土'));
    });

    test('缺少名字时解析失败', () {
      final response = jsonEncode(<String, dynamic>{'description': '没有名字'});
      expect(forge.parseCreation(response), isNull);
    });
  });

  group('IterationStore 持久化', () {
    test('追加后能读回', () async {
      final record = IterationRecord(
        id: 'iter_1',
        characterId: 'char_test',
        characterName: '莱拉',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        instruction: '测试',
        changes: <FieldChange>[
          FieldChange(field: CharacterFields.personality, before: 'a', after: 'b'),
        ],
        batchId: 'batch_1',
        applied: true,
      );
      await store.append(record);

      final history = await store.load('char_test');
      expect(history.count, 1);
      expect(history.records.first.instruction, '测试');
      expect(history.records.first.applied, isTrue);
    });

    test('按时间倒序返回', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      for (var i = 0; i < 3; i++) {
        await store.append(IterationRecord(
          id: 'iter_$i',
          characterId: 'char_order',
          createdAt: now + i * 1000,
          instruction: '指令 $i',
          changes: const <FieldChange>[],
          batchId: 'batch_$i',
        ));
      }
      final history = await store.load('char_order');
      expect(history.all.first.instruction, '指令 2');
      expect(history.all.last.instruction, '指令 0');
    });

    test('失败记录也被保留', () async {
      await store.append(IterationRecord(
        id: 'iter_fail',
        characterId: 'char_fail',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        instruction: '会失败的指令',
        changes: const <FieldChange>[],
        batchId: 'batch_fail',
        failed: true,
        error: '模型返回了非法 JSON',
      ));
      final history = await store.load('char_fail');
      expect(history.failed.length, 1);
      expect(history.failed.first.error, contains('非法 JSON'));
    });

    test('update 能修改记录状态', () async {
      final record = IterationRecord(
        id: 'iter_u',
        characterId: 'char_u',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        instruction: 'x',
        changes: const <FieldChange>[],
        batchId: 'batch_u',
        applied: true,
      );
      await store.append(record);
      record.reverted = true;
      await store.update(record);

      final history = await store.load('char_u');
      expect(history.records.first.reverted, isTrue);
    });

    test('deleteAll 清空记录', () async {
      await store.append(IterationRecord(
        id: 'iter_d',
        characterId: 'char_d',
        createdAt: 1,
        instruction: 'x',
        changes: const <FieldChange>[],
        batchId: 'batch_d',
      ));
      await store.deleteAll('char_d');
      final history = await store.load('char_d');
      expect(history.isEmpty, isTrue);
    });

    test('索引文件生成且包含摘要', () async {
      await store.append(IterationRecord(
        id: 'iter_idx',
        characterId: 'char_idx',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        instruction: '索引测试',
        changes: <FieldChange>[
          FieldChange(field: CharacterFields.scenario, before: 'a', after: 'b'),
        ],
        batchId: 'batch_idx',
        applied: true,
      ));
      final indexPath = AppPaths.joinPath(
        tempDir.path,
        'iterations/char_idx/index.json',
      );
      final text = await File(indexPath).readAsString();
      final json = jsonDecode(text) as Map<String, dynamic>;
      expect(json['count'], 1);
      expect((json['entries'] as List).first['instruction'], '索引测试');
    });

    test('记录文件是可读 JSON（便于手动恢复）', () async {
      await store.append(IterationRecord(
        id: 'iter_json',
        characterId: 'char_json',
        createdAt: 12345,
        instruction: '可读性',
        changes: const <FieldChange>[],
        batchId: 'batch_json',
      ));
      final path = AppPaths.joinPath(
        tempDir.path,
        'iterations/char_json/batch_json.json',
      );
      final json = jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
      expect(json['instruction'], '可读性');
      expect(json['batchId'], 'batch_json');
    });
  });

  group('IterationRecord 与 diff', () {
    test('summary 描述字段', () {
      final record = IterationRecord(
        id: 'i',
        characterId: 'c',
        createdAt: 0,
        instruction: 'x',
        changes: <FieldChange>[
          FieldChange(field: CharacterFields.personality, before: 'a', after: 'b'),
        ],
        batchId: 'b',
      );
      expect(record.summary, contains('性格'));
    });

    test('失败记录的 summary 显示错误', () {
      final record = IterationRecord(
        id: 'i',
        characterId: 'c',
        createdAt: 0,
        instruction: 'x',
        changes: const <FieldChange>[],
        failed: true,
        error: '网络错误',
      );
      expect(record.summary, contains('网络错误'));
    });

    test('diff 标记新增与删除行', () {
      final change = FieldChange(
        field: CharacterFields.description,
        before: '第一行\n第二行',
        after: '第一行\n第三行',
      );
      final lines = change.diff();
      expect(lines.any((l) => l.type == DiffType.removed && l.text == '第二行'), isTrue);
      expect(lines.any((l) => l.type == DiffType.added && l.text == '第三行'), isTrue);
      expect(lines.any((l) => l.type == DiffType.context && l.text == '第一行'), isTrue);
    });

    test('序列化往返保持字段', () {
      final record = IterationRecord(
        id: 'iter_rt',
        characterId: 'char_rt',
        characterName: '测试角色',
        createdAt: 999,
        instruction: '往返',
        changes: <FieldChange>[
          FieldChange(field: CharacterFields.scenario, before: 'a', after: 'b'),
        ],
        batchId: 'batch_rt',
        applied: true,
        failed: false,
        source: IterationSource.auto,
        snapshotBefore: <String, dynamic>{'spec': 'chara_card_v2'},
      );
      final restored = IterationRecord.fromJson(
        jsonDecode(jsonEncode(record.toJson())) as Map<String, dynamic>,
      );
      expect(restored.id, record.id);
      expect(restored.source, IterationSource.auto);
      expect(restored.characterName, '测试角色');
      expect(restored.snapshotBefore, isNotNull);
      expect(restored.changes.first.after, 'b');
    });

    test('历史可以按 batchId 查找', () {
      final history = IterationHistory(records: <IterationRecord>[
        IterationRecord(
          id: 'a',
          characterId: 'c',
          createdAt: 1,
          instruction: 'x',
          changes: const <FieldChange>[],
          batchId: 'batch_x',
        ),
      ]);
      expect(history.byBatchId('batch_x'), isNotNull);
      expect(history.byBatchId('nope'), isNull);
    });
  });

  group('导出记录', () {
    test('文本导出包含指令与字段名', () {
      final history = IterationHistory(records: <IterationRecord>[
        IterationRecord(
          id: 'a',
          characterId: 'c',
          createdAt: DateTime(2026, 1, 1).millisecondsSinceEpoch,
          instruction: '让她更冷淡',
          changes: <FieldChange>[
            FieldChange(field: CharacterFields.personality, before: '热情', after: '冷淡'),
          ],
          batchId: 'b',
          applied: true,
        ),
      ]);
      final text = exportIterationLog(history, characterName: '莱拉');
      expect(text, contains('莱拉'));
      expect(text, contains('让她更冷淡'));
      expect(text, contains('性格'));
      expect(text, contains('冷淡'));
    });

    test('JSON 导出可被解析', () {
      final history = IterationHistory(records: <IterationRecord>[
        IterationRecord(
          id: 'a',
          characterId: 'c',
          createdAt: 1,
          instruction: 'x',
          changes: const <FieldChange>[],
          batchId: 'b',
        ),
      ]);
      final json = jsonDecode(exportIterationJson(history)) as Map<String, dynamic>;
      expect(json['records'], isA<List>());
    });
  });
}
