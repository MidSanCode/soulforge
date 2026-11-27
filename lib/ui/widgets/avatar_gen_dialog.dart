import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/media/imagegen/avatar_prompt.dart';
import '../../core/media/imagegen/avatar_service.dart';
import '../../core/media/imagegen/image_gen_types.dart';
import '../../core/models/character.dart';
import '../theme.dart';
import 'common.dart';

/// 生成结果。
///
/// 把提示词一起带回去：下次再生成时预填，也让用户能在角色卡里看到
/// 「这张图是用什么描述画的」。
class AvatarGenResult {
  const AvatarGenResult({
    required this.bytes,
    required this.prompt,
    required this.style,
  });

  final Uint8List bytes;
  final String prompt;
  final AvatarStyle style;
}

/// 「一键生成角色形象」对话框。
///
/// 流程刻意做成「先出提示词、再出图」：
/// 生图是按张计费的，直接拿模型写的第一版提示词去烧钱很容易翻车。
/// 用户在这里能看到提示词、改一改、再点生成。
///
/// 返回生成的图片字节；取消返回 null。
class AvatarGenDialog extends StatefulWidget {
  const AvatarGenDialog({
    super.key,
    required this.card,
    required this.service,
    this.initialPrompt = '',
    this.initialStyle = AvatarStyle.anime,
  });

  final CharacterCard card;
  final AvatarGenerationService service;

  /// 上次用过的提示词（再次生成时预填）。
  final String initialPrompt;
  final AvatarStyle initialStyle;

  @override
  State<AvatarGenDialog> createState() => _AvatarGenDialogState();
}

class _AvatarGenDialogState extends State<AvatarGenDialog> {
  late final TextEditingController _prompt =
      TextEditingController(text: widget.initialPrompt);
  late final TextEditingController _negative =
      TextEditingController(text: kDefaultAvatarNegative);
  late AvatarStyle _style = widget.initialStyle;
  late String _size = widget.service.imageGenConfig?.size ?? '1024x1024';

  bool _suggesting = false;
  bool _generating = false;
  String _note = '';

  Uint8List? _preview;
  String _previewPrompt = '';
  String _error = '';

  @override
  void initState() {
    super.initState();
    if (_prompt.text.trim().isEmpty) {
      // 一进来就放一条本地模板提示词，用户不点「AI 优化」也能直接生成
      _prompt.text = buildAvatarPrompt(widget.card, style: _style);
    }
  }

  @override
  void dispose() {
    _prompt.dispose();
    _negative.dispose();
    super.dispose();
  }

  Future<void> _suggest() async {
    setState(() {
      _suggesting = true;
      _note = '';
      _error = '';
    });
    final suggestion = await widget.service.suggestPrompt(
      widget.card,
      style: _style,
    );
    if (!mounted) return;
    setState(() {
      _suggesting = false;
      _prompt.text = suggestion.prompt;
      _negative.text = suggestion.negativePrompt;
      _note = suggestion.fromModel
          ? '提示词由 AI 根据角色设定生成'
          : suggestion.note;
    });
  }

  Future<void> _generate() async {
    final prompt = _prompt.text.trim();
    if (prompt.isEmpty) {
      setState(() => _error = '提示词不能为空');
      return;
    }
    setState(() {
      _generating = true;
      _error = '';
      _preview = null;
    });
    final outcome = await widget.service.generate(
      prompt: prompt,
      negativePrompt: _negative.text.trim(),
      size: _size,
      characterId: widget.card.id,
    );
    if (!mounted) return;
    setState(() {
      _generating = false;
      if (outcome.ok && outcome.image != null) {
        _preview = outcome.image!.bytes;
        _previewPrompt = outcome.prompt;
      } else {
        _error = outcome.error.isEmpty ? '生成失败' : outcome.error;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: <Widget>[
          const Icon(Icons.auto_awesome, size: 18, color: SoulForgeTheme.ember),
          const SizedBox(width: 8),
          const Expanded(child: Text('生成角色形象')),
        ],
      ),
      content: SizedBox(
        width: dialogWidth(context, 720),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (!widget.service.imageGenAvailable)
                _hint(
                  '还没配置生图引擎，先去 设置 → 图像生成 填好接口。'
                  '提示词这边可以先生成、复制到别处用。',
                  SoulForgeTheme.ember,
                ),
              // 窄屏上左右并排会把预览挤没，改成上下堆叠
              LayoutBuilder(
                builder: (context, constraints) {
                  final narrow = constraints.maxWidth < 520;
                  if (narrow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        _previewBox(size: constraints.maxWidth, height: 180),
                        const SizedBox(height: 12),
                        _controls(),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      _previewBox(),
                      const SizedBox(width: 16),
                      Expanded(child: _controls()),
                    ],
                  );
                },
              ),
              if (_error.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                _hint(_error, SoulForgeTheme.blood),
              ],
              if (_note.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                _hint(_note, SoulForgeTheme.ash),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _generating ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        TextButton.icon(
          onPressed: (_generating || _suggesting || !widget.service.imageGenAvailable)
              ? null
              : _generate,
          icon: _generating
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh, size: 16),
          label: Text(_generating ? '生成中…' : '再生成一张'),
        ),
        ElevatedButton(
          onPressed: _preview == null
              ? null
              : () => Navigator.pop(
                    context,
                    AvatarGenResult(
                      bytes: _preview!,
                      prompt: _prompt.text.trim(),
                      style: _style,
                    ),
                  ),
          child: const Text('使用这张'),
        ),
      ],
    );
  }

