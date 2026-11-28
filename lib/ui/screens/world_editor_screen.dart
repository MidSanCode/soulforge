import 'package:flutter/material.dart';

import '../../core/models/world_info.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 世界书列表页。
class WorldsScreen extends StatefulWidget {
  const WorldsScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<WorldsScreen> createState() => _WorldsScreenState();
}

class _WorldsScreenState extends State<WorldsScreen> {
  AppState get app => widget.appState;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: <Widget>[
            const Text('世界书'),
            const SizedBox(width: 10),
            Text('${app.worldList.length}',
                style: const TextStyle(fontSize: 13, color: SoulForgeTheme.ash)),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: '导入世界书 JSON',
            icon: const Icon(Icons.file_download_outlined),
            onPressed: _importWorld,
          ),
          IconButton(
            tooltip: '新建世界书',
            icon: const Icon(Icons.add),
            onPressed: _createWorld,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: app.worldList.isEmpty
          ? EmptyState(
              icon: Icons.menu_book_outlined,
              title: '还没有世界书',
              message: '世界书让角色「知道」设定：关键词命中时自动把条目注入提示词。\n'
                  '支持导入 SillyTavern 的世界书 JSON。',
              actionLabel: '导入世界书',
              onAction: _importWorld,
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: app.worldList.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final book = app.worldList[i];
                final enabled = app.settings.enabledWorldIds.contains(book.id);
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: SoulForgeTheme.soul.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.menu_book_outlined,
                              size: 20, color: SoulForgeTheme.soulSoft),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(book.name,
                                  style: const TextStyle(
                                      fontSize: 14, fontWeight: FontWeight.w600)),
                              const SizedBox(height: 2),
                              Text(
                                '${book.entries.length} 条条目 · 启用 ${book.enabledCount} · '
                                '扫描深度 ${book.scanDepth}',
                                style: const TextStyle(
                                    fontSize: 11, color: SoulForgeTheme.ash),
                              ),
                            ],
                          ),
                        ),
                        Tooltip(
                          message: enabled ? '全局生效中' : '点击全局启用',
                          child: Switch(
                            value: enabled,
                            onChanged: (v) async {
                              final ids = List<String>.from(app.settings.enabledWorldIds);
                              if (v) {
                                ids.add(book.id);
                              } else {
                                ids.remove(book.id);
                              }
                              app.settings.enabledWorldIds = ids;
                              await app.saveSettings();
                              setState(() {});
                            },
                          ),
                        ),
                        IconButton(
                          tooltip: '编辑',
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: () => _openEditor(book),
                        ),
                        IconButton(
                          tooltip: '删除',
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () => _deleteWorld(book),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  Future<void> _createWorld() async {
    final controller = TextEditingController(text: '新世界书');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建世界书'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: '名称'),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final book = WorldInfoBook(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name,
    );
    await app.saveWorld(book);
    if (!mounted) return;
    await _openEditor(book);
  }

  Future<void> _openEditor(WorldInfoBook book) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WorldEditorScreen(appState: app, book: book),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _importWorld() async {
    // 走字节而不是路径：浏览器里没有真实文件路径
    final picked = await pickFileBytes(extensions: <String>['json']);
    if (!mounted) return;
    if (picked == null) {
      final reason = lastFilePickerError;
      if (reason != null) showSnack(context, '选择文件失败：$reason', error: true);
      return;
    }
    final book = await app.importWorldBytes(picked.bytes, name: picked.name);
    if (!mounted) return;
    if (book == null) {
      showSnack(context, '导入失败：无法解析该文件', error: true);
    } else {
      showSnack(context, '已导入「${book.name}」，共 ${book.entries.length} 条条目');
    }
  }

  Future<void> _deleteWorld(WorldInfoBook book) async {
    final ok = await confirmDialog(context,
        title: '删除世界书',
        message: '确定删除「${book.name}」吗？其中的 ${book.entries.length} 条条目会一起删除。',
        confirmLabel: '删除',
        destructive: true);
    if (!ok) return;
    await app.deleteWorld(book.id);
    if (mounted) setState(() {});
  }
}

/// 世界书编辑器。
class WorldEditorScreen extends StatefulWidget {
  const WorldEditorScreen({super.key, required this.appState, required this.book});

  final AppState appState;
  final WorldInfoBook book;

