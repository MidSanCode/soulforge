import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/io/app_paths.dart';
import 'package:soulforge/core/plugins/plugin_manager.dart';
import 'package:soulforge/core/plugins/plugin_manifest.dart';
import 'package:soulforge/state/app_state.dart';

import 'helpers/repo_factory.dart';

/// 写一份最小的插件清单。
Future<void> _writePlugin(AppState app, String dir, String id, {String? name}) async {
  final base = AppPaths.joinPath(app.paths.pluginDirFor(dir), 'plugin.json');
  await JsonStore.writeString(
    base,
    jsonEncode(<String, dynamic>{
      'id': id,
      'name': name ?? id,
      'description': '测试用',
      'version': '1.0.0',
      'entry': 'main.js',
    }),
  );
}

void main() {
  late Directory tempDir;
  late AppState app;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('soulforge_pluginscan_');
    app = await buildAppState(tempDir.path);
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  group('插件目录扫描', () {
    test('正常目录被算进已安装', () async {
      await _writePlugin(app, 'a.one', 'a.one');
      await _writePlugin(app, 'b.two', 'b.two');
      await app.reloadPlugins();
      expect(app.pluginList, hasLength(2));
      expect(app.pluginProblems, isEmpty);
    });

    test('没有 plugin.json 的目录报成问题，而不是静默消失', () async {
      await _writePlugin(app, 'a.one', 'a.one');
      // 装到一半被打断：目录在、清单没写成
      await JsonStore.writeString(
        AppPaths.joinPath(app.paths.pluginDirFor('half.done'), 'main.js'),
        'console.log(1)',
      );

      await app.reloadPlugins();
      expect(app.pluginList, hasLength(1));
      expect(app.pluginProblems, hasLength(1));
      expect(app.pluginProblems.single.dir, 'half.done');
      expect(app.pluginProblems.single.reason, contains('plugin.json'));
    });

    test('清单不是合法 JSON 时也报出来', () async {
      await JsonStore.writeString(
        AppPaths.joinPath(app.paths.pluginDirFor('bad.json'), 'plugin.json'),
        '{ 这不是 JSON',
      );
      await app.reloadPlugins();
      expect(app.pluginList, isEmpty);
      expect(app.pluginProblems.single.dir, 'bad.json');
    });

    test('两个目录声明同一个 id 只算一个，另一个报重复', () async {
      // 旧版本用时间戳后缀装插件，会留下这种「同一个插件两份」
      await _writePlugin(app, 'builtin.web_search', 'builtin.web_search');
      await _writePlugin(app, 'builtin.web_search_1733', 'builtin.web_search');

      await app.reloadPlugins();
      expect(app.pluginList, hasLength(1));
      expect(app.pluginProblems, hasLength(1));
      expect(app.pluginProblems.single.reason, contains('重复'));
    });

    test('删掉问题目录后列表恢复干净', () async {
      await _writePlugin(app, 'a.one', 'a.one');
      await JsonStore.writeString(
        AppPaths.joinPath(app.paths.pluginDirFor('half.done'), 'main.js'),
        'x',
      );
      await app.reloadPlugins();
      expect(app.pluginProblems, hasLength(1));

      final manager = PluginManager(appState: app);
      await manager.forgetBrokenDir('half.done');

      expect(app.pluginProblems, isEmpty);
      expect(app.pluginList, hasLength(1));
    });
  });

  group('计数口径', () {
    test('已安装 / 已启用分开算', () async {
      final manager = PluginManager(appState: app);
      for (final id in <String>['a.one', 'b.two', 'c.three']) {
        await manager.install(
          <String, dynamic>{
            'plugin.json': jsonEncode(<String, dynamic>{
              'id': id,
              'name': id,
              'version': '1.0.0',
              'entry': 'main.js',
            }),
            'main.js': 'console.log(1)',
          },
          source: PluginSource.local,
        );
      }
      expect(manager.installedCount, 3);
      // 新装的是关着的
      expect(manager.enabledCount, 0);

      app.pluginList.first.enabled = true;
      expect(manager.enabledCount, 1);
    });

    test('读不出来的目录不算进已安装', () async {
      await _writePlugin(app, 'a.one', 'a.one');
      await JsonStore.writeString(
        AppPaths.joinPath(app.paths.pluginDirFor('half.done'), 'main.js'),
        'x',
      );
      await app.reloadPlugins();

      final manager = PluginManager(appState: app);
      expect(manager.installedCount, 1);
      expect(manager.problems, hasLength(1));
    });
  });
}
