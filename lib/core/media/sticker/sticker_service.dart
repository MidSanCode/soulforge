import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../io/app_paths.dart';
import '../imagegen/image_gen_service.dart';

/// 生成一张表情包的结果。
class StickerResult {
  const StickerResult.ok(this.path, {this.prompt = ''})
      : error = '';

  const StickerResult.failure(this.error)
      : path = '',
        prompt = '';

  /// 表情图片在数据目录里的路径。
  final String path;
  final String prompt;
  final String error;

  bool get ok => error.isEmpty;
}

/// 表情包服务：写提示词 → 调生图接口 → 把配文画到图上 → 存进 `images/stickers`。
///
/// 为什么配文要自己画：生图模型画中文字几乎必然是乱码。
/// 让它只负责画面，文字用 `dart:ui` 叠上去，才能保证字是可读的。
class StickerService {
  /// [engine] 留空时用全局注册的生图服务（`main.dart` 启动时注册的那个）。
  StickerService({ImageGenService? engine}) : _imageGen = engine;

  final ImageGenService? _imageGen;

  ImageGenService? get _service => _imageGen ?? ImageGenRegistry.instance.service;

  bool get isAvailable => _service?.isAvailable ?? false;

  /// 常用表情。
  static const List<String> emotions = <String>[
    '开心', '生气', '无语', '害羞', '惊讶', '委屈', '得意', '困了', '比心', '哭',
  ];

  /// 生图提示词模板。
  ///
  /// 关键词是刻意选的：「贴纸」「粗描边」「纯色背景」能把它从插画拉回表情包，
  /// 否则模型很容易给一张构图完整的场景图，缩到 120dp 就什么都看不清了。
  static String buildPrompt({
    required String characterName,
    required String emotion,
    String appearance = '',
  }) {
    final look = appearance.trim().isEmpty ? '' : '，外貌特征：${appearance.trim()}';
    return '表情包贴纸，Q 版卡通风格，角色是「$characterName」$look，'
        '表情：$emotion，半身特写，夸张表情，粗黑描边，纯白背景，'
        '正面朝向，构图居中，没有文字，没有水印';
  }

  /// 生成一张表情并落盘。
  Future<StickerResult> generate({
    required String characterName,
    required String emotion,
    String caption = '',
    String appearance = '',
    String characterId = '',
    String size = '512x512',
  }) async {
    final service = _service;
    if (service == null || !service.isAvailable) {
      return const StickerResult.failure('还没配置生图引擎（设置 → 图像生成）');
    }

    final prompt = buildPrompt(
      characterName: characterName,
      emotion: emotion,
      appearance: appearance,
    );

    final outcome = await service.generate(
      prompt: prompt,
      size: size,
      count: 1,
      characterId: characterId.isEmpty ? null : characterId,
      // 表情有自己的目录，不让生图服务再存一份到 generated/
      forceSave: false,
    );
    if (!outcome.ok || outcome.image == null) {
      return StickerResult.failure(outcome.error.isEmpty ? '生成失败' : outcome.error);
    }

    Uint8List bytes = outcome.image!.bytes;
    final text = caption.trim();
    if (text.isNotEmpty) {
      try {
        bytes = await drawCaption(bytes, text);
      } catch (_) {
        // 画字失败就用原图，总比整张表情作废好
      }
    }

    final paths = AppPaths.current;
    if (paths == null) return const StickerResult.failure('数据目录还没准备好');
    final id = 'stk_${DateTime.now().millisecondsSinceEpoch}';
    final path = paths.stickerPath(id, 'png');
    try {
      await JsonStore.writeBytes(path, bytes);
    } catch (e) {
      return StickerResult.failure('保存表情失败：$e');
    }
    return StickerResult.ok(path, prompt: prompt);
  }

  /// 列出已经生成的表情（新的在前）。
  Future<List<String>> listStickers() async {
    final paths = AppPaths.current;
    if (paths == null) return const <String>[];
    try {
      final names = await paths.store.listFileNames(paths.stickersDir);
      final files = names
          .where((n) => n.toLowerCase().endsWith('.png'))
          .map((n) => AppPaths.joinPath(paths.stickersDir, n))
          .toList()
        ..sort((a, b) => b.compareTo(a));
      return files;
    } catch (_) {
      return const <String>[];
    }
  }

  Future<void> deleteSticker(String path) async {
    final paths = AppPaths.current;
    if (paths == null) return;
    try {
      await paths.store.delete(path);
    } catch (_) {}
  }

  /// 把配文画到图片底部（白字 + 黑描边）。
  ///
  /// 描边是必须的：表情包背景可能是白的，纯白字会直接消失。
  static Future<Uint8List> drawCaption(Uint8List imageBytes, String caption) async {
    final codec = await ui.instantiateImageCodec(imageBytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final width = image.width;
    final height = image.height;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImage(image, ui.Offset.zero, ui.Paint());

    final fontSize = (width * 0.1).clamp(14.0, 96.0);
    final maxWidth = width * 0.88;

    TextPainter layout(ui.Paint? foreground) => TextPainter(
          text: TextSpan(
            text: caption,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w900,
              height: 1.25,
              color: foreground == null ? const ui.Color(0xFFFFFFFF) : null,
              foreground: foreground,
            ),
          ),
          textDirection: ui.TextDirection.ltr,
          textAlign: ui.TextAlign.center,
          maxLines: 3,
          ellipsis: '…',
        )..layout(maxWidth: maxWidth);

    final fill = layout(null);
    final stroke = layout(ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = fontSize * 0.16
      ..strokeJoin = ui.StrokeJoin.round
      ..color = const ui.Color(0xCC000000));

    final dx = (width - fill.width) / 2;
    final dy = height - fill.height - height * 0.04;
    stroke.paint(canvas, ui.Offset(dx, dy));
    fill.paint(canvas, ui.Offset(dx, dy));

    final picture = recorder.endRecording();
    final rendered = await picture.toImage(width, height);
    final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    rendered.dispose();
    image.dispose();
    codec.dispose();
    if (data == null) throw StateError('图片编码失败');
    return data.buffer.asUint8List();
  }
}