  @override
  State<WorldEditorScreen> createState() => _WorldEditorScreenState();
}

class _WorldEditorScreenState extends State<WorldEditorScreen> {
  late final WorldInfoBook _book = widget.book;
  String _query = '';

  AppState get app => widget.appState;

  @override
  Widget build(BuildContext context) {
    final entries = _book.entries.where((e) {
      if (_query.trim().isEmpty) return true;
      final q = _query.toLowerCase();
      return e.title.toLowerCase().contains(q) ||
          e.keys.any((k) => k.toLowerCase().contains(q)) ||
          e.content.toLowerCase().contains(q);
    }).toList()
      ..sort((a, b) => b.order.compareTo(a.order));

    return Scaffold(
      appBar: AppBar(
        title: Text(_book.name),
        actions: <Widget>[
          IconButton(
            tooltip: '世界书设置',
            icon: const Icon(Icons.tune),
            onPressed: _editBookSettings,
          ),
          IconButton(
            tooltip: '导出为 ST 格式',
            icon: const Icon(Icons.ios_share),
            onPressed: _exportSt,
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editEntry(null),
        icon: const Icon(Icons.add),
        label: const Text('新条目'),
        backgroundColor: SoulForgeTheme.ember,
        foregroundColor: const Color(0xFF1A1208),
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              decoration: const InputDecoration(
                hintText: '搜索条目标题、关键词、内容…',
                prefixIcon: Icon(Icons.search, size: 20),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: entries.isEmpty
                ? EmptyState(
                    icon: Icons.article_outlined,
                    title: _book.entries.isEmpty ? '还没有条目' : '没有匹配的条目',
                    message: _book.entries.isEmpty
                        ? '条目会在聊天中出现关键词时自动注入。'
                        : null,
                    actionLabel: _book.entries.isEmpty ? '添加第一条条目' : null,
                    onAction: _book.entries.isEmpty ? () => _editEntry(null) : null,
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 90),
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final entry = entries[i];
                      return _EntryCard(
                        entry: entry,
                        onEdit: () => _editEntry(entry),
                        onDelete: () => _deleteEntry(entry),
                        onToggle: () async {
                          entry.disable = !entry.disable;
                          await app.saveWorld(_book);
                          setState(() {});
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _editBookSettings() async {
    final scanDepth = _book.scanDepth;
    final budget = _book.tokenBudget;
    var recursive = _book.recursive;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setInner) => AlertDialog(
          title: const Text('世界书设置'),
          content: SizedBox(
            width: dialogWidth(context, 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                LabeledField(
                  label: '扫描深度',
                  hint: '最近 N 条消息',
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Slider(
                          value: scanDepth.toDouble(),
                          min: 1,
                          max: 30,
                          divisions: 29,
                          label: '$scanDepth',
                          onChanged: (v) => setInner(() => _book.scanDepth = v.round()),
                        ),
                      ),
                      Text('${_book.scanDepth}'),
                    ],
                  ),
                ),
                LabeledField(
                  label: 'Token 预算',
                  hint: '世界书最多占用',
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Slider(
                          value: budget.toDouble(),
                          min: 128,
                          max: 8192,
                          divisions: 63,
                          label: '$budget',
                          onChanged: (v) => setInner(() => _book.tokenBudget = v.round()),
                        ),
                      ),
                      Text('${_book.tokenBudget}'),
                    ],
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('递归扫描'),
                  subtitle: const Text('已激活条目的内容也参与关键词匹配',
                      style: TextStyle(fontSize: 11)),
                  value: recursive,
                  onChanged: (v) => setInner(() {
                    recursive = v;
                    _book.recursive = v;
                  }),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
            ElevatedButton(
              onPressed: () async {
                await app.saveWorld(_book);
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

  Future<void> _exportSt() async {
    final json = app.worlds.exportSt(_book);
    final path = await saveFileWithDialog(
      suggestedName: '${_book.name}.json',
      bytes: json.codeUnits,
      extensions: <String>['json'],
    );
    if (mounted && path != null) showSnack(context, '已导出到 $path');
  }

  Future<void> _editEntry(WorldInfoEntry? entry) async {
    final result = await showDialog<WorldInfoEntry>(
      context: context,
      builder: (ctx) => WorldEntryDialog(
        entry: entry ??
            WorldInfoEntry(
              id: DateTime.now().microsecondsSinceEpoch.toString(),
              comment: '',
            ),
        isNew: entry == null,
      ),
    );
    if (result == null) return;

    final index = _book.entries.indexWhere((e) => e.id == result.id);
    if (index >= 0) {
      _book.entries[index] = result;
    } else {
      _book.entries.add(result);
    }
    await app.saveWorld(_book);
    if (mounted) setState(() {});
  }

  Future<void> _deleteEntry(WorldInfoEntry entry) async {
    final ok = await confirmDialog(context,
        title: '删除条目',
        message: '确定删除「${entry.title}」吗？',
        confirmLabel: '删除',
        destructive: true);
    if (!ok) return;
    _book.entries.removeWhere((e) => e.id == entry.id);
    await app.saveWorld(_book);
    if (mounted) setState(() {});
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({
    required this.entry,
    required this.onEdit,
    required this.onDelete,
    required this.onToggle,
  });

  final WorldInfoEntry entry;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: entry.disable ? 0.5 : 1,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  if (entry.constant)
                    const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: Tooltip(
                        message: '常驻条目（无需关键词）',
                        child: Icon(Icons.push_pin, size: 13, color: SoulForgeTheme.soul),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      entry.title,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: SoulForgeTheme.coalLighter,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      'order ${entry.order}',
                      style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                    ),
                  ),
                  Switch(value: !entry.disable, onChanged: (_) => onToggle()),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    onPressed: onEdit,
                    tooltip: '编辑',
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 17),
                    onPressed: onDelete,
                    tooltip: '删除',
                  ),
                ],
              ),
              if (entry.keys.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 6),
                  child: Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: entry.keys
                        .map((k) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: SoulForgeTheme.ember.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(k,
                                  style: const TextStyle(
                                      fontSize: 10, color: SoulForgeTheme.emberBright)),
                            ))
                        .toList(),
                  ),
                ),
              Text(
                entry.content,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, height: 1.5, color: Color(0xFFB8BEC9)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 条目编辑对话框。
class WorldEntryDialog extends StatefulWidget {
  const WorldEntryDialog({super.key, required this.entry, this.isNew = false});

  final WorldInfoEntry entry;
  final bool isNew;

  @override
  State<WorldEntryDialog> createState() => _WorldEntryDialogState();
}

class _WorldEntryDialogState extends State<WorldEntryDialog> {
  late final WorldInfoEntry _entry = widget.entry;
  late final TextEditingController _title = TextEditingController(text: _entry.comment);
  late final TextEditingController _keys = TextEditingController(text: _entry.keys.join(', '));
  late final TextEditingController _secondary =
      TextEditingController(text: _entry.secondaryKeys.join(', '));
  late final TextEditingController _content = TextEditingController(text: _entry.content);

  @override
  void dispose() {
    _title.dispose();
    _keys.dispose();
    _secondary.dispose();
    _content.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 760),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: <Widget>[
                  Text(widget.isNew ? '新建条目' : '编辑条目',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => Navigator.pop(context),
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
                    LabeledField(
                      label: '标题',
                      hint: '仅用于管理，不进入提示词',
                      child: TextField(
                        controller: _title,
                        decoration: const InputDecoration(hintText: '例如：魔法体系'),
                      ),
                    ),
                    LabeledField(
                      label: '关键词',
                      hint: '逗号分隔',
                      description: '聊天记录中出现任一关键词时激活此条目。',
                      child: TextField(
                        controller: _keys,
                        decoration: const InputDecoration(hintText: '魔法, mana, 施法'),
                      ),
                    ),
                    if (!_entry.constant)
                      LabeledField(
                        label: '次关键词',
                        hint: '可选',
                        child: TextField(
                          controller: _secondary,
                          decoration: const InputDecoration(hintText: '与逻辑配合使用'),
                        ),
                      ),
                    LabeledField(
                      label: '内容',
                      hint: '注入到提示词的文本',
                      child: TextField(
                        controller: _content,
                        minLines: 6,
                        maxLines: 14,
                        style: const TextStyle(fontSize: 13, height: 1.5),
                        decoration: const InputDecoration(
                          hintText: '支持 {{char}} {{user}} 等宏',
                        ),
                      ),
                    ),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('常驻', style: TextStyle(fontSize: 13)),
                            subtitle: const Text('无需关键词', style: TextStyle(fontSize: 10)),
                            value: _entry.constant,
                            onChanged: (v) => setState(() => _entry.constant = v),
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: TextFormField(
                              initialValue: _entry.order.toString(),
                              decoration: const InputDecoration(
                                labelText: 'Order',
                                helperText: '数字越大越靠前',
                                helperStyle: TextStyle(fontSize: 9),
                              ),
                              keyboardType: TextInputType.number,
                              onChanged: (v) => _entry.order = int.tryParse(v) ?? _entry.order,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: DropdownButtonFormField<WorldInfoPosition>(
   isExpanded: true,
                            initialValue: _entry.position,
                            decoration: const InputDecoration(labelText: '插入位置'),
                            items: const <DropdownMenuItem<WorldInfoPosition>>[
                              DropdownMenuItem(
                                  value: WorldInfoPosition.beforeChar,
                                  child: Text('角色定义之前')),
                              DropdownMenuItem(
                                  value: WorldInfoPosition.afterChar,
                                  child: Text('角色定义之后')),
                              DropdownMenuItem(
                                  value: WorldInfoPosition.atDepth,
                                  child: Text('聊天深度插入')),
                            ],
                            onChanged: (v) =>
                                setState(() => _entry.position = v ?? WorldInfoPosition.beforeChar),
                          ),
                        ),
                        if (_entry.position == WorldInfoPosition.atDepth) ...<Widget>[
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 100,
                            child: TextFormField(
                              initialValue: _entry.depth.toString(),
                              decoration: const InputDecoration(labelText: '深度'),
                              keyboardType: TextInputType.number,
                              onChanged: (v) => _entry.depth = int.tryParse(v) ?? 4,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: DropdownButtonFormField<WorldInfoLogic>(
   isExpanded: true,
                            initialValue: _entry.selectiveLogic,
                            decoration: const InputDecoration(labelText: '关键词逻辑'),
                            items: const <DropdownMenuItem<WorldInfoLogic>>[
                              DropdownMenuItem(value: WorldInfoLogic.any, child: Text('任一命中')),
                              DropdownMenuItem(value: WorldInfoLogic.all, child: Text('全部命中')),
                              DropdownMenuItem(value: WorldInfoLogic.notAll, child: Text('非全部命中')),
                              DropdownMenuItem(value: WorldInfoLogic.notAny, child: Text('主命中次未命中')),
                            ],
                            onChanged: (v) =>
                                setState(() => _entry.selectiveLogic = v ?? WorldInfoLogic.any),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 110,
                          child: TextFormField(
                            initialValue: _entry.probability.toString(),
                            decoration: const InputDecoration(labelText: '触发概率 %'),
                            keyboardType: TextInputType.number,
                            onChanged: (v) =>
                                _entry.probability = int.tryParse(v)?.clamp(0, 100) ?? 100,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      children: <Widget>[
                        _BoolChip(
                          label: '整词匹配',
                          value: _entry.matchWholeWords,
                          onChanged: (v) => setState(() => _entry.matchWholeWords = v),
                        ),
                        _BoolChip(
                          label: '区分大小写',
                          value: _entry.caseSensitive,
                          onChanged: (v) => setState(() => _entry.caseSensitive = v),
                        ),
                        _BoolChip(
                          label: '按概率触发',
                          value: _entry.useProbability,
                          onChanged: (v) => setState(() => _entry.useProbability = v),
                        ),
                        _BoolChip(
                          label: '参与递归',
                          value: !_entry.excludeRecursion,
                          onChanged: (v) => setState(() => _entry.excludeRecursion = !v),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () {
                      _entry.comment = _title.text.trim();
                      _entry.keys = _keys.text
                          .split(',')
                          .map((e) => e.trim())
                          .where((e) => e.isNotEmpty)
                          .toList();
                      _entry.secondaryKeys = _secondary.text
                          .split(',')
                          .map((e) => e.trim())
                          .where((e) => e.isNotEmpty)
                          .toList();
                      _entry.content = _content.text;
                      Navigator.pop(context, _entry);
                    },
                    child: const Text('保存'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BoolChip extends StatelessWidget {
  const _BoolChip({required this.label, required this.value, required this.onChanged});

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      label: Text(label, style: const TextStyle(fontSize: 11)),
      selected: value,
      onSelected: onChanged,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }
}
