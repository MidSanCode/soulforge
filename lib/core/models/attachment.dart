import 'dart:typed_data';

/// 附件类型。
enum AttachmentKind {
  /// 用户发来的图片（视觉模型输入）。
  image,

  /// 文档（已抽取成纯文本）。
  document,

  /// 生成的表情包（气泡里显示成表情，不参与视觉输入）。
  sticker,
}

extension AttachmentKindInfo on AttachmentKind {
  String get id => name;

  static AttachmentKind parse(String? raw) {
    for (final k in AttachmentKind.values) {
      if (k.name == raw) return k;
    }
    return AttachmentKind.document;
  }
}

/// 待发送的附件：界面刚选完文件时的形态。
///
/// 图片带着原始字节（要落盘才能进提示词）；文档带着已经抽取好的正文
/// （原文没必要留着，一个 PDF 的字节比它的文字大几十倍）。
class AttachmentDraft {
  const AttachmentDraft({
    required this.kind,
    required this.name,
    this.bytes,
    this.mimeType = '',
    this.text = '',
    this.size = 0,
  });

  final AttachmentKind kind;
  final String name;
  final Uint8List? bytes;
  final String mimeType;

  /// 文档正文（已截断）。
  final String text;

  /// 原始字节数（文档用来在卡片上显示大小）。
  final int size;

  bool get isImage => kind == AttachmentKind.image || kind == AttachmentKind.sticker;
}

/// 已保存到消息上的附件。
///
/// 存进 `ChatMessage.extra['attachments']`，跟着聊天记录一起序列化，
/// 不加数据库列（加列要写迁移，而附件只是可选装饰）。
class ChatAttachment {
  const ChatAttachment({
    required this.kind,
    required this.name,
    this.path = '',
    this.mimeType = '',
    this.size = 0,
    this.text = '',
  });

  final AttachmentKind kind;
  final String name;

  /// 图片在数据目录里的路径（Web 端是存储键）。
  final String path;
  final String mimeType;
  final int size;

  /// 文档正文。
  final String text;

  bool get isImage => kind == AttachmentKind.image || kind == AttachmentKind.sticker;
  bool get isDocument => kind == AttachmentKind.document;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'kind': kind.id,
        'name': name,
        if (path.isNotEmpty) 'path': path,
        if (mimeType.isNotEmpty) 'mime': mimeType,
        if (size > 0) 'size': size,
        if (text.isNotEmpty) 'text': text,
      };

  factory ChatAttachment.fromJson(Map raw) => ChatAttachment(
        kind: AttachmentKindInfo.parse(raw['kind']?.toString()),
        name: (raw['name'] ?? '').toString(),
        path: (raw['path'] ?? '').toString(),
        mimeType: (raw['mime'] ?? '').toString(),
        size: (raw['size'] as num?)?.toInt() ?? 0,
        text: (raw['text'] ?? '').toString(),
      );

  /// 从 `extra['attachments']` 里还原（任意脏数据都返回空列表）。
  /// 容错到「任意脏数据都返回空列表」：老聊天记录里没有这个键，
  /// 手改过的 JSON 里可能是字符串，都不该让界面崩。
  static List<ChatAttachment> listFrom(Object? raw) {
    if (raw is! List) return const <ChatAttachment>[];
    final out = <ChatAttachment>[];
    for (final item in raw) {
      if (item is Map) out.add(ChatAttachment.fromJson(item));
    }
    return out;
  }

  /// 人类可读的大小，例如 `1.2 MB`。
  String get sizeLabel {
    if (size <= 0) return '';
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    return '${(size / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