  Widget _previewBox({double size = 240, double? height}) {
    return Container(
      width: size,
      height: height ?? size,
      decoration: BoxDecoration(
        color: SoulForgeTheme.coalLighter,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF2A3040)),
      ),
      clipBehavior: Clip.antiAlias,
      child: _preview != null
          ? Image.memory(_preview!, fit: BoxFit.cover, gaplessPlayback: true)
          : Center(
              child: _generating
                  ? const CircularProgressIndicator(strokeWidth: 2)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.image_outlined,
                            size: 34, color: SoulForgeTheme.ash.withValues(alpha: 0.6)),
                        const SizedBox(height: 8),
                        const Text('还没有图片',
                            style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
                      ],
                    ),
            ),
    );
  }

  Widget _controls() {
    final config = widget.service.imageGenConfig;
    final sizes = config == null || config.size.trim().isEmpty
        ? ImageGenConfig.commonSizes
        : <String>{
            config.size,
            ...ImageGenConfig.commonSizes,
          }.toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        LabeledField(
          label: '绘图提示词',
          hint: '可编辑',
          description: '外貌特征写具体一点（发色、瞳色、服饰），比写性格有效。',
          child: CodeField(controller: _prompt, minLines: 4, maxLines: 8),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            OutlinedButton.icon(
              onPressed: _suggesting ? null : _suggest,
              icon: _suggesting
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.psychology_outlined, size: 16),
              label: Text(_suggesting ? '分析设定中…' : 'AI 写提示词'),
            ),
            DropdownButton<AvatarStyle>(
              value: _style,
              underline: const SizedBox.shrink(),
              style: const TextStyle(fontSize: 12, color: SoulForgeTheme.ash),
              items: AvatarStyle.values
                  .map((s) => DropdownMenuItem<AvatarStyle>(
                        value: s,
                        child: Text(s.label, style: const TextStyle(fontSize: 12)),
                      ))
                  .toList(),
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _style = v;
                  // 换风格时，如果用户没手动改过提示词，就跟着换
                  final auto = buildAvatarPrompt(widget.card, style: _style);
                  if (_prompt.text.trim().isEmpty ||
                      _prompt.text.trim() ==
                          buildAvatarPrompt(widget.card, style: widget.initialStyle)) {
                    _prompt.text = auto;
                  }
                });
              },
            ),
            DropdownButton<String>(
              value: sizes.contains(_size) ? _size : sizes.first,
              underline: const SizedBox.shrink(),
              style: const TextStyle(fontSize: 12, color: SoulForgeTheme.ash),
              items: sizes
                  .map((s) => DropdownMenuItem<String>(
                        value: s,
                        child: Text(s, style: const TextStyle(fontSize: 12)),
                      ))
                  .toList(),
              onChanged: (v) {
                if (v == null) return;
                setState(() => _size = v);
              },
            ),
            ElevatedButton.icon(
              onPressed: (_generating || !widget.service.imageGenAvailable)
                  ? null
                  : _generate,
              icon: const Icon(Icons.auto_fix_high, size: 16),
              label: Text(_generating ? '生成中…' : '生成'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          title: const Text('负向提示词', style: TextStyle(fontSize: 12)),
          subtitle: const Text('不想要的东西写这里',
              style: TextStyle(fontSize: 10, color: SoulForgeTheme.ash)),
          children: <Widget>[
            CodeField(controller: _negative, minLines: 2, maxLines: 4),
          ],
        ),
        if (_previewPrompt.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            '实际使用的提示词：$_previewPrompt',
            style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash, height: 1.5),
          ),
        ],
      ],
    );
  }

  Widget _hint(String text, Color color) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.info_outline, size: 14, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 11, height: 1.5, color: color),
            ),
          ),
        ],
      ),
    );
  }
}
