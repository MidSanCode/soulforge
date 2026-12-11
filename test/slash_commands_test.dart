import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/commands/slash_commands.dart';
import 'package:soulforge/core/plugins/plugin_manager.dart';
import 'package:soulforge/core/plugins/plugin_manifest.dart';

void main() {
  group('parseSlashQuery', () {
    test('空文本不弹菜单', () {
      expect(parseSlashQuery(''), isNull);
    });

    test('只敲一个斜杠时 term 为空、替换范围是整个斜杠', () {
      final query = parseSlashQuery('/')!;
      expect(query.term, '');
      expect(query.start, 0);
      expect(query.end, 1);
    });

    test('正在敲命令名', () {
      final query = parseSlashQuery('/HE')!;
      expect(query.term, 'he', reason: '统一转小写，过滤时不必再处理大小写');
      expect(query.end, 3);
    });

    test('光标在中间时按光标位置截断', () {
      final query = parseSlashQuery('/help', caret: 2)!;
      expect(query.term, 'h');
      expect(query.end, 2);
    });

    test('已经进入参数阶段就不再弹', () {
      expect(parseSlashQuery('/sys 你好'), isNull);
    });

    test('前面有正文时不弹', () {
      expect(parseSlashQuery('你好 /he'), isNull);
    });

    test('前导空白不算命令', () {
      expect(parseSlashQuery('  /he'), isNull);
    });

    test('普通文本不弹', () {
      expect(parseSlashQuery('hello'), isNull);
    });

    test('光标越界时退回文本末尾', () {
      final query = parseSlashQuery('/he', caret: 99)!;
      expect(query.end, 3);
    });
  });

  group('filterSlashCommands', () {
    final all = buildSlashCommandSpecs(const <PluginCommandEntry>[]);

    test('空关键词按原顺序给出前几条，/help 在最前', () {
      final result = filterSlashCommands(all, '');
      expect(result.first.name, '/help');
      expect(result.length, 8);
    });

    test('前缀命中排在前面', () {
      expect(filterSlashCommands(all, 're').first.name, '/regen');
    });

    test('别名也能搜到', () {
      expect(filterSlashCommands(all, 'regenerate').first.name, '/regen');
    });

    test('说明里的关键词也能搜到', () {
      final result = filterSlashCommands(all, '压缩');
      expect(result.map((e) => e.name), contains('/compress'));
    });

    test('完全匹配排在最前', () {
      expect(filterSlashCommands(all, 'stop').first.name, '/stop');
    });

    test('没有命中时返回空', () {
      expect(filterSlashCommands(all, 'zzzz'), isEmpty);
    });

    test('limit 生效', () {
      expect(filterSlashCommands(all, '', limit: 3).length, 3);
    });
  });

  group('buildSlashCommandSpecs', () {
    test('合并插件命令并标注来源', () {
      final specs = buildSlashCommandSpecs(<PluginCommandEntry>[
        PluginCommandEntry(
          pluginId: 'builtin.web_search',
          pluginName: '联网搜索',
          command: PluginCommand(
            name: 'search',
            description: '搜索网页',
            usage: '<关键词>',
          ),
        ),
      ]);

      final spec = specs.firstWhere((e) => e.bareName == 'search');
      expect(spec.name, '/search');
      expect(spec.usage, '/search <关键词>');
      expect(spec.pluginName, '联网搜索');
      expect(spec.isPlugin, isTrue);
      expect(spec.aliases, contains('builtin.web_search:search'));
    });

    test('与内置同名的插件命令被跳过', () {
      final specs = buildSlashCommandSpecs(<PluginCommandEntry>[
        PluginCommandEntry(
          pluginId: 'p',
          pluginName: '插件',
          command: PluginCommand(name: 'help', description: '插件自己的帮助'),
        ),
      ]);

      final helps = specs.where((e) => e.bareName == 'help').toList();
      expect(helps.length, 1);
      expect(helps.single.isPlugin, isFalse,
          reason: '内置优先，同名插件命令敲了也执行不到，列出来等于骗人');
    });

    test('插件命令名自带斜杠也能归一', () {
      final specs = buildSlashCommandSpecs(<PluginCommandEntry>[
        PluginCommandEntry(
          pluginId: 'p',
          pluginName: '插件',
          command: PluginCommand(name: '/gh', description: 'GitHub 搜索'),
        ),
      ]);
      expect(specs.any((e) => e.name == '/gh'), isTrue);
    });
  });
}
