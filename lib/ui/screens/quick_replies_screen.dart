import 'package:flutter/material.dart';

import '../../core/models/extensions.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 快捷回复管理。
class QuickRepliesScreen extends StatefulWidget {
  const QuickRepliesScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<QuickRepliesScreen> createState() => _QuickRepliesScreenState();
}

class _QuickRepliesScreenState extends State<QuickRepliesScreen> {
  AppState get app => widget.appState;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('快捷回复'),
        actions: <Widget>[
          IconButton(
            tooltip: '新建',
            icon: const Icon(Icons.add),
            onPressed: () => _edit(null),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: app.quickReplyList.isEmpty
          ? EmptyState(
              icon: Icons.bolt,
              title: '还没有快捷回复',
              message: '把常用短语、斜杠命令存成按钮，聊天页一键调用。',
              actionLabel: '创建快捷回复',
              onAction: () => _edit(null),
            )
          // ExcludeSemantics 是绕引擎 bug 的补丁，不是设计选择：
          // ReorderableListView 会给每个条目注册「自定义无障碍动作」，
          // 而 Flutter 引擎的 Windows 无障碍桥对这类动作的状态会走岔
          // （flutter#103808）。走岔之后**后续每一次**语义树更新都会报
          // `Failed to update ui::AXTree, error: 50 ... Nodes left pending`，
          // 也就是「关弹窗、切页面时冒出来的一串 AXTree 报错」。
          // 代价：这一页对屏幕阅读器不可见，换来整棵语义树不再坏掉。
          // 引擎修好后删掉这层 ExcludeSemantics 即可。
          : ExcludeSemantics(
              child: ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: app.quickReplyList.length,
              onReorderItem: (oldIndex, newIndex) async {
                final list = List<QuickReply>.from(app.quickReplyList);
                final item = list.removeAt(oldIndex);
                list.insert(newIndex, item);
                await app.saveQuickReplies(list);
                if (mounted) setState(() {});
              },
              itemBuilder: (context, i) {
                final qr = app.quickReplyList[i];
                return Container(
                  key: ValueKey(qr.id),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                      child: Row(
                        children: <Widget>[
                          ReorderableDragStartListener(
                            index: i,
                            child: const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 4),
                              child: Icon(Icons.drag_indicator,
                                  size: 16, color: SoulForgeTheme.ash),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(qr.label,
                                    style: const TextStyle(
                                        fontSize: 13, fontWeight: FontWeight.w600)),
                                const SizedBox(height: 2),
                                Text(
                                  qr.message,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontFamily: 'Consolas',
                                      color: SoulForgeTheme.ash),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 17),
                            onPressed: () => _edit(qr),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 17),
                            onPressed: () async {
                              final list = List<QuickReply>.from(app.quickReplyList)
                                ..removeAt(i);
                              await app.saveQuickReplies(list);
                              if (mounted) setState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
              ),
            ),
    );
  }

  Future<void> _edit(QuickReply? existing) async {
    final qr = existing ??
        QuickReply(
          id: 'qr_${DateTime.now().microsecondsSinceEpoch}',
          label: '新按钮',
          message: '',
        );

    final labelCtrl = TextEditingController(text: qr.label);
    final msgCtrl = TextEditingController(text: qr.message);
    var injectAs = qr.injectAs;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setInner) => AlertDialog(
          title: Text(existing == null ? '新建快捷回复' : '编辑快捷回复'),
          content: SizedBox(
            width: dialogWidth(context, 480),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                LabeledField(
                  label: '按钮文字',
                  child: TextField(controller: labelCtrl, autofocus: true),
                ),
                LabeledField(
                  label: '内容',
                  hint: '支持斜杠命令',
                  description: '以 / 开头时作为命令执行，例如 /continue、/regen。',
                  child: TextField(
                    controller: msgCtrl,
                    minLines: 3,
                    maxLines: 8,
                    style: const TextStyle(fontSize: 12, height: 1.5),
                  ),
                ),
                LabeledField(
                  label: '插入为',
                  child: DropdownButtonFormField<String>(
   isExpanded: true,
                    initialValue: injectAs,
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(value: 'user', child: Text('直接发送（用户消息）')),
                      DropdownMenuItem(value: 'draft', child: Text('填入输入框（可编辑）')),
                    ],
                    onChanged: (v) => setInner(() => injectAs = v ?? 'user'),
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            ElevatedButton(
              onPressed: () async {
                qr
                  ..label = labelCtrl.text.trim().isEmpty ? '按钮' : labelCtrl.text.trim()
                  ..message = msgCtrl.text
                  ..injectAs = injectAs;
                final list = List<QuickReply>.from(app.quickReplyList);
                final index = list.indexWhere((e) => e.id == qr.id);
                if (index >= 0) {
                  list[index] = qr;
                } else {
                  list.add(qr);
                }
                await app.saveQuickReplies(list);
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
