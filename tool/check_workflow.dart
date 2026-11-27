// 校验 .github/workflows/*.yml 的结构。
//
// 为什么需要它：GitHub Actions 的 YAML 报错非常晚——要等推送之后
// 才会在 Actions 页面告诉你「Invalid workflow file」，而且只给一行位置。
// 本地先用 `package:yaml` 解析一遍，能提前发现缩进、重复键、类型写错。
//
// 用法：
//   dart run tool/check_workflow.dart
//
// 注意：它只校验「能不能解析 + 关键字段在不在」，不校验 action 的入参，
// 那部分只有真跑一次才知道。
import 'dart:io';

import 'package:yaml/yaml.dart';

const List<String> _requiredJobKeys = <String>['runs-on'];

void main() {
  final dir = Directory('.github/workflows');
  if (!dir.existsSync()) {
    stderr.writeln('找不到 .github/workflows 目录');
    exit(1);
  }

  final files = dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.yml') || f.path.endsWith('.yaml'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  if (files.isEmpty) {
    stderr.writeln('目录里没有工作流文件');
    exit(1);
  }

  var failed = 0;
  for (final file in files) {
    final name = file.path.replaceAll(r'\', '/');
    try {
      final doc = loadYaml(file.readAsStringSync());
      if (doc is! Map) {
        stderr.writeln('✗ $name：顶层不是映射');
        failed++;
        continue;
      }

      // YAML 1.1 会把裸 `on:` 解析成布尔 true，两种都认
      final trigger = doc['on'] ?? doc[true];
      if (trigger == null) {
        stderr.writeln('✗ $name：缺少 on 触发配置');
        failed++;
        continue;
      }

      final jobs = doc['jobs'];
      if (jobs is! Map || jobs.isEmpty) {
        stderr.writeln('✗ $name：缺少 jobs');
        failed++;
        continue;
      }

      final problems = <String>[];
      for (final entry in jobs.entries) {
        final job = entry.value;
        if (job is! Map) {
          problems.add('${entry.key}：不是映射');
          continue;
        }
        for (final key in _requiredJobKeys) {
          if (!job.containsKey(key)) {
            problems.add('${entry.key}：缺少 $key');
          }
        }
        final steps = job['steps'];
        if (steps is! List || steps.isEmpty) {
          problems.add('${entry.key}：缺少 steps');
        } else {
          for (var i = 0; i < steps.length; i++) {
            final step = steps[i];
            if (step is! Map) {
              problems.add('${entry.key}[$i]：step 不是映射');
              continue;
            }
            if (!step.containsKey('uses') && !step.containsKey('run')) {
              problems.add('${entry.key}[$i]：既没有 uses 也没有 run');
            }
          }
        }
      }

      if (problems.isEmpty) {
        stdout.writeln('✓ $name：${jobs.length} 个 job（${jobs.keys.join(', ')}）');
      } else {
        stderr.writeln('✗ $name：');
        for (final p in problems) {
          stderr.writeln('    $p');
        }
        failed++;
      }
    } catch (e) {
      stderr.writeln('✗ $name：解析失败 —— $e');
      failed++;
    }
  }

  if (failed > 0) {
    stderr.writeln('\n$failed 个工作流有问题');
    exit(1);
  }
  stdout.writeln('\n全部通过');
}
