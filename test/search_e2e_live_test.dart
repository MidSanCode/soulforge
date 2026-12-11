import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/plugins/plugin_manifest.dart';
import 'package:soulforge/core/plugins/plugin_manager.dart';
import 'package:soulforge/core/plugins/quickjs_sandbox.dart';
import 'package:soulforge/core/plugins/search_plugin.dart';
import 'package:soulforge/core/search/search_service.dart';

import 'helpers/repo_factory.dart';

/// 端到端：真实插件 + 真实 Tavily 网络请求。
///
/// 这条链路覆盖了本次改动的全部环节：
/// 插件注册工具 → 模型参数 → 异步槽位 → 宿主 search.web
/// → Tavily 免密钥请求 → 解析 → 格式化给模型。
///
/// ```powershell
/// $env:SF_LIVE_SEARCH='1'; flutter test test/search_e2e_live_test.dart
/// ```
void main() {
  final live = Platform.environment['SF_LIVE_SEARCH'] == '1';

  test('真实 Tavily：插件工具 web_search 端到端返回结果', () async {
    if (!await QuickJsSandbox.probeAvailability()) {
      // ignore: avoid_print
      print('SKIP: 测试环境没有 QuickJS 原生库');
      return;
    }
    final tempDir = await Directory.systemTemp.createTemp('sf_e2e_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    final app = await buildAppState(tempDir.path);
    // 真实 SearchService，指向 Tavily 免密钥
    final search = SearchService(
      configResolver: () => SearchConfig(
        backend: SearchBackend.tavily,
        timeoutSeconds: 30,
      ),
    );
    addTearDown(search.dispose);

    final manager = PluginManager(appState: app, search: search);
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
    await manager.pumpAll();

    expect(manager.hasTools, isTrue);

    // 真实网络调用
    final res = await manager.invokeTool(
      'web_search',
      <String, dynamic>{'query': 'Flutter Windows', 'limit': 3},
    );

    // ignore: avoid_print
    print('\n===== 插件工具真实返回 =====');
    // ignore: avoid_print
    print('ok=${res.ok}');
    // ignore: avoid_print
    print(res.ok ? res.text : 'error: ${res.error}');
    // ignore: avoid_print
    print('===== 结束 =====\n');

    expect(res.ok, isTrue, reason: res.error);
    expect(res.text, contains('http'));
    // 模型看到的是「讲人话」的文本，不是原始 JSON
    expect(res.text, isNot(contains('"results"')));

    // 斜杠命令走同一条链路
    final cmd = await manager.runCommand('builtin.web_search', 'search', 'Flutter');
    expect(cmd.ok, isTrue, reason: cmd.error);
    expect(cmd.text, contains('http'));
  }, skip: live ? null : '需要外网与 QuickJS：设 SF_LIVE_SEARCH=1 才跑');
}
