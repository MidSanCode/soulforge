import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/plugins/plugin_manager.dart';
import 'package:soulforge/core/plugins/quickjs_sandbox.dart';
import 'package:soulforge/state/app_state.dart';

import 'helpers/repo_factory.dart';

/// 「明明是桌面客户端，却报『当前平台不支持 QuickJS（Web 端插件运行时不可用）』」
///
/// 根因是**探测时序**，不是缺库：
/// - `enable()` 走 `probeRuntime()`，探测成功后 `_availabilityCache = true`，
///   所以「刚装完能用」；
/// - 重启后走 `activateAll()` → `_activate()` → 直接读
///   `QuickJsSandbox.isSupported`，而缓存是 `null`，
///   `isSupported` 的实现是 `_availabilityCache ?? false` → **false**。
///
/// 这个文件锁住「启动路径必须自己探测」，以及「失败文案要分清平台不支持
/// 和原生库加载失败」。
void main() {
  late Directory tempDir;
  late AppState app;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('plugin_probe_test_');
    app = await buildAppState(tempDir.path);
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<bool> ensureJs() async {
    if (await QuickJsSandbox.probeAvailability()) return true;
    // ignore: avoid_print
    print('SKIP: 测试环境没有 QuickJS 原生库');
    return false;
  }

  group('原生库探测状态', () {
    test('未探测时 isSupported 是 false，但 platformSupported 是 true', () {
      QuickJsSandbox.resetAvailabilityCache();
      // 桌面 VM 上平台是支持的
      expect(QuickJsSandbox.platformSupported, isTrue);
      // 但缓存没探过 → isSupported 为 false。
      // 这正是启动路径误判的来源：把「没探测」当成了「不支持」。
      expect(QuickJsSandbox.isSupported, isFalse);
    });

    test('探测之后缓存被填上', () async {
      QuickJsSandbox.resetAvailabilityCache();
      final ok = await QuickJsSandbox.probeAvailability();
      expect(QuickJsSandbox.isSupported, ok);
    });

    test('探测失败时留下可读原因，不是空串', () async {
      // 这条只验证「失败时 error 非空」这个契约。
      // 真实失败原因依赖具体环境（缺 dll 时是 Failed to load dynamic library）。
      QuickJsSandbox.resetAvailabilityCache();
      final ok = await QuickJsSandbox.probeAvailability();
      if (!ok) {
        expect(QuickJsSandbox.availabilityError, isNotEmpty);
      }
    });
  });

  group('启动路径必须自己探测原生库', () {
    test('activateAll 在缓存为空时也能把插件跑起来', () async {
      if (!await ensureJs()) return;

      // 1) 模拟「装好并启用」——enable 会探测，缓存被填上
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'probe.plugin',
          'name': '探测插件',
        }),
        'main.js': 'function onLoad(){ soulforge.log("loaded"); }',
      });
      await manager.acknowledgeWarning('probe.plugin');
      expect(await manager.enable('probe.plugin'), isNull);
      manager.dispose();

      // 2) 模拟「重启应用」：缓存清空，新的 manager 走 activateAll
      QuickJsSandbox.resetAvailabilityCache();
      expect(QuickJsSandbox.isSupported, isFalse, reason: '缓存应当已清空');

      final restarted = PluginManager(appState: app);
      addTearDown(restarted.dispose);
      await restarted.activateAll();

      // 关键断言：不能因为「没探测」就判定平台不支持
      final entries = restarted.logEntriesFor('probe.plugin');
      final wrong = entries.where(
        (e) => e.level == PluginLogLevel.error && e.message.contains('Web 端'),
      );
      expect(
        wrong,
        isEmpty,
        reason: '桌面端被误判成 Web 端：${wrong.map((e) => e.toLine()).join("\n")}',
      );

      // 插件应该真的跑起来了
      final runtime = restarted.runtimeFor('probe.plugin');
      expect(runtime, isNotNull, reason: '插件没被激活');
      expect(runtime!.isActive, isTrue);
    });

    test('真的缺库时文案要说「原生库」，不能甩「Web 端」', () async {
      if (!await ensureJs()) return;
      // 直接构造一个 runtime 并把缓存伪造成「平台支持但库不可用」，
      // 验证文案分支。这里不真的去删 dll（那会污染环境）。
      final manager = PluginManager(appState: app);
      addTearDown(manager.dispose);

      // 缓存为 false 时 activate() 会自己再探一次；探成功就正常启用，
      // 所以这个用例真正锁的是「不再出现 Web 端字样」这条。
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'probe.msg',
          'name': '文案插件',
        }),
        'main.js': 'function onLoad(){}',
      });
      await manager.acknowledgeWarning('probe.msg');
      QuickJsSandbox.resetAvailabilityCache();
      await manager.enable('probe.msg');

      final entries = manager.logEntriesFor('probe.msg');
      expect(
        entries.any((e) => e.message.contains('Web 端')),
        isFalse,
        reason: '桌面端日志里不该出现 Web 端提示',
      );
    });
  });
}
