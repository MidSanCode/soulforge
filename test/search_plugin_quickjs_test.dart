import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/plugins/plugin_manager.dart';
import 'package:soulforge/core/plugins/plugin_manifest.dart';
import 'package:soulforge/core/plugins/quickjs_sandbox.dart';
import 'package:soulforge/core/plugins/search_plugin.dart';
import 'package:soulforge/core/search/search_service.dart';

import 'helpers/repo_factory.dart';

/// 假搜索服务：不碰网络，直接回一条固定结果。
class _FakeSearch extends SearchService {
  _FakeSearch() : super(configResolver: () => SearchConfig());

  @override
  bool get isAvailable => true;

  @override
  Future<SearchResponse> search(String query, {int? limit}) async {
    return SearchResponse(
      ok: true,
      query: query,
      hits: const <SearchHit>[
        SearchHit(
          title: 'Flutter on Windows',
          url: 'https://flutter.dev/windows',
          snippet: '桌面端支持',
        ),
      ],
    );
  }
}

/// 内置搜索插件的**真实**端到端回归。
///
/// 三层胶水都在这条链上，任何一层错位都会表现成「插件装了但不工作」：
/// 1. `tools.register` 靠 `pump → drain` 才回到宿主，drain 解析失败就
///    等于没有工具（模型连工具说明都看不到）；
/// 2. `invokeTool` 传给工具函数的必须是模型给的那份参数，多包一层
///    `{args: ...}` 插件里 `args.query` 就是 undefined；
/// 3. 工具是异步的：先返回 `{pending: 槽位}`，结果靠 `resolve/takeSlot` 回填。
///
/// 需要 QuickJS 原生库（桌面构建产物里的 `quickjs_c_bridge.dll` /
/// `flutter_js_plugin.dll`）。没有库时直接早退，不把整个套件标红。
///
/// 想让它在本地真的跑起来：
/// ```powershell
/// $env:PATH = "$PWD\build\windows\x64\runner\Debug;$env:PATH"
/// $env:FLUTTER_TEST = 'true'
/// flutter test test/search_plugin_quickjs_test.dart
/// ```
void main() {
  test('启用内置搜索插件后，AI 工具真的能拿到搜索结果', () async {
    if (!await QuickJsSandbox.probeAvailability()) {
      // ignore: avoid_print
      print('SKIP: 测试环境没有 QuickJS 原生库');
      return;
    }
    final tempDir = await Directory.systemTemp.createTemp('sf_search_plugin_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    final app = await buildAppState(tempDir.path);
    final manager = PluginManager(appState: app, search: _FakeSearch());
    addTearDown(manager.dispose);

    await manager.install(buildSearchPluginFiles(), source: PluginSource.builtin);
    await manager.grantPermissions('builtin.web_search', <PluginPermission>[
      PluginPermission.network,
      PluginPermission.aiTools,
      PluginPermission.slashCommands,
      PluginPermission.storage,
    ]);

    final err = await manager.enable('builtin.web_search');
    expect(err, isNull, reason: '启用失败：$err');

    // 真实 app 里 home_shell 每 300ms 调一次 pumpAll，这里手动跑一轮，
    // 把 onLoad 排队的 tools.register 取回来。
    await manager.pumpAll();

    expect(manager.hasTools, isTrue, reason: '工具没注册上来（drain 丢队列？）');
    expect(
      manager.buildToolInstructions(),
      contains('web_search'),
      reason: '提示词里没有工具说明',
    );

    // 走一遍真实的工具调用：参数、异步槽位、搜索服务全链路
    final res = await manager.invokeTool(
      'web_search',
      <String, dynamic>{'query': 'flutter windows', 'limit': 3},
    );
    expect(res.ok, isTrue, reason: res.error);
    expect(res.text, contains('Flutter on Windows'));

    // 斜杠命令走同一条 callFunction 解包路径
    final cmd = await manager.runCommand('builtin.web_search', 'search', 'flutter');
    expect(cmd.ok, isTrue, reason: cmd.error);
    expect(cmd.text, contains('Flutter on Windows'));
  });

  test('工具函数拿到的是模型给的参数本身，不是 {args: ...} 包装', () async {
    if (!await QuickJsSandbox.probeAvailability()) {
      // ignore: avoid_print
      print('SKIP: 测试环境没有 QuickJS 原生库');
      return;
    }
    final sandbox = QuickJsSandbox(pluginId: 'builtin.web_search');
    await sandbox.init();
    addTearDown(sandbox.dispose);
    await sandbox.evaluate(buildSearchPluginFiles()['main.js'] as String);

    final call = await sandbox.callFunction('tool_web_search', <String, dynamic>{
      'query': 'flutter windows',
      'limit': 3,
    });
    expect(call.ok, isTrue, reason: call.error);
    expect(call.value, isA<Map>());
    // 拿到 pending 槽位 = query 真的送到了；拿不到就是「必须提供 query 参数」
    expect((call.value as Map)['pending'], isNotNull, reason: '${call.value}');

    final pending = await sandbox.drain();
    expect(pending, hasLength(1));
    expect(pending.first.method, 'search.web');
    expect(pending.first.args['query'], 'flutter windows');
  });
}
