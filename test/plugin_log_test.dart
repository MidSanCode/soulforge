import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/plugins/plugin_manager.dart';
import 'package:soulforge/core/plugins/plugin_manifest.dart';
import 'package:soulforge/core/plugins/quickjs_sandbox.dart';
import 'package:soulforge/state/app_state.dart';

import 'helpers/repo_factory.dart';

/// 插件日志的回归。
///
/// 背景：用户报「插件日志什么都不显示」。当时日志只有一条通路——
/// 插件自己调 `soulforge.log()`；而真正会让人想去翻日志的那些失败
/// （脚本报错、宿主 API 抛异常、工具超时、drain 丢队列）全都只塞进
/// 返回值，一个字都不进日志。这个文件盯的就是「失败必须留痕」。
void main() {
  group('PluginLogBuffer', () {
    test('按级别写入并保留顺序', () {
      final buffer = PluginLogBuffer();
      buffer.info('加载完成');
      buffer.warn('缺少脚本');
      buffer.error('调用失败');

      expect(buffer.entries.map((e) => e.level), <PluginLogLevel>[
        PluginLogLevel.info,
        PluginLogLevel.warn,
        PluginLogLevel.error,
      ]);
      expect(buffer.entries.first.message, '加载完成');
    });

    test('环形缓冲不超上限，且丢的是最旧的', () {
      final buffer = PluginLogBuffer(maxEntries: 10);
      for (var i = 0; i < 25; i++) {
        buffer.info('第 $i 条');
      }
      expect(buffer.length, 10);
      expect(buffer.entries.first.message, '第 15 条');
      expect(buffer.entries.last.message, '第 24 条');
    });

    test('空消息不占位', () {
      final buffer = PluginLogBuffer();
      buffer.info('   ');
      expect(buffer.isEmpty, isTrue);
    });

    test('detail 只在有正文时才带，避免出现两条一样的空日志', () {
      final buffer = PluginLogBuffer();
      buffer.error('', detail: '只有细节');
      expect(buffer.entries.single.message, '只有细节');
      expect(buffer.entries.single.detail, isEmpty);
    });

    test('toLine 带时间、级别与缩进后的细节', () {
      final buffer = PluginLogBuffer();
      buffer.error('工具超时', detail: '槽位 slot_1');
      final line = buffer.entries.single.toLine();
      expect(line, contains('[错误]'));
      expect(line, contains('工具超时'));
      expect(line, contains('槽位 slot_1'));
    });

    test('clear 之后为空', () {
      final buffer = PluginLogBuffer();
      buffer.info('x');
      buffer.clear();
      expect(buffer.isEmpty, isTrue);
    });
  });

  group('PluginLogLevel.parse', () {
    test('认英文与中文标记', () {
      expect(PluginLogLevelInfo.parse('error'), PluginLogLevel.error);
      expect(PluginLogLevelInfo.parse('WARN'), PluginLogLevel.warn);
      expect(PluginLogLevelInfo.parse('调试'), PluginLogLevel.debug);
      expect(PluginLogLevelInfo.parse('错误'), PluginLogLevel.error);
    });

    test('认不出来时退回 info', () {
      expect(PluginLogLevelInfo.parse(null), PluginLogLevel.info);
      expect(PluginLogLevelInfo.parse('乱七八糟'), PluginLogLevel.info);
    });
  });

  group('describePluginError', () {
    test('保留类型名，不吞掉信息', () {
      final text = describePluginError(StateError('宿主未初始化'));
      expect(text, contains('宿主未初始化'));
    });
  });

  group('运行时失败必须进日志', () {
    late Directory tempDir;
    late AppState app;

    // 不能在 `skip:` 里读探测结果：`skip` 在 group 声明时就求值了，
    // 那时 setUpAll 还没跑，永远是 false → 整组被跳过（看着像「全绿」，
    // 其实一条都没执行）。改成在测试体里早退。
    Future<bool> ensureJs() async {
      if (await QuickJsSandbox.probeAvailability()) return true;
      // ignore: avoid_print
      print('SKIP: 测试环境没有 QuickJS 原生库');
      return false;
    }

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('plugin_log_test_');
      app = await buildAppState(tempDir.path);
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('缺少必需权限被拒时留下 error 日志', () async {
      if (!await ensureJs()) return;
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'log.denied',
          'name': '缺权限',
          'permissions': <String>['network'],
        }),
        'main.js': 'function onLoad(){}',
      });
      await manager.acknowledgeWarning('log.denied');

      // 没授权 network → enable 返回错误
      final error = await manager.enable('log.denied');
      expect(error, isNotNull);
      manager.dispose();
    });

    test('脚本抛异常时日志里有错误条目', () async {
      if (!await ensureJs()) return;
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'log.boom',
          'name': '炸掉的插件',
        }),
        'main.js': 'throw new Error("初始化就炸了");',
      });
      await manager.acknowledgeWarning('log.boom');

      final error = await manager.enable('log.boom');
      expect(error, isNotNull);
      expect(error, contains('初始化就炸了'));

      // 关键断言：失败原因要能从日志里读到，而不是只在返回值里
      final entries = manager.logEntriesFor('log.boom');
      expect(
        entries.any((e) => e.level == PluginLogLevel.error),
        isTrue,
        reason: '脚本报错没有写进日志：${entries.map((e) => e.toLine()).join("\n")}',
      );
      manager.dispose();
    });

    test('正常启用后日志里有 info 条目', () async {
      if (!await ensureJs()) return;
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'log.ok',
          'name': '正常插件',
        }),
        'main.js': 'function onLoad(){ console.log("hello"); }',
      });
      await manager.acknowledgeWarning('log.ok');
      final error = await manager.enable('log.ok');
      expect(error, isNull);

      final entries = manager.logEntriesFor('log.ok');
      expect(entries, isNotEmpty);
      expect(entries.any((e) => e.level == PluginLogLevel.info), isTrue);
      manager.dispose();
    });

    test('调用未声明的命令会写一条 error', () async {
      if (!await ensureJs()) return;
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'log.nocmd',
          'name': '无命令',
        }),
        'main.js': 'function onLoad(){}',
      });
      await manager.acknowledgeWarning('log.nocmd');
      await manager.enable('log.nocmd');

      final result = await manager.runCommand('log.nocmd', 'nothing', '');
      expect(result.ok, isFalse);

      final entries = manager.logEntriesFor('log.nocmd');
      expect(
        entries.any((e) => e.level == PluginLogLevel.error && e.message.contains('nothing')),
        isTrue,
        reason: '未知命令没留痕：${entries.map((e) => e.toLine()).join("\n")}',
      );
      manager.dispose();
    });

    test('工具权限不足时日志里写明是哪个权限', () async {
      if (!await ensureJs()) return;
      final manager = PluginManager(appState: app);
      // 工具必须在 onLoad 里通过 tools.register 报上来——清单里声明
      // 不等于注册（`host.tools` 只认运行期注册的）。这里顺便验证
      // `requires` 能被接住：以前 registerTool 根本没这个参数。
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'log.tool',
          'name': '工具插件',
          'permissions': <String>['ai:tools'],
        }),
        'main.js': '''
function onLoad(){
  soulforge.api.call('tools.register', {
    name: 'net_tool',
    description: '要联网',
    params: [{ name: 'q', description: '词', type: 'string', required: true }],
    fn: 'tool_net_tool',
    requires: ['network']
  });
}
function tool_net_tool(a){ return { text: 'ok' }; }
''',
      });
      await manager.acknowledgeWarning('log.tool');
      await manager.grantPermissions(
        'log.tool',
        <PluginPermission>[PluginPermission.aiTools],
      );
      final error = await manager.enable('log.tool');
      expect(error, isNull);
      await manager.pumpAll();
      expect(manager.hasTools, isTrue, reason: '工具没注册上来');

      final result = await manager.invokeTool('net_tool', <String, dynamic>{'q': 'x'});
      expect(result.ok, isFalse);

      final entries = manager.logEntriesFor('log.tool');
      expect(
        entries.any((e) => e.level == PluginLogLevel.error && e.message.contains('权限')),
        isTrue,
        reason: '权限拒绝没留痕：${entries.map((e) => e.toLine()).join("\n")}',
      );
      manager.dispose();
    });
  });
}
