import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../theme.dart';

/// 选择单个文件，返回路径；取消返回 null。
///
/// Web 端没有真实路径（返回虚拟文件名），需要读内容请用 [pickFileBytes]。
Future<String?> pickFilePath({List<String>? extensions}) async {
  try {
    final result = await FilePicker.platform.pickFiles(
      type: extensions == null ? FileType.any : FileType.custom,
      allowedExtensions: extensions,
      dialogTitle: '选择文件',
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.first;
    // Web 端 path 是 blob: 临时地址或 null，读文件请用 [pickFileBytes]
    return file.path ?? file.name;
  } catch (e) {
    lastFilePickerError = e.toString();
    return null;
  }
}

/// 选择多个文件。
Future<List<String>> pickFilePaths({
  List<String>? extensions,
  bool allowMultiple = true,
}) async {
  try {
    final result = await FilePicker.platform.pickFiles(
      type: extensions == null ? FileType.any : FileType.custom,
      allowedExtensions: extensions,
      allowMultiple: allowMultiple,
      dialogTitle: '选择文件',
    );
    if (result == null) return <String>[];
    return result.files
        .map((f) => f.path ?? f.name)
        .where((e) => e.isNotEmpty)
        .toList();
  } catch (e) {
    lastFilePickerError = e.toString();
    return <String>[];
  }
}

/// 最近一次文件选择失败的原因。
///
/// 这些函数以前把异常全吞掉了，Web 上一旦失败就是「点了没反应」，
/// 用户根本不知道发生了什么。现在把原因记下来，调用方可以弹出来。
String? lastFilePickerError;

/// 选择文件并返回字节（跨平台，Web 也能用）。
///
/// 这是**推荐的导入方式**：不依赖真实文件路径。
Future<({String name, Uint8List bytes})?> pickFileBytes({List<String>? extensions}) async {
  final files = await pickFileBytesList(extensions: extensions, allowMultiple: false);
  return files.isEmpty ? null : files.first;
}

/// 选择多个文件并直接读出内容。
///
/// **Web 端导入必须走这个**：浏览器里没有真实路径，`PlatformFile.path`
/// 要么是 null，要么是 `blob:` 临时地址，拿它去读文件必然失败。
Future<List<({String name, Uint8List bytes})>> pickFileBytesList({
  List<String>? extensions,
  bool allowMultiple = true,
}) async {
  lastFilePickerError = null;
  try {
    final result = await FilePicker.platform.pickFiles(
      type: extensions == null ? FileType.any : FileType.custom,
      allowedExtensions: extensions,
      allowMultiple: allowMultiple,
      withData: true,
      dialogTitle: '选择文件',
    );
    if (result == null) return const <({String name, Uint8List bytes})>[];
    final out = <({String name, Uint8List bytes})>[];
    for (final file in result.files) {
      final bytes = file.bytes;
      if (bytes == null) {
        lastFilePickerError = '读不到「${file.name}」的内容';
        continue;
      }
      out.add((name: file.name, bytes: bytes));
    }
    return out;
  } catch (e) {
    lastFilePickerError = e.toString();
    return const <({String name, Uint8List bytes})>[];
  }
}

/// 选择目录（仅桌面端有效）。
Future<String?> pickDirectoryPath() async {
  try {
    return await FilePicker.platform.getDirectoryPath(dialogTitle: '选择目录');
  } catch (_) {
    return null;
  }
}

/// 保存文件。
///
/// 桌面端写真实文件并返回路径；Web 端触发浏览器下载，
/// 返回文件名（表示已交给浏览器）。
Future<String?> saveFileWithDialog({
  required String suggestedName,
  required List<int> bytes,
  List<String>? extensions,
}) async {
  try {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '保存文件',
      fileName: suggestedName,
      bytes: Uint8List.fromList(bytes),
      type: extensions == null ? FileType.any : FileType.custom,
      allowedExtensions: extensions,
    );
    return path ?? suggestedName;
  } catch (_) {
    return null;
  }
}

