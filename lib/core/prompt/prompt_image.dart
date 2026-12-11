import 'dart:convert';
import 'dart:typed_data';

/// 一条提示词消息里附带的图片（多模态输入）。
///
/// 为什么不直接放 data URL 字符串：Claude 和 Gemini 要的是
/// 「mime + 裸 base64」两段，OpenAI 要的是完整 data URL。存成结构化字段，
/// 每个适配器各取所需，免得在适配器里反复切字符串。
class PromptImage {
  const PromptImage({required this.mimeType, required this.base64Data});

  /// 例如 `image/png`。
  final String mimeType;

  /// 不带 `data:` 前缀的 base64。
  final String base64Data;

  /// OpenAI 兼容后端要的格式。
  String get dataUrl => 'data:$mimeType;base64,$base64Data';

  /// 估算这张图占多少 token。
  ///
  /// 视觉模型按图块计费，一张 1024×1024 大约 700~1100 token。
  /// 这里取一个固定估值，只用于「别把上下文撑爆」的判断，
  /// 不追求精确——精确值各家算法都不一样，也没有统一接口能查。
  static const int tokenEstimate = 800;

  static PromptImage? fromBytes(Uint8List bytes, {String mimeType = ''}) {
    if (bytes.isEmpty) return null;
    return PromptImage(
      mimeType: mimeType.trim().isNotEmpty ? mimeType.trim() : sniffMime(bytes),
      base64Data: base64Encode(bytes),
    );
  }

  /// 按文件头猜 MIME。
  ///
  /// 刻意不依赖 `core/media/imagegen` 里的同名工具：提示词层是「纯数据」层，
  /// 不该为了猜一个 MIME 去 import 生图模块（那会把 http 客户端也带进来）。
  static String sniffMime(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    if (bytes.length >= 4 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) {
      return 'image/gif';
    }
    return 'image/png';
  }
}
