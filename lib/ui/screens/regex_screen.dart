import 'package:flutter/material.dart';

import '../../core/models/extensions.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 正则脚本管理。
class RegexScreen extends StatefulWidget {
  const RegexScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<RegexScreen> createState() => _RegexScreenState();
}

class _RegexScreenState extends State<RegexScreen> {
  AppState get app => widget.appState;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('正则脚本'),
        actions: <Widget>[
          Row(
            children: <Widget>[
              const Text('全局启用', style: TextStyle(fontSize: 12)),
              Switch(
                value: app.settings.regexGlobalEnabled,
                onChanged: (v) async {
                  app.settings.regexGlobalEnabled = v;
                  await app.saveSettings();
                  setState(() {});
                },
              ),
            ],
          ),
          IconButton(
            tooltip: '新建脚本',
            icon: const Icon(Icons.add),
            onPressed: () => _edit(null),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: app.regexList.isEmpty
          ? EmptyState(
              icon: Icons.code,
              title: '还没有正则脚本',
              message: '用正则自动改写 AI 输出、清理格式，或注入提示词。\n'
                  '与 SillyTavern 的 Regex 扩展语法兼容。',
              actionLabel: '创建脚本',
              onAction: () => _edit(null),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: app.regexList.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final script = app.regexList[i];
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(script.name,
                                  style: const TextStyle(
                                      fontSize: 14, fontWeight: FontWeight.w600)),
                            ),
                            Switch(
                              value: !script.disabled,
                              onChanged: (v) async {
                                script.disabled = !v;
                                await app.saveRegex(script);
                                setState(() {});
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 17),
                              onPressed: () => _edit(script),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 17),
                              onPressed: () async {
                                final ok = await confirmDialog(context,
                                    title: '删除脚本',
                                    message: '确定删除「${script.name}」吗？',
                                    confirmLabel: '删除',
                                    destructive: true);
                                if (!ok) return;
                                await app.deleteRegex(script.id);
                                if (mounted) setState(() {});
                              },
                            ),
                          ],
                        ),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: SoulForgeTheme.coal,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                script.findRegex,
                                style: const TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'Consolas',
                                    color: SoulForgeTheme.emberBright),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '→ ${script.replaceString.isEmpty ? "(删除)" : script.replaceString}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'Consolas',
                                    color: SoulForgeTheme.mint),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 5,
                          children: script.placement
                              .map((p) => Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: SoulForgeTheme.soul.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(p.label,
                                        style: const TextStyle(
                                            fontSize: 9, color: SoulForgeTheme.soulSoft)),
                                  ))
                              .toList(),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  Future<void> _edit(RegexScript? existing) async {
    final script = existing ??
        RegexScript(
          id: 'regex_${DateTime.now().microsecondsSinceEpoch}',
          name: '新脚本',
          placement: <RegexTarget>[RegexTarget.aiOutput],
        );

    final nameCtrl = TextEditingController(text: script.name);
    final findCtrl = TextEditingController(text: script.findRegex);
    final replaceCtrl = TextEditingController(text: script.replaceString);
    final placement = Set<RegexTarget>.from(script.placement);

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setInner) => AlertDialog(
          title: Text(existing == null ? '新建正则脚本' : '编辑正则脚本'),
          content: SizedBox(
            width: dialogWidth(context, 560),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  LabeledField(
                    label: '名称',
                    child: TextField(controller: nameCtrl),
                  ),
                  LabeledField(
                    label: '查找正则',
                    hint: '支持 /pattern/flags',
                    child: TextField(
                      controller: findCtrl,
                      style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
                      decoration: const InputDecoration(
                        hintText: r'/（[\s\S]*?）/g 或普通正则',
                      ),
                    ),
                  ),
                  LabeledField(
                    label: '替换为',
                    hint: r'支持 $1 {{match}}',
                    description: r'用 $1 引用分组，{{match}} 引用整个匹配，留空则删除。',
                    child: TextField(
                      controller: replaceCtrl,
                      minLines: 2,
                      maxLines: 6,
                      style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
                    ),
                  ),
                  const Text('生效范围', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: RegexTarget.values
                        .map((t) => FilterChip(
                              label: Text(t.label, style: const TextStyle(fontSize: 11)),
                              selected: placement.contains(t),
                              onSelected: (sel) => setInner(() {
                                if (sel) {
                                  placement.add(t);
                                } else {
                                  placement.remove(t);
                                }
                              }),
                            ))
                        .toList(),
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            ElevatedButton(
              onPressed: () async {
                script
                  ..name = nameCtrl.text.trim().isEmpty ? 'Regex' : nameCtrl.text.trim()
                  ..findRegex = findCtrl.text
                  ..replaceString = replaceCtrl.text
                  ..placement = placement.isEmpty ? <RegexTarget>[RegexTarget.aiOutput] : placement.toList();
                await app.saveRegex(script);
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
}