/// 统一的确认对话框。
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message, style: const TextStyle(height: 1.5)),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(cancelLabel)),
        ElevatedButton(
          style: destructive
              ? ElevatedButton.styleFrom(backgroundColor: SoulForgeTheme.blood, foregroundColor: Colors.white)
              : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// 显示提示条。
void showSnack(BuildContext context, String message, {bool error = false}) {
  showSnackOn(ScaffoldMessenger.of(context), message, error: error);
}

/// 用已经拿到的 messenger 弹提示条。
///
/// 页面要被 `pop` 掉时用这个：先把 messenger 取出来，再关页面，最后弹提示。
/// 反过来写（先弹再 pop）的话，SnackBar 会在关闭动画那一帧被搬到另一个
/// Scaffold 上，Windows 的无障碍桥会为此报一串 `Failed to update ui::AXTree`。
void showSnackOn(ScaffoldMessengerState messenger, String message, {bool error = false}) {
  messenger.showSnackBar(
    SnackBar(
      content: Row(
        children: <Widget>[
          Icon(
            error ? Icons.error_outline : Icons.check_circle_outline,
            size: 18,
            color: error ? SoulForgeTheme.blood : SoulForgeTheme.mint,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      ),
      duration: Duration(seconds: error ? 5 : 2),
    ),
  );
}

/// 空状态占位。
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: SoulForgeTheme.coalLighter,
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF323A4C)),
              ),
              child: Icon(icon, size: 32, color: SoulForgeTheme.ash),
            ),
            const SizedBox(height: 18),
            Text(title,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            if (message != null) ...<Widget>[
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: SoulForgeTheme.ash, height: 1.5),
                ),
              ),
            ],
            if (actionLabel != null && onAction != null) ...<Widget>[
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.add, size: 18),
                label: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}


/// 弹窗内容宽度。
///
/// 写死 `width: 560` 在手机上会直接溢出（360dp 的屏幕减去 AlertDialog 的
/// 内边距只剩两百多）。所有弹窗内容统一走这里，宽屏用设计值、窄屏自动收窄。
double dialogWidth(BuildContext context, double max) {
  final screen = MediaQuery.sizeOf(context).width;
  final available = screen - 120;
  if (available <= 160) return 160;
  return available < max ? available : max;
}

/// 弹窗内容高度。
///
/// 同理，`height: 420` 在横屏手机或键盘弹起时会把对话框顶出屏幕。
/// 这里扣掉标题栏、按钮区和安全边距，并避开软键盘。
double dialogHeight(BuildContext context, double max) {
  final media = MediaQuery.of(context);
  final available = media.size.height - media.viewInsets.bottom - 220;
  if (available <= 120) return 120;
  return available < max ? available : max;
}

/// 列表行尾的一个操作。
class RowAction {
  const RowAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool destructive;
}

/// 列表行尾的一排操作按钮。
///
/// 手机上并排三个图标按钮会把标题挤成省略号（每个按钮占 48dp，
/// 320dp 的屏幕光按钮就吃掉一半宽度）。所以窄屏折叠成「更多」菜单，
/// 宽屏保持并排、一眼可见。
class RowActions extends StatelessWidget {
  const RowActions({super.key, required this.actions});

  final List<RowAction> actions;

  /// 低于这个宽度就折叠。520 是「能舒服放下三个图标按钮 + 标题」的下限。
  static const double narrowBreakpoint = 520;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    final narrow = MediaQuery.sizeOf(context).width < narrowBreakpoint;

