import 'dart:typed_data';
import 'dart:ui' as ui;

import '../io/png_card_codec.dart';

/// 头像图片处理失败（格式不认识、解码失败等）。
class AvatarImageException implements Exception {
  const AvatarImageException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 头像统一转成 PNG。
///
/// 为什么必须转：角色卡是「PNG 头像 + tEXt 里塞卡片 JSON」的格式，
/// 仓库层写盘时要求输入就是 PNG。但用户从文件选的头像可能是 jpg / webp，
/// 生图接口（尤其是自定义接口）也可能返回 jpg / webp——直接丢给
/// [PngCardCodec.encode] 会抛 `输入不是有效的 PNG 文件`，
/// 表现就是「选了头像但没保存成功、界面上什么都没有」。
///
/// 已经是 PNG 的直接返回，不做无谓的解码/重编码（顺带保住原图里的
/// tEXt 块，导入别人做好的角色卡时不至于把数据弄丢）。
///
/// [maxSide] 只对需要转码的图生效：把超大 jpg 缩到这个边长以内，
/// 头像最大只显示到 88dp，把 4K 原图塞进角色卡只是让文件变大。
Future<Uint8List> ensurePngAvatar(Uint8List bytes, {int maxSide = 1024}) async {
  if (bytes.isEmpty) {
    throw const AvatarImageException('图片是空的');
  }
  if (PngCardCodec.isPng(bytes)) return bytes;

  ui.Image? image;
  try {
    image = await _decode(bytes);
    // 尺寸合规就直接转码，省一次解码
    if (maxSide > 0 && (image.width > maxSide || image.height > maxSide)) {
      image.dispose();
      image = await _decode(bytes, maxSide: maxSide);
    }
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      throw const AvatarImageException('图片转码失败');
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } on AvatarImageException {
    rethrow;
  } catch (e) {
    throw AvatarImageException('无法识别的图片格式（$e）');
  } finally {
    image?.dispose();
  }
}

Future<ui.Image> _decode(Uint8List bytes, {int maxSide = 0}) async {
  ui.Codec? codec;
  try {
    codec = maxSide > 0
        ? await ui.instantiateImageCodec(bytes, targetWidth: maxSide)
        : await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  } finally {
    codec?.dispose();
  }
}
