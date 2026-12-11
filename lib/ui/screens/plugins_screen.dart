import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/plugins/plugin_log.dart';
import '../../core/plugins/plugin_manager.dart';
import '../../core/plugins/plugin_manifest.dart';
import '../../core/plugins/plugin_store.dart';
import '../../core/plugins/search_plugin.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 插件管理界面。
///
/// 安全相关的 UI 约定：
/// - 未验证插件在列表里带红色标记；
/// - 首次启用必须经过**强提示弹窗**，明确写出后果由用户自负；
/// - 权限逐项列出，危险权限单独标红。
class PluginsScreen extends StatefulWidget {
  const PluginsScreen({super.key, required this.appState, required this.manager});

  final AppState appState;
  final PluginManager manager;

  @override
  State<PluginsScreen> createState() => _PluginsScreenState();
}

class _PluginsScreenState extends State<PluginsScreen> {
  bool _busy = false;

  PluginManager get manager => widget.manager;
  AppState get app => widget.appState;

  @override
  Widget build(BuildContext context) {
    // 跟着 AppState 重建：插件可能在别处（设置页 / 插件自己）被装上或删掉，
    // 只在本地 setState 的话计数会一直停在打开这一页时的数字。
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) => _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('插件'),
        actions: <Widget>[
          IconButton(
            tooltip: '安装示例插件',
            onPressed: _busy ? null : _installExample,
            icon: const Icon(Icons.science_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: <Widget>[
          _runtimeBanner(),
          const SizedBox(height: 12),
          // 三个按钮在窄屏上放不下一行，用 Wrap 自动换行
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: <Widget>[
              ElevatedButton.icon(
                onPressed: _busy ? null : _importPluginFile,
                icon: const Icon(Icons.upload_file, size: 16),
                label: const Text('从文件安装'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _installExample,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('安装示例'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _installInterceptorExample,
                icon: const Icon(Icons.filter_alt_outlined, size: 16),
                label: const Text('安装拦截器示例'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _installSearchPlugin,
                icon: const Icon(Icons.travel_explore, size: 16),
                label: const Text('安装联网搜索'),
              ),
            ],
          ),
          if (manager.problems.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            _problemCard(),
          ],
          const SizedBox(height: 16),
          SectionHeader('已安装（${manager.installedCount}）· 已启用 ${manager.enabledCount}'),
          if (manager.plugins.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text(
                '还没有安装插件。\n\n'
                '插件用 JavaScript 编写，运行在 QuickJS 沙箱里，\n'
                '只能做你明确授权的事情（读角色、发网络请求、朗读文本等）。',
                style: TextStyle(fontSize: 12, color: SoulForgeTheme.ash, height: 1.7),
              ),
            )
          else
            for (final plugin in manager.plugins) _pluginCard(plugin),
        ],
      ),
    );
  }

  /// 「装了但读不出来」的目录。
  ///
  /// 不静默跳过：磁盘上有三个目录、界面只显示两个，用户第一反应是
  /// 「数目不对」。把目录名和原因摊开，他能自己判断是删掉还是修。
  Widget _problemCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: SoulForgeTheme.blood.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: SoulForgeTheme.blood.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.folder_off_outlined, size: 16, color: SoulForgeTheme.blood),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '有 ${manager.problems.length} 个插件目录读不出来（不计入已安装）',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600, color: SoulForgeTheme.blood),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final problem in manager.problems)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'plugins/${problem.dir} — ${problem.reason}',
                      style: const TextStyle(
                          fontSize: 11, height: 1.5, color: Color(0xFFE0C4C4)),
                    ),
                  ),
                  IconButton(
                    tooltip: '删掉这个目录',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.delete_outline, size: 16),
                    onPressed: _busy ? null : () => _forgetDir(problem.dir),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _forgetDir(String dir) async {
    final ok = await confirmDialog(
      context,
      title: '删除插件目录',
      message: '确定删掉 plugins/$dir 吗？这个目录读不出来，删掉不影响其它插件。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await manager.forgetBrokenDir(dir);
      if (mounted) showSnack(context, '已删除 plugins/$dir');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _runtimeBanner() {
    if (manager.runtimeSupported) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: SoulForgeTheme.ember.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: SoulForgeTheme.ember.withValues(alpha: 0.35)),
      ),
      child: const Row(
        children: <Widget>[
          Icon(Icons.info_outline, size: 16, color: SoulForgeTheme.ember),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              '当前平台（Web）不支持 QuickJS，插件只能安装和管理，无法运行。\n'
              '请使用 Windows / Android 客户端获得完整插件能力。',
              style: TextStyle(fontSize: 11, height: 1.5, color: SoulForgeTheme.ember),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pluginCard(PluginManifest plugin) {
    final runtime = manager.runtimeFor(plugin.id);
    final active = runtime?.isActive ?? false;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: SoulForgeTheme.coalLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: plugin.needsWarning && !plugin.warningAcknowledged
              ? SoulForgeTheme.blood.withValues(alpha: 0.5)
              : const Color(0xFF2A3040),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              plugin.name,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          _badge(plugin.source.label,
                              plugin.source.isTrusted ? SoulForgeTheme.mint : SoulForgeTheme.ember),
                          if (plugin.needsWarning)
                            _badge('未验证', SoulForgeTheme.blood),
                          if (active) _badge('运行中', SoulForgeTheme.mint),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'v${plugin.version}${plugin.author.isEmpty ? "" : " · ${plugin.author}"}'
                        ' · ${plugin.id}',
                        style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: plugin.enabled,
                  onChanged: _busy ? null : (v) => _toggle(plugin, v),
                ),
              ],
            ),
            if (plugin.description.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(plugin.description,
                  style: const TextStyle(fontSize: 11, height: 1.5, color: SoulForgeTheme.ash)),
            ],
            if (plugin.allPermissions.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              const Text('权限',
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: SoulForgeTheme.ember)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: plugin.allPermissions.map((p) {
                  final granted = plugin.grantedPermissions.contains(p);
                  final color = !granted
                      ? SoulForgeTheme.ash
                      : p.isDangerous
                          ? SoulForgeTheme.blood
                          : SoulForgeTheme.mint;
                  return Tooltip(
                    message: p.description,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: color.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        '${granted ? "" : "未授权 · "}${p.label}',
                        style: TextStyle(fontSize: 9, color: color),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
            if (plugin.commands.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                '命令：${plugin.commands.map((c) => "/${c.name}").join("  ")}',
                style: const TextStyle(fontSize: 10, color: SoulForgeTheme.soulSoft),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              children: <Widget>[
                TextButton(
                  onPressed: _busy ? null : () => _showPermissions(plugin),
                  child: const Text('授权管理', style: TextStyle(fontSize: 11)),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _showLogs(plugin),
                  child: const Text('日志', style: TextStyle(fontSize: 11)),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _uninstall(plugin),
                  child: const Text('卸载',
                      style: TextStyle(fontSize: 11, color: SoulForgeTheme.blood)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      margin: const EdgeInsets.only(left: 4),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(text, style: TextStyle(fontSize: 8, color: color, fontWeight: FontWeight.w600)),
    );
  }

  // ---------- 操作 ----------

  Future<void> _toggle(PluginManifest plugin, bool enable) async {
    if (!enable) {
      await manager.disable(plugin.id);
      setState(() {});
      return;
    }

    // 未验证插件：必须先弹强警告
    if (plugin.needsWarning && !plugin.warningAcknowledged) {
      final accepted = await _showUnverifiedWarning(plugin);
      if (!accepted) return;
      await manager.acknowledgeWarning(plugin.id);
    }

    // 缺权限则先授权
    if (plugin.missingRequiredPermissions.isNotEmpty) {
      final granted = await _showPermissionDialog(plugin);
      if (granted == null) return;
      await manager.grantPermissions(plugin.id, granted);
    }

    setState(() => _busy = true);
    final error = await manager.enable(plugin.id);
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) {
      showSnack(context, error, error: true);
    } else {
      showSnack(context, '已启用「${plugin.name}」');
    }
    setState(() {});
  }

  /// 未验证插件的强提示。
  ///
  /// 文案刻意直白：说清风险、说清后果、不提供「不要再提醒」这类弱化选项。
  Future<bool> _showUnverifiedWarning(PluginManifest plugin) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: <Widget>[
            const Icon(Icons.warning_amber_rounded, color: SoulForgeTheme.blood),
            const SizedBox(width: 8),
            const Expanded(child: Text('未经验证的插件')),
          ],
        ),
        content: SizedBox(
          width: dialogWidth(context, 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '「${plugin.name}」v${plugin.version} 没有可验证的开发者签名，'
                '来源是「${plugin.source.label}」。',
                style: const TextStyle(fontSize: 13, height: 1.6),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: SoulForgeTheme.blood.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: SoulForgeTheme.blood.withValues(alpha: 0.4)),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('这意味着：',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: SoulForgeTheme.blood)),
                    SizedBox(height: 6),
                    Text(
                      '· 没有人审核过这段代码\n'
                      '· 它可能包含恶意行为，或被第三方篡改\n'
                      '· 它申请的权限会真的生效，包括读写你的角色和对话、\n'
                      '  访问网络、修改设置\n'
                      '· 如果它损坏或泄露了你的数据，无法追责，也无法自动恢复',
                      style: TextStyle(fontSize: 11.5, height: 1.7),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                '只有在你信任这个插件的来源时才继续。\n'
                '启用后，因该插件造成的一切后果由你自行承担。',
                style: TextStyle(
                    fontSize: 12, height: 1.6, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消（推荐）'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: SoulForgeTheme.blood,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('我已知悉风险，仍然启用'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  /// 权限勾选对话框。返回 null 表示取消。
  Future<List<PluginPermission>?> _showPermissionDialog(PluginManifest plugin) async {
    // 默认全选必需权限，已授权的可选权限也保持勾选
    final selected = <PluginPermission>{...plugin.grantedPermissions, ...plugin.permissions};

    final result = await showDialog<List<PluginPermission>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final missing = plugin.permissions.where((p) => !selected.contains(p)).toList();
          return AlertDialog(
            title: Text('授权「${plugin.name}」'),
            content: SizedBox(
              width: dialogWidth(context, 560),
              height: dialogHeight(context, 420),
              child: ListView(
                children: <Widget>[
                  const Text(
                    '必需权限（取消勾选将无法启用）：',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: SoulForgeTheme.ember),
                  ),
                  for (final p in plugin.permissions)
                    CheckboxListTile(
                      dense: true,
                      value: selected.contains(p),
                      title: Row(
                        children: <Widget>[
                          Flexible(child: Text(p.label, style: const TextStyle(fontSize: 12))),
                          if (p.isDangerous) ...<Widget>[
                            const SizedBox(width: 6),
                            const Icon(Icons.warning_amber_rounded,
                                size: 13, color: SoulForgeTheme.blood),
                          ],
                        ],
                      ),
                      subtitle: Text(p.description,
                          style: const TextStyle(fontSize: 10, height: 1.4)),
                      onChanged: (v) => setLocal(() {
                        if (v == true) {
                          selected.add(p);
                        } else {
                          selected.remove(p);
                        }
                      }),
                    ),
                  if (plugin.optionalPermissions.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    const Text(
                      '可选权限（不授权插件也能运行，部分功能受限）：',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: SoulForgeTheme.ash),
                    ),
                    for (final p in plugin.optionalPermissions)
                      CheckboxListTile(
                        dense: true,
                        value: selected.contains(p),
                        title: Text(p.label, style: const TextStyle(fontSize: 12)),
                        subtitle: Text(p.description,
                            style: const TextStyle(fontSize: 10, height: 1.4)),
                        onChanged: (v) => setLocal(() {
                          if (v == true) {
                            selected.add(p);
                          } else {
                            selected.remove(p);
                          }
                        }),
                      ),
                  ],
                  if (missing.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(
                      '还有 ${missing.length} 个必需权限未勾选',
                      style: const TextStyle(fontSize: 11, color: SoulForgeTheme.blood),
                    ),
                  ],
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              ElevatedButton(
                onPressed: missing.isEmpty ? () => Navigator.pop(ctx, selected.toList()) : null,
                child: const Text('保存授权'),
              ),
            ],
          );
        },
      ),
    );
    return result;
  }

  Future<void> _showPermissions(PluginManifest plugin) async {
    final granted = await _showPermissionDialog(plugin);
    if (granted == null) return;
    await manager.grantPermissions(plugin.id, granted);
    // 权限变化后需要重启插件让守卫生效
    if (plugin.enabled) {
      await manager.disable(plugin.id);
      final error = await manager.enable(plugin.id);
      if (error != null && mounted) showSnack(context, error, error: true);
    }
    if (mounted) setState(() {});
  }

  /// 插件日志。
  ///
  /// 以前这里只有一段 `SelectableText(logs.join('\n'))`，问题是：
  /// 1. 插件没在运行时永远显示「暂无日志」，用户不知道是没日志还是没跑；
  /// 2. 日志全是纯文本，报错混在一堆 info 里翻不出来；
  /// 3. 想反馈问题只能自己手动框选。
  /// 现在给分级筛选、复制全部、清空，并且把「插件未运行」和「真的没输出」
  /// 分开说清楚。
  Future<void> _showLogs(PluginManifest plugin) async {
    final entries = manager.logEntriesFor(plugin.id);
    final hasRuntime = manager.hasLogsFor(plugin.id);

    if (!hasRuntime) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('「${plugin.name}」日志'),
          content: SizedBox(
            width: dialogWidth(context, 520),
            child: Text(
              plugin.enabled
                  ? '插件开关是打开的，但运行时还没起来，所以还没有日志。\n\n'
                      '常见原因：\n'
                      '· QuickJS 原生库缺失（Web 端 / flutter test 环境没有）；\n'
                      '· 上次启用失败，失败原因需要重新触发一次才会记录。\n\n'
                      '关掉开关再打开一次，加载过程和失败原因都会写进日志。'
                  : '插件当前未启用，没有运行日志。\n\n'
                      '打开开关后，加载过程、工具调用、宿主报错都会记在这里。',
              style: const TextStyle(fontSize: 12, height: 1.6),
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
          ],
        ),
      );
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => _PluginLogDialog(
        pluginName: plugin.name,
        entries: entries,
      ),
    );
  }

  Future<void> _uninstall(PluginManifest plugin) async {
    final ok = await confirmDialog(
      context,
      title: '卸载插件',
      message: '将删除「${plugin.name}」及其全部数据（包括插件保存的存储）。\n'
          '此操作不可撤销。',
      confirmLabel: '卸载',
      destructive: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    await manager.uninstall(plugin.id);
    if (mounted) {
      setState(() => _busy = false);
      showSnack(context, '已卸载「${plugin.name}」');
    }
  }

  /// 内置示例插件用固定 id，重复点击不产生第二份（理由见 [_installSearchPlugin]）。
  Future<void> _installExample() async {
    setState(() => _busy = true);
    try {
      final result = await manager.install(
        buildExamplePluginFiles(id: 'example.hello'),
        source: PluginSource.builtin,
      );
      if (!mounted) return;
      showSnack(
        context,
        result.ok ? result.message : '「基础示例」已经装过了，去列表里启用它',
        error: !result.ok,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 安装拦截器示例：装完随便聊一句，AI 回复结尾会多出一行标记。
  Future<void> _installInterceptorExample() async {
    setState(() => _busy = true);
    try {
      final result = await manager.install(
        buildInterceptorExampleFiles(id: 'example.intercept'),
        source: PluginSource.builtin,
      );
      if (!mounted) return;
      showSnack(
        context,
        result.ok
            ? '已安装拦截器示例，授权并启用后聊一句即可看到效果'
            : '「拦截器示例」已经装过了，去列表里授权并启用它',
        error: !result.ok,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 安装内置的联网搜索插件。
  ///
  /// 装完还要两步才生效：在「授权管理」里批准 network + ai:tools，
  /// 然后打开开关启用。这里直接把两件事做完，省得用户对着开关发愣。
  ///
  /// 用**固定 id**：以前拼了时间戳后缀，连点两次就会装出两个一模一样的
  /// 搜索插件，AI 侧看到两个同名工具，还可能各自跑一份。
  ///
  /// 已装过时**不是**简单返回：`installFromFiles` 对同 id 会覆盖文件并
  /// 保留授权/开关状态，接着 `enable()` 会先 `_deactivate` 再重建运行时，
  /// 所以这也是「内置插件升级」的路径——改完 `search_plugin.dart`
  /// 再点一次这个按钮，磁盘上的 main.js 就会被换成新的。
  Future<void> _installSearchPlugin() async {
    setState(() => _busy = true);
    try {
      const id = 'builtin.web_search';
      final alreadyInstalled = manager.plugins.any((p) => p.id == id);

      final result = await manager.install(
        buildSearchPluginFiles(id: id),
        source: PluginSource.builtin,
      );
      if (!mounted) return;
      if (!result.ok) {
        showSnack(context, result.message, error: true);
        return;
      }
      final plugin = result.manifest!;
      // 内置插件直接授予声明的权限并启用
      await manager.grantPermissions(plugin.id, plugin.permissions);
      final error = await manager.enable(plugin.id);
      if (!mounted) return;
      if (error != null) {
        showSnack(context, error, error: true);
      } else {
        showSnack(
          context,
          alreadyInstalled
              ? '「联网搜索」已更新到 v${plugin.version} 并重新启用。'
              : '已安装并启用「联网搜索」。去设置 → 联网搜索 选后端，'
                  '然后试试 /search 关键词。',
        );
      }
      setState(() {});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 从文件安装：支持 `.js`（单脚本）、`.json`（清单）、`.sfplugin`（JSON 打包）。
  Future<void> _importPluginFile() async {
    final picked = await pickFileBytes(extensions: <String>['js', 'json', 'sfplugin']);
    if (picked == null) return;

    Map<String, dynamic> files = <String, dynamic>{};
    final name = picked.name.toLowerCase();

    if (name.endsWith('.js')) {
      // 单脚本：生成一份最小清单
      final id = 'local.${DateTime.now().millisecondsSinceEpoch}';
      final manifest = PluginManifest(
        id: id,
        name: picked.name.replaceAll(RegExp(r'\.js$', caseSensitive: false), ''),
        description: '从脚本文件导入',
        source: PluginSource.local,
      );
      files = <String, dynamic>{
        'plugin.json': manifest.toJsonString(),
        'main.js': utf8.decode(picked.bytes, allowMalformed: true),
      };
    } else if (name.endsWith('.sfplugin') || name.endsWith('.json')) {
      final text = utf8.decode(picked.bytes, allowMalformed: true);
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map) {
          // 两种格式：{manifest:..., files:{...}} 或直接的 {相对路径: 内容}
          if (decoded['files'] is Map && decoded['manifest'] is Map) {
            files['plugin.json'] = jsonEncode(decoded['manifest']);
            (decoded['files'] as Map).forEach((k, v) {
              files[k.toString()] = v;
            });
          } else {
            decoded.forEach((k, v) {
              if (k == 'plugin.json' && v is Map) {
                files['plugin.json'] = jsonEncode(v);
              } else {
                files[k.toString()] = v;
              }
            });
          }
        }
      } catch (e) {
        if (mounted) showSnack(context, '解析插件文件失败：$e', error: true);
        return;
      }
    }

    if (files.isEmpty) {
      if (mounted) showSnack(context, '无法识别该插件文件', error: true);
      return;
    }

    setState(() => _busy = true);
    try {
      final result = await manager.install(files, source: PluginSource.local);
      if (!mounted) return;
      if (!result.ok) {
        showSnack(context, result.message, error: true);
        return;
      }

      final plugin = result.manifest!;
      // 安装后立刻提示风险（如果有）
      if (plugin.needsWarning) {
        final accepted = await _showUnverifiedWarning(plugin);
        if (accepted) {
          await manager.acknowledgeWarning(plugin.id);
        }
      }
      if (mounted) {
        showSnack(context, result.message);
        setState(() {});
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

/// 从字节构造插件包（供外部调用）。
Map<String, dynamic> buildPluginFilesFromBytes({
  required String fileName,
  required Uint8List bytes,
}) {
  return <String, dynamic>{
    'plugin.json': PluginManifest(
      id: 'local.${DateTime.now().millisecondsSinceEpoch}',
      name: fileName,
      source: PluginSource.local,
    ).toJsonString(),
    'main.js': utf8.decode(bytes, allowMalformed: true),
  };
}

/// 把插件导出为可分享的 JSON 包。
Future<String> exportPluginBundle(PluginStore store, PluginManifest plugin) async {
  final files = <String, dynamic>{};
  final names = await store.listFiles(plugin.id);
  for (final name in names) {
    if (name.endsWith('.png') || name.endsWith('.jpg') || name.endsWith('.webp')) {
      final bytes = await store.readAsset(plugin.id, name);
      if (bytes != null) files[name] = base64Encode(bytes);
    } else if (name != 'plugin.json') {
      final text = await store.readScript(plugin.id, name);
      if (text != null) files[name] = text;
    }
  }
  return const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
    'manifest': plugin.toJson(),
    'files': files,
  });
}

/// 插件日志弹窗。
///
/// 独立成 widget 而不是在 `_showLogs` 里堆 StatefulBuilder：要维护
/// 「级别筛选」这个状态，还得让复制/清空即时刷新，用 StatefulBuilder
/// 写出来比这个类更难读。
class _PluginLogDialog extends StatefulWidget {
  const _PluginLogDialog({required this.pluginName, required this.entries});

  final String pluginName;
  final List<PluginLogEntry> entries;

  @override
  State<_PluginLogDialog> createState() => _PluginLogDialogState();
}

class _PluginLogDialogState extends State<_PluginLogDialog> {
  /// null 表示「全部」。
  PluginLogLevel? _filter;

  List<PluginLogEntry> get _visible => _filter == null
      ? widget.entries
      : widget.entries.where((e) => e.level == _filter).toList();

  int _countOf(PluginLogLevel level) =>
      widget.entries.where((e) => e.level == level).length;

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final errors = _countOf(PluginLogLevel.error);

    return AlertDialog(
      title: Row(
        children: <Widget>[
          Expanded(child: Text('「${widget.pluginName}」日志')),
          if (errors > 0)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: SoulForgeTheme.blood.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '$errors 个错误',
                style: const TextStyle(fontSize: 10, color: SoulForgeTheme.blood),
              ),
            ),
        ],
      ),
      content: SizedBox(
        width: dialogWidth(context, 680),
        height: dialogHeight(context, 420),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _filters(),
            const SizedBox(height: 8),
            Expanded(
              child: visible.isEmpty
                  ? Center(
                      child: Text(
                        widget.entries.isEmpty
                            ? '插件还没输出任何日志。\n启用一次插件、或执行一次 /search，再回来看。'
                            : '当前筛选下没有日志',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12, color: SoulForgeTheme.ash),
                      ),
                    )
                  : SingleChildScrollView(
                      child: SelectableText.rich(
                        TextSpan(
                          children: <InlineSpan>[
                            for (final entry in visible)
                              TextSpan(
                                children: <InlineSpan>[
                                  TextSpan(
                                    text: '${entry.timeText} ',
                                    style: const TextStyle(color: SoulForgeTheme.ash),
                                  ),
                                  TextSpan(
                                    text: '[${entry.level.label}] ',
                                    style: TextStyle(
                                      color: _colorFor(entry.level),
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  TextSpan(text: '${entry.message}\n'),
                                  if (entry.detail.isNotEmpty)
                                    TextSpan(
                                      text: '    ${entry.detail}\n',
                                      style: const TextStyle(color: SoulForgeTheme.ash),
                                    ),
                                ],
                              ),
                          ],
                        ),
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'Consolas',
                          height: 1.55,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton.icon(
          onPressed: widget.entries.isEmpty
              ? null
              : () {
                  final text = widget.entries.map((e) => e.toLine()).join('\n');
                  Clipboard.setData(ClipboardData(text: text));
                  showSnack(context, '已复制 ${widget.entries.length} 条日志');
                },
          icon: const Icon(Icons.copy_all, size: 15),
          label: const Text('复制全部'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭')),
      ],
    );
  }

  Widget _filters() {
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: <Widget>[
        _chip('全部', null, widget.entries.length),
        for (final level in PluginLogLevel.values)
          if (_countOf(level) > 0) _chip(level.label, level, _countOf(level)),
      ],
    );
  }

  Widget _chip(String label, PluginLogLevel? level, int count) {
    final selected = _filter == level;
    final color = level == null ? SoulForgeTheme.ember : _colorFor(level);
    return InkWell(
      onTap: () => setState(() => _filter = level),
      borderRadius: BorderRadius.circular(5),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: selected ? 0.22 : 0.08),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: color.withValues(alpha: selected ? 0.7 : 0.3)),
        ),
        child: Text(
          '$label $count',
          style: TextStyle(fontSize: 10, color: color),
        ),
      ),
    );
  }

  static Color _colorFor(PluginLogLevel level) => switch (level) {
        PluginLogLevel.debug => SoulForgeTheme.ash,
        PluginLogLevel.info => SoulForgeTheme.mint,
        PluginLogLevel.warn => SoulForgeTheme.ember,
        PluginLogLevel.error => SoulForgeTheme.blood,
      };
}
