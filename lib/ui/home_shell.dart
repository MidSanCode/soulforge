import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../core/plugins/plugin_manager.dart';
import '../state/app_state.dart';
import 'screens/characters_screen.dart';
import 'screens/chats_screen.dart';
import 'screens/groups_screen.dart';
import 'screens/plugins_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/world_editor_screen.dart';
import 'theme.dart';

/// 主壳：左侧导航 + 内容区。
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.appState, this.pluginManager});

  final AppState appState;
  final PluginManager? pluginManager;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  Timer? _pumpTimer;

  late final PluginManager _plugins;

  static const List<_NavItem> _items = <_NavItem>[
    _NavItem(Icons.chat_bubble_outline, Icons.chat_bubble, 'nav.chats'),
    _NavItem(Icons.people_outline, Icons.people, 'nav.characters'),
    _NavItem(Icons.groups_outlined, Icons.groups, 'nav.groups'),
    _NavItem(Icons.menu_book_outlined, Icons.menu_book, 'nav.worlds'),
    _NavItem(Icons.extension_outlined, Icons.extension, 'nav.plugins'),
    _NavItem(Icons.settings_outlined, Icons.settings, 'nav.settings'),
  ];

  @override
  void initState() {
    super.initState();
    _plugins = widget.pluginManager ?? PluginManager(appState: widget.appState);
    // 启动后异步激活已启用的插件
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // 先升级内置插件，再激活：顺序反了就会先跑起老版本，
      // 新工具要等下次启动才出现。
      await _plugins.upgradeBuiltinPlugins();
      await _plugins.activateAll();
    });
    // 周期泵：处理插件排队的异步调用（网络、AI 等）
    _pumpTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      _plugins.pumpAll();
    });
  }

  @override
  void dispose() {
    _pumpTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 900;
    final pages = <Widget>[
      ChatsScreen(appState: widget.appState, onOpenCharacter: () => setState(() => _index = 1)),
      CharactersScreen(appState: widget.appState, pluginManager: _plugins),
      GroupsScreen(appState: widget.appState),
      WorldsScreen(appState: widget.appState),
      PluginsScreen(appState: widget.appState, manager: _plugins),
      SettingsScreen(appState: widget.appState, pluginManager: _plugins),
    ];

    if (!isWide) {
      return Scaffold(
        body: IndexedStack(index: _index, children: pages),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() => _index = i),
          backgroundColor: SoulForgeTheme.coalLight,
          indicatorColor: const Color(0x33E0A458),
          destinations: _items
              .map((e) => NavigationDestination(
                    icon: Icon(e.icon, color: SoulForgeTheme.ash),
                    selectedIcon: Icon(e.activeIcon, color: SoulForgeTheme.ember),
                    label: e.labelKey.tr(),
                  ))
              .toList(),
        ),
      );
    }

    return Scaffold(
      body: Row(
        children: <Widget>[
          NavigationRail(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            labelType: NavigationRailLabelType.all,
            leading: const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: BrandMark(),
            ),
            destinations: _items
                .map((e) => NavigationRailDestination(
                      icon: Icon(e.icon),
                      selectedIcon: Icon(e.activeIcon),
                      label: Text(e.labelKey.tr()),
                    ))
                .toList(),
          ),
          const VerticalDivider(width: 1, thickness: 1),
          Expanded(child: IndexedStack(index: _index, children: pages)),
        ],
      ),
    );
  }
}

class _NavItem {
  const _NavItem(this.icon, this.activeIcon, this.labelKey);
  final IconData icon;
  final IconData activeIcon;

  /// 翻译 key，而不是写死的中文。
  final String labelKey;
}

/// 品牌标识。
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: <Color>[SoulForgeTheme.ember, SoulForgeTheme.soul],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(11),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: SoulForgeTheme.ember.withValues(alpha: 0.28),
                blurRadius: 14,
                spreadRadius: 1,
              ),
            ],
          ),
          child: const Icon(Icons.auto_awesome, color: Color(0xFF15171D), size: 21),
        ),
        if (!compact) ...<Widget>[
          const SizedBox(height: 6),
          const Text(
            'Soul',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: SoulForgeTheme.ember,
            ),
          ),
        ],
      ],
    );
  }
}
