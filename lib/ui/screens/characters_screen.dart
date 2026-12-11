import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/io/repositories.dart';
import '../../core/models/character.dart';
import '../../core/plugins/plugin_manager.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/common.dart';
import 'character_edit_screen.dart';
import 'character_forge_screen.dart';
import 'chat_screen.dart';
import 'iteration_screen.dart';
import 'pack_dialogs.dart';

/// 角色库。
class CharactersScreen extends StatefulWidget {
  const CharactersScreen({super.key, required this.appState, this.pluginManager});

  final AppState appState;
  final PluginManager? pluginManager;

  @override
  State<CharactersScreen> createState() => _CharactersScreenState();
}

class _CharactersScreenState extends State<CharactersScreen> {
  String _query = '';
  bool _importing = false;
  final Set<String> _tagFilter = <String>{};

  AppState get app => widget.appState;

  @override
  Widget build(BuildContext context) {
    final all = app.characterList;
    final tags = <String>{
      for (final c in all) ...c.tags,
    }.toList()..sort();

    final filtered = all.where((c) {
      if (_tagFilter.isNotEmpty && !c.tags.any(_tagFilter.contains)) return false;
      if (_query.trim().isEmpty) return true;
      final q = _query.toLowerCase();
      return c.name.toLowerCase().contains(q) ||
          c.description.toLowerCase().contains(q) ||
          c.tags.any((t) => t.toLowerCase().contains(q)) ||
          c.creator.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: <Widget>[
            const Text('角色库'),
            const SizedBox(width: 10),
            Text(
              '${all.length}',
              style: const TextStyle(fontSize: 13, color: SoulForgeTheme.ash),
            ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: '导入角色卡 (PNG/JSON)',
            onPressed: _importing ? null : _importDialog,
            icon: _importing
                ? const SizedBox(
                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.file_download_outlined),
          ),
          IconButton(
            tooltip: 'AI 锻造角色',
            onPressed: _forgeCharacter,
            icon: const Icon(Icons.auto_awesome),
          ),
          IconButton(
            tooltip: '新建角色',
            onPressed: _createCharacter,
            icon: const Icon(Icons.add),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    decoration: const InputDecoration(
                      hintText: '搜索角色名、描述、标签…',
                      prefixIcon: Icon(Icons.search, size: 20),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
              ],
            ),
          ),
          if (tags.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: <Widget>[
                  for (final tag in tags.take(24))
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        label: Text(tag),
                        selected: _tagFilter.contains(tag),
                        onSelected: (sel) => setState(() {
                          if (sel) {
                            _tagFilter.add(tag);
                          } else {
                            _tagFilter.remove(tag);
                          }
                        }),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: filtered.isEmpty
                ? EmptyState(
                    icon: Icons.people_outline,
                    title: all.isEmpty ? '还没有角色' : '没有匹配的角色',
                    message: all.isEmpty
                        ? '导入 SillyTavern 的 PNG 角色卡，或从零创建一个角色。'
                        : '换个关键词，或清除标签筛选试试。',
                    actionLabel: all.isEmpty ? '导入角色卡' : null,
                    onAction: all.isEmpty ? _importDialog : null,
                  )
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    // 列数按屏宽算，不能用 maxCrossAxisExtent 自动分配：
                    // 360dp 的手机上它会把 328dp 切成 2 列，每列只剩 158dp，
                    // 卡片里的头像 + 三个操作按钮根本放不下（横向溢出 12px）。
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: _gridColumns(context),
                      // 单列时卡片很宽，描述用不到三行，高度可以压紧一点，
                      // 一屏能多看到一个角色
                      mainAxisExtent: _gridColumns(context) == 1 ? 150 : 168,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (context, i) {
                      final card = filtered[i];
                      return CharacterTile(
                        card: card,
                        avatarLoader: () => app.characters.readAvatar(card.id),
                        avatarRevision: app.avatarRevisionOf(card.id),
                        onTap: () => _openCharacter(card),
                        onEdit: () => _editCharacter(card),
                        onChat: () => _startChat(card),
                        onExport: () => _exportCharacter(card),
                        onDelete: () => _deleteCharacter(card),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  /// 角色网格的列数：手机 1 列、平板 2 列、桌面按宽度铺开。
  int _gridColumns(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 1100) return 4;
    if (width >= 820) return 3;
    if (width >= 560) return 2;
    return 1;
  }

  Future<void> _openCharacter(CharacterCard card) async {
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => CharacterDetailDialog(
        card: card,
        avatarLoader: () => app.characters.readAvatar(card.id),
        avatarRevision: app.avatarRevisionOf(card.id),
        chatCount: app.chatsFor(card.id).length,
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'chat':
        _startChat(card);
        break;
      case 'edit':
        _editCharacter(card);
        break;
      case 'export':
        await _exportCharacter(card);
        break;
      case 'delete':
        await _deleteCharacter(card);
        break;
      case 'iterate':
        await _iterateCharacter(card);
        break;
      case 'forge':
        await _forgeCharacter();
        break;
    }
  }

  /// 打开 AI 迭代界面。
  Future<void> _iterateCharacter(CharacterCard card) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => IterationScreen(appState: app, character: card),
      ),
    );
    if (mounted) setState(() {});
  }

  /// 打开 AI 锻造界面，成功后自动开始对话。
  Future<void> _forgeCharacter() async {
    final created = await Navigator.of(context).push<CharacterCard>(
      MaterialPageRoute<CharacterCard>(
        builder: (_) => CharacterForgeScreen(appState: app),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (created != null) {
      showSnack(context, '已创建「${created.name}」，可以开始对话了');
    }
  }

  Future<void> _startChat(CharacterCard card) async {
    final greetings = card.allGreetings;
    int chosen = 0;

    if (greetings.length > 1) {
      final picked = await showDialog<int>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('选择开场白'),
          content: SizedBox(
            width: dialogWidth(context, 520),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: greetings.length,
              separatorBuilder: (_, _) => const Divider(height: 12),
              itemBuilder: (c, i) => InkWell(
                onTap: () => Navigator.pop(c, i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    i == 0 ? '[默认] ${greetings[i]}' : greetings[i],
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ],
        ),
      );
      if (picked == null) return;
      chosen = picked;
    }

    if (!mounted) return;
    final chat = await app.createChat(card, greetingIndex: chosen);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(appState: app, chat: chat),
      ),
    );
  }

  Future<void> _editCharacter(CharacterCard card) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CharacterEditScreen(appState: app, character: card),
      ),
    );
  }

