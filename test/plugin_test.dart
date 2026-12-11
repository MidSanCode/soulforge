import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/io/app_paths.dart';
import 'package:soulforge/core/plugins/plugin_manifest.dart';
import 'package:soulforge/core/plugins/plugin_manager.dart';
import 'package:soulforge/core/plugins/plugin_permissions.dart';
import 'package:soulforge/core/plugins/quickjs_sandbox.dart';
import 'package:soulforge/core/plugins/search_plugin.dart';
import 'package:soulforge/state/app_state.dart';

import 'helpers/repo_factory.dart';

void main() {
  late Directory tempDir;
  late AppState app;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('plugin_test_');
    app = await buildAppState(tempDir.path);
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// QuickJS 原生库只在完整构建产物里存在。
  /// `flutter test` 的 VM 环境没有它，涉及真实执行的测试据此跳过。
  bool jsRuntimeReady = false;
  setUpAll(() async {
    jsRuntimeReady = await QuickJsSandbox.probeAvailability();
  });

  group('PluginPermission', () {
    test('每个权限都有唯一 id', () {
      final ids = PluginPermission.values.map((p) => p.id).toSet();
      expect(ids.length, PluginPermission.values.length);
    });

    test('危险权限被正确标记', () {
      expect(PluginPermission.network.isDangerous, isTrue);
      expect(PluginPermission.filesystemWrite.isDangerous, isTrue);
      expect(PluginPermission.interceptPrompts.isDangerous, isTrue);
      expect(PluginPermission.runIteration.isDangerous, isTrue);
      expect(PluginPermission.readCharacters.isDangerous, isFalse);
      expect(PluginPermission.tts.isDangerous, isFalse);
    });

    test('风险等级分级', () {
      expect(PluginPermission.network.riskLevel, 2);
      expect(PluginPermission.readChats.riskLevel, 1);
      expect(PluginPermission.tts.riskLevel, 0);
    });

    test('id 与枚举可互相转换', () {
      for (final p in PluginPermission.values) {
        expect(PluginPermissionInfo.fromId(p.id), p);
      }
      expect(PluginPermissionInfo.fromId('not-a-permission'), isNull);
    });

    test('每个权限都有非空的中文说明', () {
      for (final p in PluginPermission.values) {
        expect(p.label.trim(), isNotEmpty);
        expect(p.description.trim(), isNotEmpty);
      }
    });
  });

  group('PluginManifest 信任判定', () {
    PluginManifest make({PluginSource source = PluginSource.local}) => PluginManifest(
          id: 'test.plugin',
          name: '测试',
          source: source,
        );

    test('本地未签名插件需要警告', () {
      expect(make().needsWarning, isTrue);
      expect(make().canEnableSafely, isFalse);
    });

    test('内置插件不需要警告', () {
      final m = make(source: PluginSource.builtin);
      expect(m.needsWarning, isFalse);
      expect(m.canEnableSafely, isTrue);
    });

    test('有签名则不警告', () {
      final m = make()
        ..signature = 'abc'
        ..publicKey = 'pem';
      expect(m.isSigned, isTrue);
      expect(m.needsWarning, isFalse);
    });

    test('AI 生成插件需要强警告', () {
      final m = make(source: PluginSource.aiGenerated);
      expect(m.needsStrongWarning, isTrue);
      expect(m.needsWarning, isTrue);
    });

    test('确认风险后可启用', () {
      final m = make();
      expect(m.canEnableSafely, isFalse);
      m.warningAcknowledged = true;
      expect(m.canEnableSafely, isTrue);
    });

    test('缺少必需权限会被列出', () {
      final m = make()
        ..permissions = <PluginPermission>[
          PluginPermission.readCharacters,
          PluginPermission.network,
        ]
        ..grantedPermissions = <PluginPermission>[PluginPermission.readCharacters];
      expect(m.missingRequiredPermissions, contains(PluginPermission.network));
      expect(m.missingRequiredPermissions.length, 1);
    });

    test('危险权限可被单独列出', () {
      final m = make()
        ..permissions = <PluginPermission>[
          PluginPermission.readCharacters,
          PluginPermission.network,
        ];
      expect(m.dangerousPermissions, contains(PluginPermission.network));
      expect(m.dangerousPermissions, isNot(contains(PluginPermission.readCharacters)));
    });

    test('序列化往返保持权限与来源', () {
      final m = make(source: PluginSource.remote)
        ..permissions = <PluginPermission>[PluginPermission.network]
        ..optionalPermissions = <PluginPermission>[PluginPermission.tts]
        ..grantedPermissions = <PluginPermission>[PluginPermission.network]
        ..commands = <PluginCommand>[
          PluginCommand(name: 'do', description: '做事', usage: '/do'),
        ];
      final restored = PluginManifest.fromJson(
        jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>,
      );
      expect(restored.id, m.id);
      expect(restored.source, PluginSource.remote);
      expect(restored.permissions, contains(PluginPermission.network));
      expect(restored.optionalPermissions, contains(PluginPermission.tts));
      expect(restored.grantedPermissions, contains(PluginPermission.network));
      expect(restored.commands.first.name, 'do');
    });
  });

  group('PluginPermissionGuard 权限守卫', () {
    test('未授权时抛异常', () {
      final guard = PluginPermissionGuard(
        pluginId: 'p',
        granted: <PluginPermission>[],
        declared: <PluginPermission>[PluginPermission.readCharacters],
      );
      expect(
        () => guard.require(PluginPermission.readCharacters),
        throwsA(isA<PluginPermissionException>()),
      );
    });

    test('已授权时通过', () {
      final guard = PluginPermissionGuard(
        pluginId: 'p',
        granted: <PluginPermission>[PluginPermission.readCharacters],
        declared: <PluginPermission>[PluginPermission.readCharacters],
      );
      expect(() => guard.require(PluginPermission.readCharacters), returnsNormally);
      expect(guard.has(PluginPermission.readCharacters), isTrue);
      expect(guard.has(PluginPermission.network), isFalse);
    });

    test('requireAll 在任一缺失时抛错', () {
      final guard = PluginPermissionGuard(
        pluginId: 'p',
        granted: <PluginPermission>[PluginPermission.readCharacters],
        declared: <PluginPermission>[
          PluginPermission.readCharacters,
          PluginPermission.network,
        ],
      );
      expect(
        () => guard.requireAll(<PluginPermission>[
          PluginPermission.readCharacters,
          PluginPermission.network,
        ]),
        throwsA(isA<PluginPermissionException>()),
      );
    });

    test('拒绝信息包含权限说明', () {
      final msg = PluginPermissionGuard.denialMessage('my.plugin', PluginPermission.network);
      expect(msg, contains('my.plugin'));
      expect(msg, contains('访问网络'));
    });
  });

  group('PluginStore 安装与校验', () {
    test('缺少 plugin.json 时安装失败', () async {
      final result = await app.plugins.installFromFiles(<String, dynamic>{
        'main.js': 'var a = 1;',
      });
      expect(result.ok, isFalse);
      expect(result.message, contains('plugin.json'));
    });

    test('非法 id 被拒绝', () async {
      final result = await app.plugins.installFromFiles(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{'id': '带中文的id', 'name': 'x'}),
      });
      expect(result.ok, isFalse);
      expect(result.message, contains('id'));
    });

    test('路径穿越被拒绝', () async {
      final result = await app.plugins.installFromFiles(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'evil.plugin',
          'name': '恶意',
          'entry': '../../etc/passwd',
        }),
      });
      expect(result.ok, isFalse);
      expect(result.message, contains('穿越'));
    });

    test('API 版本过高被拒绝', () async {
      final result = await app.plugins.installFromFiles(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'future.plugin',
          'name': '未来',
          'api_version': 99,
        }),
      });
      expect(result.ok, isFalse);
      expect(result.message, contains('API'));
    });

    test('超时设置越界被拒绝', () async {
      final result = await app.plugins.installFromFiles(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'slow.plugin',
          'name': '慢',
          'timeout_ms': 999999,
        }),
      });
      expect(result.ok, isFalse);
      expect(result.message, contains('timeout_ms'));
    });

    test('命令名不合法被拒绝', () async {
      final result = await app.plugins.installFromFiles(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'cmd.plugin',
          'name': '命令',
          'commands': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'BAD NAME'},
          ],
        }),
      });
      expect(result.ok, isFalse);
      expect(result.message, contains('命令名'));
    });

    test('合法插件安装成功并落盘', () async {
      final result = await app.plugins.installFromFiles(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'good.plugin',
          'name': '好插件',
          'version': '2.1.0',
          'permissions': <String>['read:characters'],
        }),
        'main.js': 'function onLoad(){ soulforge.log("hi"); }',
      });
      expect(result.ok, isTrue);
      expect(result.manifest!.id, 'good.plugin');
      expect(result.manifest!.version, '2.1.0');

      final dir = AppPaths.joinPath(tempDir.path, 'plugins/good.plugin');
      expect(File(AppPaths.joinPath(dir, 'plugin.json')).existsSync(), isTrue);
      expect(File(AppPaths.joinPath(dir, 'main.js')).existsSync(), isTrue);
    });

    test('重复安装保留授权与开关状态', () async {
      await app.plugins.installFromFiles(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'update.plugin',
          'name': '可更新',
          'permissions': <String>['read:characters'],
        }),
        'main.js': 'var v = 1;',
      });

      var manifest = (await app.plugins.loadAll()).first;
      manifest
        ..grantedPermissions = <PluginPermission>[PluginPermission.readCharacters]
        ..enabled = true
        ..warningAcknowledged = true;
      await app.plugins.save(manifest);

      final result = await app.plugins.installFromFiles(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'update.plugin',
          'name': '可更新',
          'version': '2.0.0',
          'permissions': <String>['read:characters'],
        }),
        'main.js': 'var v = 2;',
      });

      expect(result.ok, isTrue);
      expect(result.isUpdate, isTrue);
      expect(result.manifest!.version, '2.0.0');
      expect(result.manifest!.enabled, isTrue);
      expect(result.manifest!.grantedPermissions, contains(PluginPermission.readCharacters));
      expect(result.manifest!.warningAcknowledged, isTrue);
    });

    test('删除插件移除目录', () async {
      await app.plugins.installFromFiles(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{'id': 'del.plugin', 'name': '删'}),
        'main.js': 'var a=1;',
      });
      await app.plugins.delete('del.plugin');
      final all = await app.plugins.loadAll();
      expect(all.any((p) => p.id == 'del.plugin'), isFalse);
    });

    test('插件私有存储读写', () async {
      await app.plugins.installFromFiles(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{'id': 'data.plugin', 'name': '数据'}),
      });
      await app.plugins.writeData('data.plugin', 'config', <String, dynamic>{'a': 1});
      final value = await app.plugins.readData('data.plugin', 'config');
      expect(value, isA<Map>());
      expect((value as Map)['a'], 1);

      final keys = await app.plugins.listDataKeys('data.plugin');
      expect(keys, contains('config'));

      await app.plugins.deleteData('data.plugin', 'config');
      expect(await app.plugins.readData('data.plugin', 'config'), isNull);
    });
  });

  group('QuickJS 沙箱', () {
    test('支持性判断与平台一致', () {
      // 单元测试运行在 VM 上，不是 Web
      expect(QuickJsSandbox.platformSupported, isTrue);
    });

    test('未初始化时 isReady 为 false', () {
      final sandbox = QuickJsSandbox(pluginId: 'test');
      expect(sandbox.isReady, isFalse);
      sandbox.dispose();
    });

    test('原生库可用性探测返回确定值', () async {
      final available = await QuickJsSandbox.probeAvailability();
      expect(available, isA<bool>());
      expect(QuickJsSandbox.isSupported, available);
    });

    test('执行简单脚本并取回结果', () async {
      final sandbox = QuickJsSandbox(pluginId: 'test');
      await sandbox.init();
      final result = await sandbox.evaluate('1 + 1');
      expect(result.ok, isTrue);
      expect(result.value, 2);
      sandbox.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('脚本错误被捕获而不抛出', () async {
      final sandbox = QuickJsSandbox(pluginId: 'test');
      await sandbox.init();
      final result = await sandbox.evaluate('throw new Error("boom")');
      expect(result.ok, isFalse);
      expect(result.error, contains('boom'));
      sandbox.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('console.log 被收集为日志', () async {
      final sandbox = QuickJsSandbox(pluginId: 'test');
      await sandbox.init();
      await sandbox.evaluate('console.log("hello from plugin")');
      expect(sandbox.logs.any((l) => l.contains('hello from plugin')), isTrue);
      sandbox.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('调用 JS 函数并传参', () async {
      final sandbox = QuickJsSandbox(pluginId: 'test');
      await sandbox.init();
      await sandbox.evaluate('function greet(args){ return {msg: "hi " + args.name}; }');
      final result = await sandbox.callFunction('greet', <String, dynamic>{'name': 'world'});
      expect(result.ok, isTrue);
      expect((result.value as Map)['msg'], 'hi world');
      sandbox.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('调用未定义函数返回失败', () async {
      final sandbox = QuickJsSandbox(pluginId: 'test');
      await sandbox.init();
      final result = await sandbox.callFunction('doesNotExist');
      expect(result.ok, isFalse);
      expect(result.error, contains('未定义'));
      sandbox.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('异步调用队列可被取出并回填结果', () async {
      final sandbox = QuickJsSandbox(pluginId: 'test');
      await sandbox.init();

      // 插件侧发起一个异步调用
      await sandbox.evaluate('''
var __captured = null;
var id = soulforge.api.call('test.method', {a: 1}, function(r){ __captured = r; });
''');

      final calls = await sandbox.drain();
      expect(calls.length, 1);
      expect(calls.first.method, 'test.method');
      expect(calls.first.args['a'], 1);

      await sandbox.resolve(calls.first.id, <String, dynamic>{'ok': true});
      final captured = await sandbox.evaluate('JSON.stringify(__captured)');
      expect(captured.value.toString(), contains('true'));
      sandbox.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('沙箱不注入 fetch（网络必须走宿主 API）', () async {
      final sandbox = QuickJsSandbox(pluginId: 'test');
      await sandbox.init();
      final result = await sandbox.evaluate('typeof fetch');
      expect(result.value.toString(), 'undefined');
      sandbox.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('dispose 后不可用', () async {
      final sandbox = QuickJsSandbox(pluginId: 'test');
      await sandbox.init();
      sandbox.dispose();
      expect(sandbox.isReady, isFalse);
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);
  });

  group('内置搜索插件', () {
    test('同时声明 web_search 与 github_search', () {
      final files = buildSearchPluginFiles(id: 'builtin.web_search');
      final manifest = PluginManifest.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(files['plugin.json'] as String) as Map,
        ),
      );
      final names = manifest.tools.map((t) => t.name).toList();
      expect(names, containsAll(<String>['web_search', 'github_search']));
      // 命令也要在清单里，否则 /gh 打不出来
      expect(manifest.commands.map((c) => c.name), contains('gh'));
      expect(files['main.js'], contains('search.github'));
    });

    test('版本变旧时自动升级，没装过的不会被装上', () async {
      final manager = PluginManager(appState: app);

      // 先什么都不装：升级器不能替用户做决定
      await manager.upgradeBuiltinPlugins();
      expect(app.pluginById('builtin.web_search'), isNull);

      final files = buildSearchPluginFiles(id: 'builtin.web_search');
      final manifestJson =
          jsonDecode(files['plugin.json'] as String) as Map<String, dynamic>;
      final old = Map<String, dynamic>.from(manifestJson)..['version'] = '0.9.0';
      await manager.install(
        <String, dynamic>{
          'plugin.json': jsonEncode(old),
          'main.js': files['main.js'],
        },
        source: PluginSource.builtin,
      );
      expect(app.pluginById('builtin.web_search')!.version, '0.9.0');

      await manager.upgradeBuiltinPlugins();

      final after = app.pluginById('builtin.web_search')!;
      expect(after.version, manifestJson['version']);
      expect(after.version, isNot('0.9.0'));
      manager.dispose();
    });
  });

  group('PluginManager', () {
    test('未确认风险的插件无法启用', () async {
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'unsafe.plugin',
          'name': '未验证',
          'permissions': <String>['read:characters'],
        }),
        'main.js': 'function onLoad(){}',
      });

      // 未授权、未确认
      final error = await manager.enable('unsafe.plugin');
      expect(error, isNotNull);
      expect(error, contains('确认风险'));
      manager.dispose();
    });

    test('确认风险且授权后可启用', () async {
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'ok.plugin',
          'name': '可用',
          'permissions': <String>['read:characters'],
        }),
        'main.js': 'function onLoad(){ soulforge.log("loaded"); }',
      });

      await manager.acknowledgeWarning('ok.plugin');
      await manager.grantPermissions(
        'ok.plugin',
        <PluginPermission>[PluginPermission.readCharacters],
      );

      final error = await manager.enable('ok.plugin');
      expect(error, isNull);

      final plugin = app.pluginById('ok.plugin');
      expect(plugin!.enabled, isTrue);
      expect(manager.runtimeFor('ok.plugin')?.isActive, isTrue);

      await manager.disable('ok.plugin');
      expect(app.pluginById('ok.plugin')!.enabled, isFalse);
      manager.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('缺少必需权限时启用被拒绝', () async {
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'need.plugin',
          'name': '缺权限',
          'permissions': <String>['read:characters', 'network'],
        }),
        'main.js': 'function onLoad(){}',
      });
      await manager.acknowledgeWarning('need.plugin');
      await manager.grantPermissions(
        'need.plugin',
        <PluginPermission>[PluginPermission.readCharacters],
      );

      final error = await manager.enable('need.plugin');
      expect(error, isNotNull);
      expect(error, contains('必需权限'));
      manager.dispose();
    });

    test('入口脚本不存在时启用失败', () async {
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'noentry.plugin',
          'name': '无入口',
          'entry': 'missing.js',
        }),
      });
      await manager.acknowledgeWarning('noentry.plugin');
      final error = await manager.enable('noentry.plugin');
      expect(error, isNotNull);
      manager.dispose();
    });

    test('斜杠命令可执行并返回文本', () async {
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'cmd.plugin',
          'name': '命令插件',
          'permissions': <String>['read:characters'],
          'commands': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'ping', 'description': '测试'},
          ],
        }),
        'main.js': '''
function onLoad(){}
function command_ping(args){
  var chars = soulforge.api.readSync('characters.list', {});
  return { text: '角色数 ' + chars.length };
}
''',
      });
      await manager.acknowledgeWarning('cmd.plugin');
      await manager.grantPermissions(
        'cmd.plugin',
        <PluginPermission>[PluginPermission.readCharacters],
      );
      final error = await manager.enable('cmd.plugin');
      expect(error, isNull);

      final result = await manager.runCommand('cmd.plugin', 'ping', '');
      expect(result.ok, isTrue);
      expect(result.text, contains('角色数'));

      manager.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('未声明的命令无法执行', () async {
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'nocmd.plugin',
          'name': '无命令',
        }),
        'main.js': 'function onLoad(){}',
      });
      await manager.acknowledgeWarning('nocmd.plugin');
      await manager.enable('nocmd.plugin');

      final result = await manager.runCommand('nocmd.plugin', 'anything', '');
      expect(result.ok, isFalse);
      expect(result.error, contains('未声明'));
      manager.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('示例插件可以安装并启用', () async {
      final manager = PluginManager(appState: app);
      final files = buildExamplePluginFiles(id: 'example.test');
      final install = await manager.install(files, source: PluginSource.builtin);
      expect(install.ok, isTrue);

      await manager.grantPermissions(
        'example.test',
        <PluginPermission>[
          PluginPermission.readCharacters,
          PluginPermission.storage,
          PluginPermission.notifications,
        ],
      );
      final error = await manager.enable('example.test');
      expect(error, isNull);
      expect(manager.runtimeFor('example.test')?.isActive, isTrue);
      manager.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('卸载后插件与运行时都被清理', () async {
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'rm.plugin',
          'name': '待卸载',
        }),
        'main.js': 'function onLoad(){}',
      });
      await manager.acknowledgeWarning('rm.plugin');
      await manager.enable('rm.plugin');
      expect(manager.runtimeFor('rm.plugin'), isNotNull);

      await manager.uninstall('rm.plugin');
      expect(app.pluginById('rm.plugin'), isNull);
      expect(manager.runtimeFor('rm.plugin'), isNull);
      manager.dispose();
    }, skip: !jsRuntimeReady ? '测试环境无 QuickJS 原生库' : null);

    test('运行时不可用时给出明确提示', () async {
      final manager = PluginManager(appState: app);
      await manager.install(<String, dynamic>{
        'plugin.json': jsonEncode(<String, dynamic>{
          'id': 'nort.plugin',
          'name': '无运行时',
        }),
        'main.js': 'function onLoad(){}',
      });
      await manager.acknowledgeWarning('nort.plugin');
      final error = await manager.enable('nort.plugin');
      if (jsRuntimeReady) {
        expect(error, isNull);
      } else {
        expect(error, contains('QuickJS'));
        expect(app.pluginById('nort.plugin')!.enabled, isFalse);
      }
      manager.dispose();
    });
  });

  group('斜杠命令名归一化', () {
    // 回归：聊天页解析出来的命令是带斜杠的（`/search`），而清单里存的是
    // `search`。以前直接拿 `/search` 去比对，永远匹配不上，表现是
    // 「插件装了但提示未知命令」。
    test('去掉前导斜杠', () {
      expect(PluginManager.stripCommandPrefix('/search'), 'search');
      expect(PluginManager.stripCommandPrefix('search'), 'search');
      expect(PluginManager.stripCommandPrefix('  //search  '), 'search');
    });

    test('带插件前缀的写法保留冒号结构', () {
      final bare = PluginManager.stripCommandPrefix('/builtin.web_search:search');
      expect(bare, 'builtin.web_search:search');
      expect(bare.split(':'), <String>['builtin.web_search', 'search']);
    });

    test('空串与只有斜杠时不炸', () {
      expect(PluginManager.stripCommandPrefix(''), '');
      expect(PluginManager.stripCommandPrefix('/'), '');
      expect(PluginManager.stripCommandPrefix('///'), '');
    });
  });

  group('插件宿主 API 权限校验', () {
    test('未授权调用 listCharacters 抛权限异常', () async {
      final manifest = PluginManifest(
        id: 'guard.plugin',
        name: '守卫测试',
        source: PluginSource.builtin,
      );
      // 通过 manager 安装以获得 host 依赖；这里直接验证 guard 行为
      final guard = PluginPermissionGuard.fromManifest(manifest);
      expect(
        () => guard.require(PluginPermission.readCharacters),
        throwsA(isA<PluginPermissionException>()),
      );
    });
  });

  group('callFunction 返回值解包', () {
    test('对象形态：取出 __sf_result 里的字符串', () {
      // 这是 /search 报「函数返回不可序列化」的现场：
      // evaluate 的 _normalize 已经把 JSON 文本解成 Map，
      // 老代码又对 Map.toString() 做 jsonDecode，必然失败。
      final result = unwrapCallResult(<String, dynamic>{
        '__sf_result': '没有找到与「测试」相关的结果。',
      });
      expect(result.ok, isTrue);
      expect(result.value, '没有找到与「测试」相关的结果。');
    });

    test('对象形态：嵌套对象原样取出', () {
      final result = unwrapCallResult(<String, dynamic>{
        '__sf_result': <String, dynamic>{'pending': 'slot_1'},
      });
      expect(result.ok, isTrue);
      expect((result.value as Map)['pending'], 'slot_1');
    });

    test('__sf_result 为 null 时也算成功', () {
      final result = unwrapCallResult(<String, dynamic>{'__sf_result': null});
      expect(result.ok, isTrue);
      expect(result.value, isNull);
    });

    test('字符串形态：再解析一次 JSON 文本', () {
      final result = unwrapCallResult('{"__sf_result":"结果文本"}');
      expect(result.ok, isTrue);
      expect(result.value, '结果文本');
    });

    test('没有包装层时原样返回', () {
      final result = unwrapCallResult(<String, dynamic>{'text': 'hi'});
      expect(result.ok, isTrue);
      expect((result.value as Map)['text'], 'hi');
    });

    test('非法 JSON 文本报出可读错误', () {
      final result = unwrapCallResult('{not json}');
      expect(result.ok, isFalse);
      expect(result.error, contains('不是合法 JSON'));
    });

    test('纯文本不当作 JSON 解析', () {
      final result = unwrapCallResult('普通一段话');
      expect(result.ok, isTrue);
      expect(result.value, '普通一段话');
    });
  });
}