    if (!narrow) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final a in actions)
            IconButton(
              tooltip: a.label,
              icon: Icon(a.icon, size: 18),
              color: a.destructive ? SoulForgeTheme.blood : null,
              onPressed: a.onPressed,
            ),
        ],
      );
    }

    return PopupMenuButton<int>(
      tooltip: '更多操作',
      icon: const Icon(Icons.more_vert, size: 20),
      onSelected: (i) => actions[i].onPressed?.call(),
      itemBuilder: (context) => <PopupMenuEntry<int>>[
        for (var i = 0; i < actions.length; i++)
          PopupMenuItem<int>(
            value: i,
            enabled: actions[i].onPressed != null,
            child: Row(
              children: <Widget>[
                Icon(
                  actions[i].icon,
                  size: 18,
                  color: actions[i].destructive
                      ? SoulForgeTheme.blood
                      : SoulForgeTheme.ash,
                ),
                const SizedBox(width: 10),
                Text(
                  actions[i].label,
                  style: TextStyle(
                    fontSize: 13,
                    color: actions[i].destructive ? SoulForgeTheme.blood : null,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 分区标题。
///
/// 内部的横线依赖「有界宽度」才能画。Row / 横向 ListView 这类父组件会给
/// 非 flex 子项**无界宽约束**，此时 `Expanded` 会直接抛
/// `RenderFlex children have non-zero flex but incoming width constraints are unbounded`。
/// 所以这里先用 [LayoutBuilder] 判断，无界时退化成「只有标题」。
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing, this.padding});

  final String title;
  final Widget? trailing;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final style = const TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.6,
      color: SoulForgeTheme.ember,
    );
    final edge = padding ?? const EdgeInsets.fromLTRB(0, 20, 0, 8);

    return LayoutBuilder(
      builder: (context, constraints) {
        // 无界宽度：不能出现任何 Expanded / Flexible，退化成「只有标题」。
        if (!constraints.hasBoundedWidth) {
          return Padding(
            padding: edge,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(title, maxLines: 1, style: style),
                if (trailing != null) ...<Widget>[
                  const SizedBox(width: 8),
                  trailing!,
                ],
              ],
            ),
          );
        }

        return Padding(
          padding: edge,
          child: Row(
            children: <Widget>[
              // 标题 + 横线共享剩余空间；标题过长时截断而不是撑爆 Row
              Expanded(
                child: Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(child: Divider()),
                  ],
                ),
              ),
              if (trailing != null) ...<Widget>[
                const SizedBox(width: 8),
                // trailing 常见是一句说明或一排按钮，窄屏上必须能收缩，
                // 否则会顶出屏幕。最多占六成宽度，剩下的留给标题。
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.6),
                  child: trailing!,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// 带标签的表单字段。
class LabeledField extends StatelessWidget {
  const LabeledField({
    super.key,
    required this.label,
    required this.child,
    this.hint,
    this.description,
  });

  final String label;
  final Widget child;
  final String? hint;
  final String? description;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 标签 + 提示语在窄屏上放不下一行，用 Wrap 自动折行
          Wrap(
            spacing: 8,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(label,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              if (hint != null)
                Text(hint!,
                    style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
            ],
          ),
          const SizedBox(height: 6),
          child,
          if (description != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(description!,
                style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash, height: 1.4)),
          ],
        ],
      ),
    );
  }
}

/// 代码/多行文本编辑框。
class CodeField extends StatelessWidget {
  const CodeField({
    super.key,
    required this.controller,
    this.hintText,
    this.minLines = 3,
    this.maxLines,
    this.monospace = false,
  });

  final TextEditingController controller;
  final String? hintText;
  final int minLines;
  final int? maxLines;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      style: TextStyle(
        fontSize: 13,
        height: 1.5,
        fontFamily: monospace ? 'Consolas' : null,
      ),
      decoration: InputDecoration(hintText: hintText),
    );
  }
}

/// 数值滑块行。
class SliderRow extends StatelessWidget {
  const SliderRow({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.decimals = 1,
    this.suffix = '',
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final int? divisions;
  final int decimals;
  final String suffix;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 128,
            child: Text(label, style: const TextStyle(fontSize: 13)),
          ),
          Expanded(
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 56,
            child: Text(
              '${value.toStringAsFixed(decimals)}$suffix',
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 12, color: SoulForgeTheme.ash),
            ),
          ),
        ],
      ),
    );
  }
}

/// 可折叠区域。
class CollapsibleSection extends StatefulWidget {
  const CollapsibleSection({
    super.key,
    required this.title,
    required this.child,
    this.initiallyExpanded = false,
    this.trailing,
  });

  final String title;
  final Widget child;
  final bool initiallyExpanded;
  final Widget? trailing;

  @override
  State<CollapsibleSection> createState() => _CollapsibleSectionState();
}

class _CollapsibleSectionState extends State<CollapsibleSection> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: SoulForgeTheme.coalLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF2A3040)),
      ),
      child: Column(
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: <Widget>[
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: SoulForgeTheme.ash,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(widget.title,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                  if (widget.trailing != null) widget.trailing!,
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: widget.child,
            ),
        ],
      ),
    );
  }
}