  Future<void> _createCharacter() async {
    final card = CharacterCard(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: '新角色',
      firstMessage: '{{char}} 看了你一眼。',
    );
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CharacterEditScreen(appState: app, character: card, isNew: true),
      ),
    );
  }

  Future<void> _deleteCharacter(CharacterCard card) async {
    final ok = await confirmDialog(
      context,
      title: '删除角色',
      message: '确定删除「${card.name}」吗？该角色的全部对话记录也会一起删除，此操作不可撤销。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok) return;
    await app.deleteCharacter(card.id);
    if (!mounted) return;
    showSnack(context, '已删除 ${card.name}');
  }

  Future<void> _exportCharacter(CharacterCard card) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('导出 ${card.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              '选择导出格式：',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 16),
            _ExportOption(
              icon: Icons.inventory_2_outlined,
              title: 'SoulForge 角色包 (.sfpack)',
              subtitle: '包含角色、头像、世界书、预设、正则 —— 可签名验证来源',
              onTap: () => Navigator.pop(ctx, 'sfpack'),
            ),
            const SizedBox(height: 8),
            _ExportOption(
              icon: Icons.image_outlined,
              title: 'PNG 角色卡 (.png)',
              subtitle: '兼容 SillyTavern / TavernAI / RisuAI',
              onTap: () => Navigator.pop(ctx, 'png'),
            ),
            const SizedBox(height: 8),
            _ExportOption(
              icon: Icons.data_object,
              title: '角色卡 JSON (.json)',
              subtitle: 'Character Card V2 纯文本',
              onTap: () => Navigator.pop(ctx, 'json'),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
        ],
      ),
    );

    if (choice == null || !mounted) return;

    switch (choice) {
      case 'sfpack':
        final path = await showDialog<String>(
          context: context,
          builder: (_) => ExportPackDialog(appState: app, character: card),
        );
        if (!mounted) return;
        if (path != null) {
          showSnack(context, '已导出到 $path');
        }
        break;
      case 'png':
        await _exportPng(card);
        break;
      case 'json':
        await _exportJson(card);
        break;
    }
  }

  Future<void> _exportPng(CharacterCard card) async {
    final png = await app.characters.exportPng(card);
    if (!mounted) return;
    final path = await saveFileWithDialog(
      suggestedName: '${card.name}.png',
      bytes: png,
      extensions: <String>['png'],
    );
    if (!mounted) return;
    if (path != null) {
      showSnack(context, '已导出到 $path（${(png.lengthInBytes / 1024).toStringAsFixed(1)} KB）');
    }
  }

  Future<void> _exportJson(CharacterCard card) async {
    final json = card.toV2JsonString();
    if (!mounted) return;
    final path = await saveFileWithDialog(
      suggestedName: '${card.name}.json',
      bytes: json.codeUnits,
      extensions: <String>['json'],
    );
    if (!mounted) return;
    if (path != null) showSnack(context, '已导出到 $path');
  }

  Future<void> _importDialog() async {
    final mode = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入角色'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('支持 SillyTavern / TavernAI 的 PNG 角色卡、V1/V2/V3 JSON。',
                style: TextStyle(color: SoulForgeTheme.ash, fontSize: 13)),
            const SizedBox(height: 16),
            _ImportOption(
              icon: Icons.image_outlined,
              title: 'PNG 角色卡',
              subtitle: '从 PNG 中读取内嵌的 chara 数据',
              onTap: () => Navigator.pop(ctx, 'png'),
            ),
            const SizedBox(height: 8),
            _ImportOption(
              icon: Icons.data_object,
              title: 'JSON 文件',
              subtitle: '单个或数组形式的角色卡',
              onTap: () => Navigator.pop(ctx, 'json'),
            ),
            const SizedBox(height: 8),
            _ImportOption(
              icon: Icons.inventory_2_outlined,
              title: 'SoulForge 角色包 (.sfpack)',
              subtitle: '含头像、世界书、预设、正则 —— 自动校验与验签',
              onTap: () => Navigator.pop(ctx, 'sfpack'),
            ),
            // 浏览器没有目录概念，这个入口在 Web 上只会点了没反应
            if (!kIsWeb) ...<Widget>[
              const SizedBox(height: 8),
              _ImportOption(
                icon: Icons.folder_open,
                title: '角色文件夹',
                subtitle: '批量导入整个 characters 目录',
                onTap: () => Navigator.pop(ctx, 'dir'),
              ),
            ],
          ],
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        ],
      ),
    );
    if (mode == null || !mounted) return;

    if (mode == 'sfpack') {
      await showDialog<void>(
        context: context,
        builder: (_) => ImportPackDialog(appState: app),
      );
      if (mounted) setState(() {});
      return;
    }

    setState(() => _importing = true);
    try {
      if (mode == 'dir') {
        final path = await pickDirectoryPath();
        if (path == null) return;
        final result = await app.importCharacterDirectory(path);
        if (!mounted) return;
        _showImportResult(result);
      } else {
        // 一律走「读字节」而不是「读路径」：
        // 浏览器里没有真实文件路径，path 要么是 null 要么是 blob: 临时地址，
        // 拿它去 File.readAsBytes 必然失败 —— 这就是网页版导入没反应的原因。
        final files = await pickFileBytesList(
          extensions: mode == 'png' ? <String>['png'] : <String>['json'],
        );
        if (!mounted) return;
        if (files.isEmpty) {
          final reason = lastFilePickerError;
          showSnack(
            context,
            reason == null ? '没有选择文件' : '选择文件失败：$reason',
            error: reason != null,
          );
          return;
        }
        final imported = <CharacterCard>[];
        final errors = <String>[];
        for (final file in files) {
          final result = await app.importCharacterBytes(
            file.bytes,
            fileName: file.name,
          );
          imported.addAll(result.cards);
          if (result.message != null) errors.add('${file.name}：${result.message}');
        }
        if (!mounted) return;
        _showImportResult(ImportResult(cards: imported, errors: errors));
      }
    } catch (e) {
      if (mounted) showSnack(context, '导入失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _showImportResult(ImportResult result) {
    if (result.ok) {
      showSnack(context, '成功导入 ${result.cards.length} 个角色');
    } else {
      showSnack(context, result.message ?? '未导入任何角色', error: true);
    }
    if (result.hasErrors) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('部分文件导入失败'),
          content: SizedBox(
            width: dialogWidth(context, 480),
            child: ListView(
              shrinkWrap: true,
              children: result.errors.map((e) => Text('• $e')).toList(),
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('知道了')),
          ],
        ),
      );
    }
  }
}

