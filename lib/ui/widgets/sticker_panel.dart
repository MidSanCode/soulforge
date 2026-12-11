import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/io/app_paths.dart';
import '../../core/media/sticker/sticker_service.dart';
import '../../state/chat_runtime.dart';
import '../theme.dart';
import 'common.dart';

/// 表情面板：浏览已生成的表情 + 现场生成新的。
///
/// 生成走「生图接口 + 本地叠字」：模型只画画面，配文由 `dart:ui` 画上去，
/// 因为让生图模型写中文字基本必然是乱码。
class StickerPanel extends StatefulWidget {
  const StickerPanel({super.key, required this.runtime, required this.onSend});

  final ChatRuntime runtime;

  /// 点选表情后回调（由聊天页负责真正发出去）。
  final Future<void> Function(String path) onSend;

  @override
  State<StickerPanel> createState() => _StickerPanelState();
}

class _StickerPanelState extends State<StickerPanel> {
  final StickerService _service = StickerService();
  final TextEditingController _caption = TextEditingController();

  List<String> _stickers = const <String>[];
  bool _loading = true;
  bool _generating = false;
  String _emotion = StickerService.emotions.first;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final list = await _service.listStickers();
    if (!mounted) return;
    setState(() {
      _stickers = list;
      _loading = false;
    });
  }

  Future<void> _generate() async {
    if (_generating) return;
    setState(() => _generating = true);
    final card = widget.runtime.appState.characterById(widget.runtime.chat.characterId);
    final result = await _service.generate(
      characterName: card?.name ?? widget.runtime.charName,
      emotion: _emotion,
      caption: _caption.text,
      appearance: card?.description ?? '',
      characterId: widget.runtime.chat.characterId,
    );
    if (!mounted) return;
    setState(() => _generating = false);
    if (!result.ok) {
      showSnackOn(ScaffoldMessenger.of(context), result.error, error: true);
      return;
    }
    _caption.clear();
    await _refresh();
  }

  Future<void> _delete(String path) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删掉这张表情？'),
        content: const Text('删掉之后聊天记录里已经发出去的那张也会显示不出来。'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await _service.deleteSticker(path);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.55,
          maxChildSize: 0.9,
          builder: (context, controller) => Column(
            children: <Widget>[
              _header(),
              const Divider(height: 1),
              _generateBar(),
              const Divider(height: 1),
              Expanded(
                child: _loading
                    ? const Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: SoulForgeTheme.ember,
                          ),
                        ),
                      )
                    : _grid(controller),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Row(
        children: <Widget>[
          const Icon(Icons.emoji_emotions_outlined, size: 18, color: SoulForgeTheme.ember),
          const SizedBox(width: 8),
          const Text('表情包', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const Spacer(),
          Text(
            '${_stickers.length} 张',
            style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  Widget _generateBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final e in StickerService.emotions)
                ChoiceChip(
                  label: Text(e, style: const TextStyle(fontSize: 11)),
                  selected: _emotion == e,
                  onSelected: _generating ? null : (_) => setState(() => _emotion = e),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _caption,
                  enabled: !_generating,
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '配文（可留空，会画在图片底部）',
                    hintStyle: TextStyle(fontSize: 12, color: Color(0xFF5A6275)),
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _generating ? null : _generate,
                style: FilledButton.styleFrom(
                  backgroundColor: SoulForgeTheme.ember,
                  foregroundColor: const Color(0xFF1A1208),
                  visualDensity: VisualDensity.compact,
                ),
                icon: _generating
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome, size: 16),
                label: Text(_generating ? '生成中' : '生成'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _grid(ScrollController controller) {
    if (_stickers.isEmpty) {
      return ListView(
        controller: controller,
        padding: const EdgeInsets.all(24),
        children: const <Widget>[
          SizedBox(height: 40),
          Icon(Icons.photo_library_outlined, size: 40, color: SoulForgeTheme.ash),
          SizedBox(height: 12),
          Text(
            '还没有表情。选个表情，点「生成」让它给角色做一张。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: SoulForgeTheme.ash, height: 1.6),
          ),
        ],
      );
    }

    return GridView.builder(
      controller: controller,
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 108,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
      ),
      itemCount: _stickers.length,
      itemBuilder: (context, index) {
        final path = _stickers[index];
        return GestureDetector(
          onTap: () => widget.onSend(path),
          onLongPress: () => _delete(path),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              color: SoulForgeTheme.coalLighter,
              child: _StickerThumb(path: path),
            ),
          ),
        );
      },
    );
  }
}

/// 表情缩略图。
///
/// 用 StatefulWidget 缓存 Future：滚动时 grid 会反复重建，
/// 每次 build 都读一遍盘会让面板滑起来一顿一顿的。
class _StickerThumb extends StatefulWidget {
  const _StickerThumb({required this.path});

  final String path;

  @override
  State<_StickerThumb> createState() => _StickerThumbState();
}

class _StickerThumbState extends State<_StickerThumb> {
  late final Future<Uint8List?> _future = _load();

  Future<Uint8List?> _load() async {
    try {
      return await JsonStore.readBytes(widget.path);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null || bytes.isEmpty) {
          return const Center(
            child: Icon(Icons.broken_image_outlined, size: 20, color: SoulForgeTheme.ash),
          );
        }
        return Image.memory(bytes, fit: BoxFit.contain);
      },
    );
  }
}
