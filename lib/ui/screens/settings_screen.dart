import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_info.dart';
import '../../core/i18n/app_locale.dart';

import '../../core/media/imagegen/image_gen_service.dart';
import '../../core/media/imagegen/image_gen_types.dart';
import '../../core/media/media_config.dart';
import '../../core/media/speech_service.dart';
import '../../core/media/sprite_renderer.dart';
import '../../core/media/tts/tts_types.dart';
import '../../core/iteration/iteration_scheduler.dart';
import '../../core/models/settings.dart';
import '../../core/plugins/plugin_manager.dart';
import '../../core/search/search_service.dart';
import '../../core/usage/usage_models.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'character_forge_screen.dart';
import 'connections_screen.dart';
import 'iteration_screen_host.dart';
import 'personas_screen.dart';
import 'plugins_screen.dart';
import 'preset_editor_screen.dart';
import 'quick_replies_screen.dart';
import 'regex_screen.dart';
import 'usage_screen.dart';

/// 设置页。
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.appState, this.pluginManager});

  final AppState appState;
  final PluginManager? pluginManager;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppState get app => widget.appState;

  @override
  Widget build(BuildContext context) {
    // 跟着 AppState 重建：插件 / 扩展 / 连接可能是在别的页面装或删的，
    // 不监听的话回到这一页数字还是打开时的旧值（「已安装数目不对」）。
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) => _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final connection = app.activeConnection;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: <Widget>[
          // 当前连接概览
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(Icons.cloud_outlined,
                          size: 18,
                          color: connection == null
                              ? SoulForgeTheme.blood
                              : SoulForgeTheme.mint),
                      const SizedBox(width: 10),
                      const Text('当前连接',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      TextButton(
                        onPressed: () => _push(ConnectionsScreen(appState: app)),
                        child: const Text('管理'),
                      ),
                    ],
                  ),
                  if (connection != null) ...<Widget>[
                    Text('${connection.name} · ${connection.backend.label}',
                        style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 2),
                    Text(
                      '${connection.model} @ ${connection.effectiveBaseUrl}',
                      style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
                    ),
                  ] else
                    const Text('尚未配置，点「管理」添加一个 API 连接',
                        style: TextStyle(fontSize: 12, color: SoulForgeTheme.blood)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          SectionHeader('核心'),
          _NavTile(
            icon: Icons.cloud_outlined,
            title: 'API 连接',
            subtitle: '${app.connectionList.length} 个连接',
            onTap: () => _push(ConnectionsScreen(appState: app)),
          ),
          _NavTile(
            icon: Icons.tune,
            title: '对话预设',
            subtitle: app.activePreset.name,
            onTap: () => _push(
              PresetEditorScreen(appState: app, preset: app.activePreset),
            ),
          ),
          _NavTile(
            icon: Icons.person_outline,
            title: '用户人格',
            subtitle: app.activePersona?.name ?? '未设置',
            onTap: () => _push(PersonasScreen(appState: app)),
          ),
          _NavTile(
            icon: Icons.translate,
            title: 'settings.language'.tr(),
            subtitle: AppLocale.displayName(AppLocale.forCode(app.settings.language)),
            onTap: _showLanguagePicker,
          ),

          SectionHeader('生态'),
          _NavTile(
            icon: Icons.bolt,
            title: '快捷回复',
            subtitle: '${app.quickReplyList.length} 个按钮',
            onTap: () => _push(QuickRepliesScreen(appState: app)),
          ),
          _NavTile(
            icon: Icons.code,
            title: '正则脚本',
            subtitle: '${app.regexList.length} 条规则 · '
                '${app.settings.regexGlobalEnabled ? "已启用" : "已停用"}',
            onTap: () => _push(RegexScreen(appState: app)),
          ),
          _NavTile(
            // 别用拼图图标：插件管理也用拼图，两行挨着会让人以为
            // 「扩展 0 个已安装」就是插件的数目
            icon: Icons.widgets_outlined,
            title: '扩展',
            subtitle: '${app.extensionList.length} 个已安装',
            onTap: () => _showExtensions(),
          ),

          SectionHeader('AI 能力'),
          _NavTile(
            icon: Icons.auto_awesome,
            title: 'AI 锻造角色',
            subtitle: '用一句话概念生成完整角色卡',
            onTap: () => _push(CharacterForgeScreen(appState: app)),
          ),
          _NavTile(
            icon: Icons.auto_fix_high,
            title: 'AI 自迭代',
            subtitle: 'AI 改角色设定 · 每次改动都有记录可回滚',
            onTap: () => _showIterationPicker(),
          ),
          _switchTile(
            '自动迭代',
            'AI 在对话后自行完善角色（每次仍会留记录）',
            app.settings.autoIterationEnabled,
            (v) async {
              app.settings.autoIterationEnabled = v;
              await app.saveSettings();
              setState(() {});
            },
          ),
          _NavTile(
            icon: Icons.tune,
            title: '自动迭代参数',
            subtitle: _autoIterationSubtitle(),
            onTap: () => _showAutoIterationSettings(),
          ),

          SectionHeader('settings.usageSection'.tr()),
          _NavTile(
            icon: Icons.insights_outlined,
            title: 'settings.usageTitle'.tr(),
            subtitle: 'settings.usageSubtitle'.tr(),
            onTap: () => _push(UsageScreen(appState: app)),
          ),
          _NavTile(
            icon: Icons.speed_outlined,
            title: 'settings.quotaTitle'.tr(),
            subtitle: _quotaSubtitle(),
            onTap: () => _showQuotaSettings(),
          ),

          SectionHeader('插件'),
          _NavTile(
            icon: Icons.extension_outlined,
            title: '插件管理',
            subtitle: _pluginSubtitle(),
            onTap: () => _push(PluginsScreen(
              appState: app,
              manager: widget.pluginManager ?? PluginManager(appState: app),
            )),
          ),

          SectionHeader('媒体'),
          _NavTile(
            icon: Icons.record_voice_over_outlined,
            title: '语音输出（TTS）',
            subtitle: _ttsSubtitle(),
            onTap: () => _showVoiceSettings(),
          ),
          _NavTile(
            icon: Icons.image_outlined,
            title: '图像生成',
            subtitle: _imageGenSubtitle(),
            onTap: () => _showImageGenSettings(),
          ),
          _NavTile(
            icon: Icons.travel_explore,
            title: '联网搜索',
            subtitle: _searchSubtitle(),
            onTap: () => _showSearchSettings(),
          ),
          _NavTile(
            icon: Icons.accessibility_new,
            title: '动态立绘',
            subtitle: SpriteRendererRegistry.instance.hasRenderer
                ? '已挂载 ${SpriteRendererRegistry.instance.renderer.rendererId}'
                : '未启用（接口已预留，当前显示静态头像）',
            onTap: () => _showSpriteSettings(),
          ),

          SectionHeader('行为'),
          _switchTile(
            '流式输出',
            '逐字显示生成内容，需要后端支持',
            app.settings.streaming,
            (v) async {
              app.settings.streaming = v;
              await app.saveSettings();
              setState(() {});
            },
          ),
          _switchTile(
            '回车发送',
            '开启时回车直接发送，Shift+Enter 换行；关闭后回车换行',
            app.settings.sendOnEnter,
            (v) async {
              app.settings.sendOnEnter = v;
              await app.saveSettings();
              setState(() {});
            },
          ),
          _switchTile(
            '显示 token 计数',
            '在标题栏显示上下文占用估算',
            app.settings.showTokenCounts,
            (v) async {
              app.settings.showTokenCounts = v;
              await app.saveSettings();
              setState(() {});
            },
          ),

          SectionHeader('世界书默认值'),
          SliderRow(
            label: '扫描深度',
            value: app.settings.worldInfoScanDepth.toDouble(),
            min: 1,
            max: 30,
            divisions: 29,
            decimals: 0,
            onChanged: (v) async {
              app.settings.worldInfoScanDepth = v.round();
              await app.saveSettings();
              setState(() {});
            },
          ),
          SliderRow(
            label: 'Token 预算',
            value: app.settings.worldInfoTokenBudget.toDouble(),
            min: 128,
            max: 8192,
            divisions: 63,
            decimals: 0,
            onChanged: (v) async {
              app.settings.worldInfoTokenBudget = v.round();
              await app.saveSettings();
              setState(() {});
            },
          ),

          SectionHeader('数据'),
          _NavTile(
            icon: Icons.folder_outlined,
            title: '数据目录',
            subtitle: app.paths.root.path,
            onTap: () => _showPathInfo(),
          ),
          _NavTile(
            icon: Icons.backup_outlined,
            title: '导出完整备份',
            subtitle: '所有角色（含头像）、对话、世界书、设置',
            onTap: _exportBackup,
          ),
          _NavTile(
            icon: Icons.restore_outlined,
            title: '导入完整备份',
            subtitle: '从备份 JSON 恢复，按 id 覆盖合并',
            onTap: _importBackup,
          ),

          const SizedBox(height: 24),
          // 页脚：出品信息 + 关于入口。
          //
          // 版本号不再写死：以前这里是 `v1.0.0` 字面量，发版之后永远对不上。
          // 现在读 AppInfo（CI 用 --dart-define 注入真实版本）。
          Center(
            child: Column(
              children: <Widget>[
                Text('SoulForge',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: SoulForgeTheme.ember.withValues(alpha: 0.8),
                      letterSpacing: 1,
                    )),
                const SizedBox(height: 4),
                Text(
                  'v${AppInfo.version} · 兼容 SillyTavern 角色卡与世界书',
                  style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: () => _showAbout(),
                  icon: const Icon(Icons.info_outline, size: 14),
                  label: const Text('关于', style: TextStyle(fontSize: 11)),
                ),
                const SizedBox(height: 6),
                Text(
                  '${AppInfo.vendor} 出品',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: SoulForgeTheme.ash.withValues(alpha: 0.9),
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _switchTile(String title, String subtitle, bool value, ValueChanged<bool> onChanged) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, style: const TextStyle(fontSize: 13)),
      subtitle: Text(subtitle,
          style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
      value: value,
      onChanged: onChanged,
    );
  }

  String _pluginSubtitle() {
    final installed = app.pluginList.length;
    if (installed == 0) return '还没有安装';
    // 分开报「已启用」和「运行中」：开关全开却显示「0 个运行中」很容易
    // 被当成数目错了，其实是运行时没起来（Web 端、缺原生库）。
    final enabled = app.pluginList.where((p) => p.enabled).length;
    final manager = widget.pluginManager;
    final running = manager == null
        ? 0
        : manager.plugins
            .where((p) => manager.runtimeFor(p.id)?.isActive ?? false)
            .length;
    final parts = <String>['$installed 个已安装', '$enabled 个已启用'];
    if (running > 0) parts.add('$running 个运行中');
    return parts.join(' · ');
  }

  /// 选择要迭代的角色。
  void _showIterationPicker() {
    if (app.characterList.isEmpty) {
      showSnack(context, '还没有角色，先用「AI 锻造角色」创建一个', error: true);
      return;
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('选择要迭代的角色'),
        content: SizedBox(
          width: dialogWidth(context, 460),
          height: dialogHeight(context, 380),
          child: ListView(
            children: app.characterList
                .map((c) => ListTile(
                      dense: true,
                      title: Text(c.name, style: const TextStyle(fontSize: 13)),
                      subtitle: Text(
                        '${c.description.length} 字描述',
                        style: const TextStyle(fontSize: 10),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        _push(IterationScreenHost(appState: app, characterId: c.id));
                      },
                    ))
                .toList(),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('common.cancel'.tr())),
        ],
      ),
    );
  }

  String _autoIterationSubtitle() {
    final settings = app.settings;
    if (!settings.autoIterationEnabled) return '未启用';
    final today = autoIterationDayKey(DateTime.now());
    final used = settings.autoIterationDayKey == today ? settings.autoIterationDayCount : 0;
    final quota = settings.autoIterationMaxPerDay <= 0
        ? '不限次数'
        : '今日 $used/${settings.autoIterationMaxPerDay}';
    return '每 ${settings.autoIterationEveryTurns} 轮触发 · $quota';
  }

  void _showAutoIterationSettings() {
    final settings = app.settings;
    var everyTurns = settings.autoIterationEveryTurns;
    var maxPerDay = settings.autoIterationMaxPerDay;
    final instructionCtrl = TextEditingController(text: settings.autoIterationInstruction);

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('自动迭代参数'),
          content: SizedBox(
            width: dialogWidth(context, 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('每 $everyTurns 轮对话触发一次',
                    style: const TextStyle(fontSize: 12)),
                Slider(
                  value: everyTurns.toDouble().clamp(1, 50),
                  min: 1,
                  max: 50,
                  divisions: 49,
                  label: '$everyTurns',
                  onChanged: (v) => setLocal(() => everyTurns = v.round()),
                ),
                Text(
                  maxPerDay <= 0 ? '每日不限次数' : '每天最多 $maxPerDay 次',
                  style: const TextStyle(fontSize: 12),
                ),
                Slider(
                  value: maxPerDay.toDouble().clamp(0, 20),
                  min: 0,
                  max: 20,
                  divisions: 20,
                  label: maxPerDay <= 0 ? '不限' : '$maxPerDay',
                  onChanged: (v) => setLocal(() => maxPerDay = v.round()),
                ),
                const SizedBox(height: 6),
                const Text('迭代指令（留空则用内置的「克制完善」指令）',
                    style: TextStyle(fontSize: 12)),
                const SizedBox(height: 8),
                TextField(
                  controller: instructionCtrl,
                  minLines: 4,
                  maxLines: 8,
                  style: const TextStyle(fontSize: 12, height: 1.5),
                  decoration: const InputDecoration(
                    hintText: '例如：只补充场景细节，不要改性格与开场白',
                    hintStyle: TextStyle(fontSize: 11),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: SoulForgeTheme.ember.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    '自动迭代在后台跑，不打断对话；失败也会写一条记录，\n'
                    '在「AI 自迭代」历史里能看到失败原因。',
                    style: TextStyle(fontSize: 11, height: 1.6, color: SoulForgeTheme.ember),
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text('common.cancel'.tr())),
            ElevatedButton(
              onPressed: () async {
                settings.autoIterationEveryTurns = everyTurns < 1 ? 1 : everyTurns;
                settings.autoIterationMaxPerDay = maxPerDay < 0 ? 0 : maxPerDay;
                settings.autoIterationInstruction = instructionCtrl.text.trim();
                await app.saveSettings();
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) setState(() {});
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  /// 切换界面语言：立刻生效，并写进设置（下次启动直接用）。
  void _showLanguagePicker() {
    showDialog<void>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('settings.language'.tr()),
        children: AppLocale.supported.map((locale) {
          final selected = ctx.locale.languageCode == locale.languageCode;
          return SimpleDialogOption(
            onPressed: () async {
              await ctx.setLocale(locale);
              app.settings.language = AppLocale.codeOf(locale);
              await app.saveSettings();
              if (mounted) setState(() {});
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Row(
              children: <Widget>[
                Icon(
                  selected ? Icons.check_circle : Icons.circle_outlined,
                  size: 16,
                  color: selected ? SoulForgeTheme.ember : SoulForgeTheme.ash,
                ),
                const SizedBox(width: 10),
                Text(
                  AppLocale.displayName(locale),
                  style: const TextStyle(fontSize: 13),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  String _quotaSubtitle() {
    final s = app.settings;
    if (!s.quotaEnabled) return 'quota.subtitleOff'.tr();
    final period = s.quotaPeriod == 'monthly'
        ? 'quota.periodMonthly'.tr()
        : 'quota.periodDaily'.tr();
    final parts = <String>[];
    if (s.quotaLimitTokens > 0) {
      parts.add('${'quota.scopeGlobal'.tr()} ${formatTokenCount(s.quotaLimitTokens)}');
    }
    if (s.modelQuotas.isNotEmpty) {
      parts.add('quota.subtitleModels'.tr(args: <String>['${s.modelQuotas.length}']));
    }
    return '$period · ${parts.isEmpty ? 'quota.subtitleNoLimit'.tr() : parts.join(' · ')}';
  }

  void _showQuotaSettings() {
    final settings = app.settings;
    var enabled = settings.quotaEnabled;
    var period = settings.quotaPeriod;
    var warnRatio = settings.quotaWarnRatio;
    final limitCtrl = TextEditingController(
      text: settings.quotaLimitTokens > 0 ? '${settings.quotaLimitTokens}' : '',
    );
    final modelQuotas = Map<String, int>.from(settings.modelQuotas);

    Future<void> persist() async {
      settings.quotaEnabled = enabled;
      settings.quotaPeriod = period;
      settings.quotaWarnRatio = warnRatio;
      settings.quotaLimitTokens = int.tryParse(limitCtrl.text.trim()) ?? 0;
      settings.modelQuotas = Map<String, int>.from(modelQuotas);
      await app.saveSettings();
      if (mounted) setState(() {});
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          Future<void> addModel() async {
            final nameCtrl = TextEditingController();
            final valueCtrl = TextEditingController();
            final added = await showDialog<bool>(
              context: ctx,
              builder: (inner) => AlertDialog(
                title: Text('quota.addModel'.tr()),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _Field(controller: nameCtrl, label: 'quota.modelName'.tr()),
                    const SizedBox(height: 10),
                    _Field(controller: valueCtrl, label: 'quota.modelLimit'.tr()),
                  ],
                ),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(inner, false),
                    child: Text('common.cancel'.tr()),
                  ),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(inner, true),
                    child: Text('common.add'.tr()),
                  ),
                ],
              ),
            );
            if (added != true) return;
            final name = nameCtrl.text.trim();
            final value = int.tryParse(valueCtrl.text.trim()) ?? 0;
            if (name.isEmpty || value <= 0) return;
            setLocal(() => modelQuotas[name] = value);
          }

          return AlertDialog(
            title: Text('quota.title'.tr()),
            content: SizedBox(
              width: dialogWidth(context, 520),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('quota.enable'.tr(), style: const TextStyle(fontSize: 13)),
                      subtitle: Text(
                        'quota.enableHint'.tr(),
                        style: const TextStyle(fontSize: 11),
                      ),
                      value: enabled,
                      onChanged: (v) => setLocal(() => enabled = v),
                    ),
                    if (enabled) ...<Widget>[
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Text('quota.period'.tr(), style: const TextStyle(fontSize: 12)),
                          const SizedBox(width: 12),
                          SegmentedButton<String>(
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                            ),
                            segments: <ButtonSegment<String>>[
                              ButtonSegment<String>(
                                value: 'daily',
                                label: Text('quota.periodDaily'.tr(), style: const TextStyle(fontSize: 11)),
                              ),
                              ButtonSegment<String>(
                                value: 'monthly',
                                label: Text('quota.periodMonthly'.tr(), style: const TextStyle(fontSize: 11)),
                              ),
                            ],
                            selected: <String>{period},
                            onSelectionChanged: (value) =>
                                setLocal(() => period = value.first),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _Field(
                        controller: limitCtrl,
                        label: 'quota.globalLimit'.tr(),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'quota.globalLimitHint'.tr(),
                        style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: <Widget>[
                          Text('quota.warnRatio'.tr(), style: const TextStyle(fontSize: 12)),
                          Expanded(
                            child: Slider(
                              value: warnRatio.clamp(0.1, 1.0),
                              min: 0.1,
                              max: 1.0,
                              divisions: 18,
                              label: '${(warnRatio * 100).round()}%',
                              onChanged: (v) => setLocal(() => warnRatio = v),
                            ),
                          ),
                          Text(
                            '${(warnRatio * 100).round()}%',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ],
                      ),
                      Text(
                        'quota.warnRatioHint'.tr(),
                        style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                      ),
                      const Divider(height: 28),
                      Row(
                        children: <Widget>[
                          Text(
                            'quota.modelLimits'.tr(),
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            onPressed: addModel,
                            icon: const Icon(Icons.add, size: 15),
                            label: Text('common.add'.tr(), style: const TextStyle(fontSize: 11)),
                          ),
                        ],
                      ),
                      if (modelQuotas.isEmpty)
                        Text(
                          'quota.modelLimitsEmpty'.tr(),
                          style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash, height: 1.6),
                        )
                      else
                        ...modelQuotas.entries.map((entry) => Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      entry.key,
                                      style: const TextStyle(fontSize: 11),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Text(
                                    formatTokenCount(entry.value),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: SoulForgeTheme.ember,
                                    ),
                                  ),
                                  IconButton(
                                    iconSize: 16,
                                    tooltip: '删除',
                                    icon: const Icon(Icons.close),
                                    onPressed: () =>
                                        setLocal(() => modelQuotas.remove(entry.key)),
                                  ),
                                ],
                              ),
                            )),
                      const Divider(height: 28),
                      Row(
                        children: <Widget>[
                          Text('quota.pricing'.tr(), style: const TextStyle(fontSize: 12)),
                          const Spacer(),
                          TextButton(
                            onPressed: () => _showPricingSettings(),
                            child: Text('quota.pricingButton'.tr(), style: const TextStyle(fontSize: 11)),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () async {
                  await persist();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: Text('common.cancel'.tr()),
              ),
              ElevatedButton(
                onPressed: () async {
                  await persist();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: Text('common.save'.tr()),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 模型单价：每行 `模型名 输入价 输出价`（美元 / 百万 token）。
  void _showPricingSettings() {
    final controller = TextEditingController(
      text: app.settings.modelPrices.entries
          .map((e) =>
              '${e.key} ${e.value.inputPerMillion} ${e.value.outputPerMillion}')
          .join('\n'),
    );

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('quota.pricingTitle'.tr()),
        content: SizedBox(
          width: dialogWidth(context, 480),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'quota.pricingHint'.tr(),
                  style: const TextStyle(fontSize: 11, height: 1.6, color: SoulForgeTheme.ash),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: controller,
                  maxLines: 8,
                  minLines: 5,
                  style: const TextStyle(fontSize: 12, height: 1.5, fontFamily: 'monospace'),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('common.cancel'.tr())),
          ElevatedButton(
            onPressed: () async {
              final prices = <String, ModelPricing>{};
              for (final line in controller.text.split('\n')) {
                final parts = line.trim().split(RegExp(r'\s+'));
                if (parts.length < 3) continue;
                final name = parts[0];
                final input = double.tryParse(parts[1]) ?? 0;
                final output = double.tryParse(parts[2]) ?? 0;
                if (name.isEmpty) continue;
                prices[name] = ModelPricing(
                  inputPerMillion: input,
                  outputPerMillion: output,
                );
              }
              app.settings.modelPrices = prices;
              await app.saveSettings();
              if (mounted) setState(() {});
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text('common.save'.tr()),
          ),
        ],
      ),
    );
  }

  String _ttsSubtitle() {    if (!app.settings.ttsEnabled) return '未启用';
    final config = ttsConfigFromSettings(app.settings);
    if (!config.isConfigured) return '已开启，但还没选引擎';
    return '${config.provider.label} · ${config.voice}';
  }

  String _searchSubtitle() {
    final config = searchConfigFromSettings(app.settings);
    if (!config.isConfigured) return '未配置（AI 工具 web_search 依赖它）';
    if (config.backend == SearchBackend.searxng) {
      return '${config.backend.label} · ${config.searxngBaseUrl}';
    }
    if (config.backend == SearchBackend.tavily) {
      // 让用户一眼看出当前是免密钥还是有 key —— 两者的额度完全不同
      final mode = config.tavilyApiKey.trim().isEmpty ? '免密钥' : '已填 key';
      return '${config.backend.label} · $mode · 最多 ${config.maxResults} 条';
    }
    return '${config.backend.label} · 最多 ${config.maxResults} 条';
  }

  void _showSearchSettings() {
    final draft = searchConfigFromSettings(app.settings);
    final searxngCtrl = TextEditingController(text: draft.searxngBaseUrl);
    final limitCtrl = TextEditingController(text: '${draft.maxResults}');
    final githubCtrl = TextEditingController(text: draft.githubToken);
    final tavilyCtrl = TextEditingController(text: draft.tavilyApiKey);
    final tavilyCharsCtrl =
        TextEditingController(text: '${draft.tavilyMaxContentChars}');
    var testing = false;
    var testResult = '';

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('联网搜索'),
          content: SizedBox(
            width: dialogWidth(context, 560),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'AI 工具 web_search 用它查网页；github_search 走 GitHub 官方 API，'
                    '不受这里选的引擎影响。装好「联网搜索」插件并启用后，'
                    '模型会在需要时自己调用。',
                    style: TextStyle(fontSize: 11, height: 1.6, color: SoulForgeTheme.ash),
                  ),
                  const SizedBox(height: 14),
                  LabeledField(
                    label: '后端',
                    description: draft.backend.requirementHint,
                    child: DropdownButtonFormField<SearchBackend>(
                      isExpanded: true,
                      initialValue: draft.backend,
                      items: SearchBackendLabel.engines
                          .map((b) => DropdownMenuItem<SearchBackend>(
                                value: b,
                                child: Text(b.label, style: const TextStyle(fontSize: 13)),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v == null) return;
                        setLocal(() => draft.backend = v);
                      },
                    ),
                  ),
                  if (draft.backend == SearchBackend.searxng)
                    LabeledField(
                      label: 'SearXNG 地址',
                      hint: 'https://searx.be',
                      description: '必须是开了 JSON 输出的实例（settings.yml 里 search.formats 含 json）。',
                      child: TextField(controller: searxngCtrl),
                    ),
                  if (draft.backend == SearchBackend.tavily) ...<Widget>[
                    LabeledField(
                      label: 'Tavily Key（可选）',
                      hint: 'tvly-...（留空用免密钥模式）',
                      description: '留空也能用，只是有速率限制。'
                          '填一个免费 key 可以到 1000 次/月（tavily.com 领取，不需要信用卡）。',
                      child: TextField(controller: tavilyCtrl),
                    ),
                    LabeledField(
                      label: '正文截断长度',
                      hint: '400',
                      description: 'Tavily 返回的是完整正文，不是摘要。'
                          '截断太短会丢掉细节，太长会吃掉上下文 token。'
                          '400 与其它后端保持一致；需要更多细节可以调到 1500~2000。',
                      child: TextField(
                        controller: tavilyCharsCtrl,
                        keyboardType: TextInputType.number,
                      ),
                    ),
                  ],
                  LabeledField(
                    label: '默认返回条数',
                    hint: '1-10',
                    child: TextField(
                      controller: limitCtrl,
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  LabeledField(
                    label: 'GitHub Token（可选）',
                    hint: 'ghp_... / github_pat_...',
                    description: 'github_search 走 GitHub 官方 API。不填也能搜仓库和 '
                        'issue（10 次/分钟）；代码搜索必须填。只读权限就够，'
                        '别用带写权限的 token。',
                    child: TextField(controller: githubCtrl),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      OutlinedButton.icon(
                        onPressed: testing
                            ? null
                            : () async {
                                setLocal(() {
                                  testing = true;
                                  testResult = '';
                                });
                                // 用**草稿**配置去测，而不是已保存的那份：
                                // 用户切了后端/填了 key 之后点「测试搜索」，
                                // 测的必须是他眼前这个选择。以前测的是
                                // registry 里的旧 service，切了后端也测不出变化。
                                final probe = SearchService(
                                  configResolver: () => draft,
                                );
                                final result = await probe.search('SoulForge', limit: 3);
                                probe.dispose();
                                if (!ctx.mounted) return;
                                setLocal(() {
                                  testing = false;
                                  testResult = result.ok
                                      ? '成功（${result.backend.label}），'
                                          '返回 ${result.hits.length} 条'
                                      : '失败：${result.error}';
                                });
                              },
                        icon: const Icon(Icons.wifi_tethering, size: 15),
                        label: Text(testing ? '测试中…' : '测试搜索'),
                      ),
                      const SizedBox(width: 10),
                      if (testResult.isNotEmpty)
                        Flexible(
                          child: Text(
                            testResult,
                            style: TextStyle(
                              fontSize: 11,
                              color: testResult.startsWith('成功')
                                  ? SoulForgeTheme.mint
                                  : SoulForgeTheme.blood,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            ElevatedButton(
              onPressed: () async {
                draft.searxngBaseUrl = searxngCtrl.text.trim();
                draft.maxResults = (int.tryParse(limitCtrl.text.trim()) ?? 5).clamp(1, 10);
                draft.githubToken = githubCtrl.text.trim();
                draft.tavilyApiKey = tavilyCtrl.text.trim();
                draft.tavilyMaxContentChars =
                    (int.tryParse(tavilyCharsCtrl.text.trim()) ?? 400).clamp(0, 8000);
                setSearchConfig(app.settings, draft);
                await app.saveSettings();
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
                if (mounted) setState(() {});
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  String _imageGenSubtitle() {
    final config = imageGenConfigFromSettings(app.settings);
    if (!config.isConfigured) return '未配置（/img 命令与插件 image:gen 依赖它）';
    return '${config.provider.label} · ${config.model} · ${config.size}';
  }

  void _showVoiceSettings() {
    final draft = ttsConfigFromSettings(app.settings);
    var enabled = app.settings.ttsEnabled;

    final baseUrlCtrl = TextEditingController(text: draft.baseUrl);
    final apiKeyCtrl = TextEditingController(text: draft.apiKey);
    final modelCtrl = TextEditingController(text: draft.model);
    final voiceCtrl = TextEditingController(text: draft.voice);
    final customUrlCtrl = TextEditingController(text: draft.customUrl);
    final customBodyCtrl = TextEditingController(
      text: draft.customBody.isEmpty ? TtsConfig.defaultCustomBody : draft.customBody,
    );
    final customPathCtrl = TextEditingController(text: draft.customResponsePath);

    void pullFromControllers() {
      draft.baseUrl = baseUrlCtrl.text.trim();
      draft.apiKey = apiKeyCtrl.text.trim();
      draft.model = modelCtrl.text.trim();
      draft.voice = voiceCtrl.text.trim();
      draft.customUrl = customUrlCtrl.text.trim();
      draft.customBody = customBodyCtrl.text;
      draft.customResponsePath = customPathCtrl.text.trim();
    }

    Future<bool> persist() async {
      pullFromControllers();
      app.settings.ttsEnabled = enabled;
      setTtsConfig(app.settings, draft);
      await app.saveSettings();
      if (mounted) setState(() {});
      return true;
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('语音输出（TTS）'),
          content: SizedBox(
            width: dialogWidth(context, 560),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('启用语音朗读', style: TextStyle(fontSize: 13)),
                    subtitle: const Text('AI 回复后自动朗读（可在下方关掉自动朗读）',
                        style: TextStyle(fontSize: 11)),
                    value: enabled,
                    onChanged: (v) => setLocal(() => enabled = v),
                  ),
                  const SizedBox(height: 4),
                  DropdownButtonFormField<TtsProvider>(
                    isExpanded: true,
                    initialValue: draft.provider,
                    decoration: const InputDecoration(labelText: '引擎'),
                    items: TtsProvider.values
                        .map((p) => DropdownMenuItem<TtsProvider>(
                              value: p,
                              child: Text(p.label, style: const TextStyle(fontSize: 12)),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      setLocal(() => draft.provider = v);
                    },
                  ),
                  if (draft.provider != TtsProvider.none) ...<Widget>[
                    const SizedBox(height: 12),
                    _Field(controller: baseUrlCtrl, label: '接口地址（不含 /audio/speech）'),
                    const SizedBox(height: 10),
                    _Field(controller: apiKeyCtrl, label: 'API Key', obscure: true),
                    const SizedBox(height: 10),
                    _Field(controller: modelCtrl, label: '模型'),
                    const SizedBox(height: 10),
                    _Field(controller: voiceCtrl, label: '音色（voice）'),
                    if (draft.provider == TtsProvider.openai) ...<Widget>[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: TtsConfig.openAiVoices
                            .map((v) => ActionChip(
                                  label: Text(v, style: const TextStyle(fontSize: 10)),
                                  onPressed: () => setLocal(() {
                                    voiceCtrl.text = v;
                                    draft.voice = v;
                                  }),
                                ))
                            .toList(),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: DropdownButtonFormField<String>(
   isExpanded: true,
                            initialValue: draft.format,
                            decoration: const InputDecoration(labelText: '音频格式'),
                            items: const <String>['mp3', 'wav', 'opus', 'aac', 'flac']
                                .map((f) => DropdownMenuItem<String>(
                                      value: f,
                                      child: Text(f, style: const TextStyle(fontSize: 12)),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setLocal(() => draft.format = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<TtsResponseMode>(
   isExpanded: true,
                            initialValue: draft.customResponseMode,
                            decoration: const InputDecoration(labelText: '响应解析'),
                            items: TtsResponseMode.values
                                .map((m) => DropdownMenuItem<TtsResponseMode>(
                                      value: m,
                                      child: Text(m.label, style: const TextStyle(fontSize: 11)),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setLocal(() => draft.customResponseMode = v);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        const Text('语速', style: TextStyle(fontSize: 12)),
                        Expanded(
                          child: Slider(
                            value: draft.speed.clamp(0.5, 2.0),
                            min: 0.5,
                            max: 2.0,
                            divisions: 15,
                            label: draft.speed.toStringAsFixed(2),
                            onChanged: (v) => setLocal(() => draft.speed = v),
                          ),
                        ),
                        Text(draft.speed.toStringAsFixed(2),
                            style: const TextStyle(fontSize: 11)),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('新回复自动朗读', style: TextStyle(fontSize: 12)),
                      value: draft.autoSpeak,
                      onChanged: (v) => setLocal(() => draft.autoSpeak = v),
                    ),
                  ],
                  if (draft.provider == TtsProvider.custom) ...<Widget>[
                    const Divider(height: 26),
                    const Text('自定义接口模板',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    const Text(
                      '占位符：{{baseUrl}} {{text}} {{voice}} {{model}} {{format}} {{speed}} {{apiKey}}',
                      style: TextStyle(fontSize: 10, color: SoulForgeTheme.ash, height: 1.5),
                    ),
                    const SizedBox(height: 10),
                    _Field(controller: customUrlCtrl, label: '完整请求地址'),
                    const SizedBox(height: 10),
                    _Field(controller: customBodyCtrl, label: '请求体（JSON）', maxLines: 8),
                    const SizedBox(height: 10),
                    _Field(controller: customPathCtrl, label: '音频字段路径（如 data.audio）'),
                  ],
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: SoulForgeTheme.ember.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '当前播放通道：${SpeechServiceRegistry.instance.service.isAvailable ? "已就绪" : "未配置"}\n'
                      '桌面端用系统播放器发声（Windows 走 WPF MediaPlayer），'
                      'Web 端用 HTMLAudioElement，可拿到真实播放进度。',
                      style: const TextStyle(fontSize: 11, height: 1.6, color: SoulForgeTheme.ember),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () async {
                await persist();
                if (!ctx.mounted) return;
                final result = await SpeechServiceRegistry.instance.service.speak(
                  '你好，这是一段语音试听。',
                  voiceId: draft.voice,
                );
                if (!ctx.mounted) return;
                showSnack(
                  ctx,
                  result.ok ? '正在播放试听…' : '试听失败：${result.reason}',
                  error: !result.ok,
                );
              },
              child: const Text('保存并试听'),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text('common.cancel'.tr())),
            ElevatedButton(
              onPressed: () async {
                await persist();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  void _showImageGenSettings() {
    final draft = imageGenConfigFromSettings(app.settings);

    final baseUrlCtrl = TextEditingController(text: draft.baseUrl);
    final apiKeyCtrl = TextEditingController(text: draft.apiKey);
    final modelCtrl = TextEditingController(text: draft.model);
    final qualityCtrl = TextEditingController(text: draft.quality);
    final styleCtrl = TextEditingController(text: draft.style);
    final customUrlCtrl = TextEditingController(text: draft.customUrl);
    final customBodyCtrl = TextEditingController(
      text: draft.customBody.isEmpty ? ImageGenConfig.defaultCustomBody : draft.customBody,
    );
    final customPathCtrl = TextEditingController(text: draft.customResponsePath);

    void pullFromControllers() {
      draft.baseUrl = baseUrlCtrl.text.trim();
      draft.apiKey = apiKeyCtrl.text.trim();
      draft.model = modelCtrl.text.trim();
      draft.quality = qualityCtrl.text.trim();
      draft.style = styleCtrl.text.trim();
      draft.customUrl = customUrlCtrl.text.trim();
      draft.customBody = customBodyCtrl.text;
      draft.customResponsePath = customPathCtrl.text.trim();
    }

    Future<void> persist() async {
      pullFromControllers();
      setImageGenConfig(app.settings, draft);
      await app.saveSettings();
      if (mounted) setState(() {});
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('图像生成'),
          content: SizedBox(
            width: dialogWidth(context, 560),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  DropdownButtonFormField<ImageGenProvider>(
                    isExpanded: true,
                    initialValue: draft.provider,
                    decoration: const InputDecoration(labelText: '引擎'),
                    items: ImageGenProvider.values
                        .map((p) => DropdownMenuItem<ImageGenProvider>(
                              value: p,
                              child: Text(p.label, style: const TextStyle(fontSize: 12)),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      setLocal(() => draft.provider = v);
                    },
                  ),
                  if (draft.provider != ImageGenProvider.none) ...<Widget>[
                    const SizedBox(height: 12),
                    _Field(controller: baseUrlCtrl, label: '接口地址（不含 /images/generations）'),
                    const SizedBox(height: 10),
                    _Field(controller: apiKeyCtrl, label: 'API Key', obscure: true),
                    const SizedBox(height: 10),
                    _Field(controller: modelCtrl, label: '模型（如 gpt-image-1 / dall-e-3）'),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: ImageGenConfig.commonSizes.contains(draft.size)
                          ? draft.size
                          : ImageGenConfig.commonSizes.first,
                      decoration: const InputDecoration(labelText: '尺寸'),
                      items: ImageGenConfig.commonSizes
                          .map((s) => DropdownMenuItem<String>(
                                value: s,
                                child: Text(s, style: const TextStyle(fontSize: 12)),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setLocal(() => draft.size = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(child: _Field(controller: qualityCtrl, label: '质量（可空）')),
                        const SizedBox(width: 10),
                        Expanded(child: _Field(controller: styleCtrl, label: '风格（可空）')),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('请求里带 response_format', style: TextStyle(fontSize: 12)),
                      subtitle: const Text('gpt-image-1 不接受该字段，dall-e-3 需要它',
                          style: TextStyle(fontSize: 10)),
                      value: draft.sendResponseFormat,
                      onChanged: (v) => setLocal(() => draft.sendResponseFormat = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('保存到数据目录', style: TextStyle(fontSize: 12)),
                      subtitle: const Text('关掉后图片只在内存里，聊天记录里会显示「图片已丢失」',
                          style: TextStyle(fontSize: 10)),
                      value: draft.saveToDisk,
                      onChanged: (v) => setLocal(() => draft.saveToDisk = v),
                    ),
                  ],
                  if (draft.provider == ImageGenProvider.custom) ...<Widget>[
                    const Divider(height: 26),
                    const Text('自定义接口模板',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    const Text(
                      '占位符：{{baseUrl}} {{prompt}} {{negative}} {{model}} {{size}} {{n}}',
                      style: TextStyle(fontSize: 10, color: SoulForgeTheme.ash, height: 1.5),
                    ),
                    const SizedBox(height: 10),
                    _Field(controller: customUrlCtrl, label: '完整请求地址'),
                    const SizedBox(height: 10),
                    _Field(controller: customBodyCtrl, label: '请求体（JSON）', maxLines: 8),
                    const SizedBox(height: 10),
                    _Field(controller: customPathCtrl, label: '图片字段路径（如 data.0.b64_json）'),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<ImageResponseMode>(
                      isExpanded: true,
                      initialValue: draft.customResponseMode,
                      decoration: const InputDecoration(labelText: '响应解析'),
                      items: ImageResponseMode.values
                          .map((m) => DropdownMenuItem<ImageResponseMode>(
                                value: m,
                                child: Text(m.label, style: const TextStyle(fontSize: 11)),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setLocal(() => draft.customResponseMode = v);
                      },
                    ),
                  ],
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: SoulForgeTheme.ember.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      '生好的图会存到 images/generated/，对话里点图片可全屏查看。\n'
                      '聊天页右上角菜单「生成一张图」或 /img 命令都能用。',
                      style: TextStyle(fontSize: 11, height: 1.6, color: SoulForgeTheme.ember),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () async {
                await persist();
                if (!ctx.mounted) return;
                final service = ImageGenRegistry.instance.service;
                if (service == null) {
                  showSnack(ctx, '生图服务未初始化', error: true);
                  return;
                }
                showSnack(ctx, '正在生成测试图…');
                final outcome = await service.generate(prompt: '一只坐在书堆上的橘猫，插画风格');
                if (!ctx.mounted) return;
                if (!outcome.ok || outcome.image == null) {
                  showSnack(ctx, '生成失败：${outcome.error}', error: true);
                  return;
                }
                await showDialog<void>(
                  context: ctx,
                  builder: (inner) => AlertDialog(
                    title: const Text('测试图'),
                    content: Image.memory(outcome.image!.bytes, fit: BoxFit.contain),
                    actions: <Widget>[
                      TextButton(
                        onPressed: () => Navigator.pop(inner),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                );
              },
              child: const Text('保存并测试'),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text('common.cancel'.tr())),
            ElevatedButton(
              onPressed: () async {
                await persist();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }


  void _showSpriteSettings() {
    final renderer = SpriteRendererRegistry.instance.renderer;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('动态立绘'),
        content: SizedBox(
          width: dialogWidth(context, 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('当前渲染器：${renderer.rendererId}',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text(
                renderer.isAvailable ? '动态立绘可用' : '当前使用静态头像（未挂载渲染器）',
                style: TextStyle(
                  fontSize: 12,
                  color: renderer.isAvailable ? SoulForgeTheme.mint : SoulForgeTheme.ash,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: SoulForgeTheme.ember.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  '接口已预留（CharacterSpriteRenderer）：\n'
                  '· 表情切换 setExpression\n'
                  '· 动作播放 playMotion\n'
                  '· 位置/缩放/透明度 setTransform\n'
                  '· 口型同步 setLipSync（配合语音输出）\n\n'
                  '实现任一渲染器（Live2D / 序列帧 / Rive / Spine）\n'
                  '并注册到 SpriteRendererRegistry 即可启用，插件也能通过\n'
                  'sprite:control 权限驱动立绘。',
                  style: TextStyle(fontSize: 11, height: 1.7, color: SoulForgeTheme.ember),
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }

  void _push(Widget screen) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen)).then((_) {
      if (mounted) setState(() {});
    });
  }

  /// 「关于」对话框。
  ///
  /// 为什么是对话框而不是独立页面：这里没有任何交互（只有可复制的文本和
  /// 两个跳转链接），做成页面反而要多一层导航栈，用户看完还得按返回。
  ///
  /// 展示项来自 [AppInfo.rows]——单一来源，加字段只改那一处。
  void _showAbout() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: <Widget>[
            Icon(Icons.auto_awesome, size: 18, color: SoulForgeTheme.ember),
            SizedBox(width: 8),
            Text('关于 SoulForge'),
          ],
        ),
        content: SizedBox(
          width: dialogWidth(context, 540),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'SillyTavern 兼容的 AI 角色扮演客户端。'
                  '角色卡、世界书、对话预设都能直接导入，'
                  '支持多家 API 后端与插件扩展。',
                  style: TextStyle(fontSize: 11, height: 1.6, color: SoulForgeTheme.ash),
                ),
                const SizedBox(height: 14),
                for (final row in AppInfo.rows) _aboutRow(ctx, row.label, row.value),
                const SizedBox(height: 10),
                const Divider(height: 1),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    const Text('本软件由 ',
                        style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
                    Text(
                      AppInfo.vendor,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: SoulForgeTheme.ember,
                      ),
                    ),
                    const Text(' 出品',
                        style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(
                text: AppInfo.rows.map((r) => '${r.label}: ${r.value}').join('\n'),
              ));
              showSnack(ctx, '已复制版本信息');
            },
            icon: const Icon(Icons.copy_all, size: 15),
            label: const Text('复制信息'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }

  /// 「关于」里的一行：标签 + 可复制的值。
  ///
  /// 链接**不做成可点跳转**：那需要引入 `url_launcher`，而它要给六个平台
  /// 各加一套原生配置，为了一个「关于」页的便利不值当。改成点击复制，
  /// 用户粘到浏览器即可——桌面端本来也常用这个动作。
  Widget _aboutRow(BuildContext ctx, String label, String value) {
    final isUrl = value.startsWith('http');
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 68,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
            ),
          ),
          Expanded(
            child: InkWell(
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: value));
                if (ctx.mounted) showSnack(ctx, '已复制：$value');
              },
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'Consolas',
                  color: isUrl ? SoulForgeTheme.mint : null,
                  decoration: isUrl ? TextDecoration.underline : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showPathInfo() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('数据目录'),
        content: SizedBox(
          width: dialogWidth(context, 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SelectableText(app.paths.root.path,
                  style: const TextStyle(fontSize: 12, fontFamily: 'Consolas')),
              const SizedBox(height: 12),
              const Text(
                '目录结构：\n'
                '  characters/   角色卡 PNG + JSON\n'
                '  chats/        对话记录（按角色分目录）\n'
                '  worlds/       世界书\n'
                '  presets/      对话预设\n'
                '  personas/     用户人格\n'
                '  regex/        正则脚本\n'
                '  quickreplies/ 快捷回复',
                style: TextStyle(fontSize: 11, height: 1.6, color: SoulForgeTheme.ash),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }

  Future<void> _exportBackup() async {
    try {
      final json = await app.exportBackup();
      final path = await saveFileWithDialog(
        suggestedName: 'soulforge-backup-${DateTime.now().millisecondsSinceEpoch}.json',
        bytes: utf8.encode(json),
        extensions: <String>['json'],
      );
      if (!mounted) return;
      if (path != null) showSnack(context, '备份已导出到 $path');
    } catch (e) {
      if (mounted) showSnack(context, '导出失败：$e', error: true);
    }
  }

  /// 从备份 JSON 恢复。
  ///
  /// 走「读字节」而不是「读路径」，这样网页版也能用。
  Future<void> _importBackup() async {
    final files = await pickFileBytesList(extensions: <String>['json']);
    if (!mounted) return;
    if (files.isEmpty) {
      final reason = lastFilePickerError;
      if (reason != null) {
        showSnack(context, '选择文件失败：$reason', error: true);
      }
      return;
    }

    final ok = await confirmDialog(
      context,
      title: '导入备份',
      message: '将按 id 覆盖合并：备份里的同 id 条目会替换本地版本，'
          '本地独有的数据保留。连接配置与设置也会被覆盖，确定继续？',
      confirmLabel: '导入',
    );
    if (!ok || !mounted) return;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(
          children: <Widget>[
            SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 16),
            Text('正在恢复…'),
          ],
        ),
      ),
    );

    BackupImportResult? result;
    String? failure;
    try {
      final text = utf8.decode(files.first.bytes, allowMalformed: true);
      result = await app.importBackup(text);
    } catch (e) {
      failure = e.toString();
    }

    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    if (!mounted) return;

    if (failure != null) {
      showSnack(context, '导入失败：$failure', error: true);
      return;
    }
    if (result == null) return;
    final res = result;
    if (!res.ok) {
      showSnack(context, res.errors.isEmpty ? '没有可导入的数据' : res.errors.first,
          error: true);
      return;
    }
    showSnack(context, '已恢复：${res.summary}');
    if (res.errors.isNotEmpty) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('${res.errors.length} 项未能导入'),
          content: SizedBox(
            width: dialogWidth(context, 480),
            child: ListView(
              shrinkWrap: true,
              children: res.errors.map((e) => Text('• $e')).toList(),
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('知道了')),
          ],
        ),
      );
    }
  }

  void _showExtensions() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('扩展'),
        content: SizedBox(
          width: dialogWidth(context, 560),
          height: dialogHeight(context, 400),
          child: app.extensionList.isEmpty
              ? const Center(
                  child: Text(
                    '还没有安装扩展。\n\n'
                    '扩展可以添加新的后端类型、提示词处理器、TTS 与图片生成能力。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: SoulForgeTheme.ash, height: 1.6),
                  ),
                )
              : ListView(
                  children: app.extensionList
                      .map((ext) => ListTile(
                            leading: const Icon(Icons.extension_outlined,
                                color: SoulForgeTheme.soulSoft),
                            title: Text(ext.name),
                            subtitle: Text('v${ext.version} · ${ext.type} · ${ext.author}',
                                style: const TextStyle(fontSize: 11)),
                            trailing: Switch(
                              value: ext.enabled,
                              onChanged: (v) async {
                                ext.enabled = v;
                                await app.saveExtension(ext);
                                if (ctx.mounted) Navigator.pop(ctx);
                              },
                            ),
                          ))
                      .toList(),
                ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: SoulForgeTheme.coalLight,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: Color(0xFF2A3040)),
        ),
        child: ListTile(
          onTap: onTap,
          leading: Icon(icon, size: 20, color: SoulForgeTheme.ember),
          title: Text(title, style: const TextStyle(fontSize: 13)),
          subtitle: Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
          ),
          trailing: const Icon(Icons.chevron_right, size: 18, color: SoulForgeTheme.ash),
          dense: true,
        ),
      ),
    );
  }
}

/// 设置弹窗里的单行/多行输入框（统一样式，少写重复代码）。
class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.label,
    this.obscure = false,
    this.maxLines = 1,
  });

  final TextEditingController controller;
  final String label;
  final bool obscure;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      maxLines: obscure ? 1 : maxLines,
      minLines: maxLines > 1 ? 3 : 1,
      style: const TextStyle(fontSize: 12, height: 1.4),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 12),
        isDense: true,
        border: const OutlineInputBorder(),
      ),
    );
  }
}