class _ImportOption extends StatelessWidget {
  const _ImportOption({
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: SoulForgeTheme.coalLighter,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF323A4C)),
        ),
        child: Row(
          children: <Widget>[
            Icon(icon, color: SoulForgeTheme.ember, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(subtitle,
                      style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: SoulForgeTheme.ash, size: 18),
          ],
        ),
      ),
    );
  }
}

/// 导出格式选项。
class _ExportOption extends StatelessWidget {
  const _ExportOption({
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: SoulForgeTheme.coalLighter,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF323A4C)),
        ),
        child: Row(
          children: <Widget>[
            Icon(icon, color: SoulForgeTheme.ember, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  Text(subtitle,
                      style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: SoulForgeTheme.ash, size: 18),
          ],
        ),
      ),
    );
  }
}

/// 角色卡片。
class CharacterTile extends StatelessWidget {
  const CharacterTile({
    super.key,
    required this.card,
    required this.avatarLoader,
    required this.avatarRevision,
    required this.onTap,
    required this.onEdit,
    required this.onChat,
    required this.onExport,
    required this.onDelete,
  });

  final CharacterCard card;
  final Future<Uint8List?> Function() avatarLoader;

  /// 头像版本号：变了才重新读文件（见 `AppState.avatarRevisionOf`）。
  final Object? avatarRevision;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onChat;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              CharacterAvatar(
                loader: avatarLoader,
                name: card.name,
                size: 62,
                revision: avatarRevision,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      card.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                    ),
                    const SizedBox(height: 4),
                    Expanded(
                      child: Text(
                        card.summary.isEmpty ? '（无描述）' : card.summary,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          color: SoulForgeTheme.ash,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        if (card.tags.isNotEmpty)
                          Flexible(
                            child: Text(
                              card.tags.take(2).join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                color: SoulForgeTheme.soulSoft,
                              ),
                            ),
                          ),
                        const Spacer(),
                        _MiniIcon(icon: Icons.chat_bubble_outline, onTap: onChat, tooltip: '开始对话'),
                        _MiniIcon(icon: Icons.edit_outlined, onTap: onEdit, tooltip: '编辑'),
                        // 导出和删除收进菜单：卡片最窄只有 156dp，
                        // 四个并排图标会横向溢出；导出也不该藏在详情弹窗里。
                        _TileMenu(onExport: onExport, onDelete: onDelete),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniIcon extends StatelessWidget {
  const _MiniIcon({required this.icon, required this.onTap, required this.tooltip});

  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        // 40dp 是手机上好点中的下限。原来是 24dp（padding 4 + icon 16），
        // 三个按钮挤在卡片右下角，手指根本戳不准。
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(icon, size: 18, color: SoulForgeTheme.ash),
        ),
      ),
    );
  }
}

/// 卡片右下角的「更多」菜单：导出 / 删除。
class _TileMenu extends StatelessWidget {
  const _TileMenu({required this.onExport, required this.onDelete});

  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 40,
      height: 40,
      child: PopupMenuButton<String>(
        tooltip: '更多',
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.more_vert, size: 18, color: SoulForgeTheme.ash),
        onSelected: (value) {
          switch (value) {
            case 'export':
              onExport();
              break;
            case 'delete':
              onDelete();
              break;
          }
        },
        itemBuilder: (_) => const <PopupMenuEntry<String>>[
          PopupMenuItem<String>(
            value: 'export',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.ios_share, size: 18),
              title: Text('导出'),
            ),
          ),
          PopupMenuItem<String>(
            value: 'delete',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.delete_outline, size: 18, color: SoulForgeTheme.blood),
              title: Text('删除', style: TextStyle(color: SoulForgeTheme.blood)),
            ),
          ),
        ],
      ),
    );
  }
}

/// 角色详情弹窗。
class CharacterDetailDialog extends StatelessWidget {
  const CharacterDetailDialog({
    super.key,
    required this.card,
    required this.avatarLoader,
    this.avatarRevision,
    this.chatCount = 0,
  });

  final CharacterCard card;
  final Future<Uint8List?> Function() avatarLoader;
  final Object? avatarRevision;
  final int chatCount;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: <Widget>[
                  CharacterAvatar(
                    loader: avatarLoader,
                    name: card.name,
                    size: 76,
                    revision: avatarRevision,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(card.name,
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text(
                          <String>[
                            if (card.creator.isNotEmpty) '作者 ${card.creator}',
                            if (card.characterVersion.isNotEmpty) 'v${card.characterVersion}',
                            '$chatCount 段对话',
                            card.specVersion,
                          ].join(' · '),
                          style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: card.tags
                              .map((t) => Chip(
                                    label: Text(t),
                                    visualDensity: VisualDensity.compact,
                                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ))
                              .toList(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _section('角色描述', card.description),
                    _section('性格', card.personality),
                    _section('场景', card.scenario),
                    _section('开场白', card.firstMessage),
                    if (card.alternateGreetings.isNotEmpty)
                      _section('备用开场白 (${card.alternateGreetings.length})',
                          card.alternateGreetings.map((g) => '· $g').join('\n\n')),
                    _section('对话示例', card.messageExample),
                    _section('作者注', card.creatorNotes),
                    if (card.characterBook != null)
                      _section('内嵌世界书',
                          '${card.characterBook!.name} · ${card.characterBook!.entries.length} 条条目'),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              // 五个按钮并排在手机宽度上会溢出（320dp 时溢出 200+px），
              // 换成 Wrap 让它自动换行
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: <Widget>[
                  TextButton.icon(
                    onPressed: () => Navigator.pop(context, 'export'),
                    icon: const Icon(Icons.ios_share, size: 16),
                    label: const Text('导出'),
                  ),
                  TextButton.icon(
                    onPressed: () => Navigator.pop(context, 'delete'),
                    icon: const Icon(Icons.delete_outline, size: 16, color: SoulForgeTheme.blood),
                    label: const Text('删除', style: TextStyle(color: SoulForgeTheme.blood)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(context, 'iterate'),
                    icon: const Icon(Icons.auto_fix_high, size: 16),
                    label: const Text('AI 迭代'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(context, 'edit'),
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('编辑'),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => Navigator.pop(context, 'chat'),
                    icon: const Icon(Icons.chat_bubble_outline, size: 16),
                    label: const Text('开始对话'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String title, String content) {
    if (content.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: SoulForgeTheme.ember,
                letterSpacing: 0.4,
              )),
          const SizedBox(height: 6),
          SelectableText(content,
              style: const TextStyle(fontSize: 13, height: 1.55)),
        ],
      ),
    );
  }
}
