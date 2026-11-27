import 'dart:typed_data';

/// 生图引擎类型。
enum ImageGenProvider {
  /// 未配置。
  none,

  /// OpenAI 兼容的 `/images/generations`。
  openai,

  /// 自定义模板：自己写 URL 与请求体。
  custom,
}

extension ImageGenProviderLabel on ImageGenProvider {
  String get label {
    switch (this) {
      case ImageGenProvider.none:
        return '未配置';
      case ImageGenProvider.openai:
        return 'OpenAI 兼容 /images/generations';
      case ImageGenProvider.custom:
        return '自定义接口';
    }
  }

  String get id => name;

  static ImageGenProvider parse(String? raw) {
    for (final p in ImageGenProvider.values) {
      if (p.name == raw) return p;
    }
    return ImageGenProvider.none;
  }
}

/// 自定义生图接口的响应解析方式。
enum ImageResponseMode {
  /// JSON 里是 base64（`data[0].b64_json`）。
  jsonBase64,

  /// JSON 里是图片 URL（`data[0].url`），需要再下载。
  jsonUrl,

  /// 响应体直接是图片字节。
  binary,
}

extension ImageResponseModeLabel on ImageResponseMode {
  String get label {
    switch (this) {
      case ImageResponseMode.jsonBase64:
        return 'JSON 里是 base64';
      case ImageResponseMode.jsonUrl:
        return 'JSON 里是图片链接';
      case ImageResponseMode.binary:
        return '直接返回图片字节';
    }
  }

  String get id => name;

  static ImageResponseMode parse(String? raw) {
    for (final m in ImageResponseMode.values) {
      if (m.name == raw) return m;
    }
    return ImageResponseMode.jsonBase64;
  }
}

/// 生图配置。
///
/// 存在 `AppSettings.extensionSettings['imageGenConfig']` 里。
class ImageGenConfig {
  ImageGenConfig({
    this.provider = ImageGenProvider.none,
    this.baseUrl = 'https://api.openai.com/v1',
    this.apiKey = '',
    this.model = 'gpt-image-1',
    this.size = '1024x1024',
    this.quality = '',
    this.style = '',
    this.extraHeaders = const <String, String>{},
    this.sendResponseFormat = true,
    this.customUrl = '',
    this.customBody = '',
    this.customResponseMode = ImageResponseMode.jsonBase64,
    this.customResponsePath = 'data.0.b64_json',
    this.saveToDisk = true,
  });

  ImageGenProvider provider;
  String baseUrl;
  String apiKey;
  String model;

  /// 尺寸，如 `1024x1024` / `1024x1792`。
  String size;

  /// 质量（`standard` / `hd` / `high` / `medium` / `low`，视服务商而定）。
  String quality;

  /// 风格（仅 dall-e-3 等老模型支持）。
  String style;

  Map<String, String> extraHeaders;

  /// 是否在请求体里带 `response_format`。
  ///
  /// `gpt-image-1` 不接受这个字段（固定返回 b64），传了会 400；
  /// 而 `dall-e-3` 需要它才返回 b64。所以做成开关。
  bool sendResponseFormat;

  // ---------- 自定义模板 ----------

  /// 完整请求地址，支持 `{{baseUrl}}`。
  String customUrl;

  /// 请求体模板，支持 `{{prompt}}` `{{size}}` `{{model}}` `{{n}}`
  /// `{{negative}}`，文本会被 JSON 转义。
  String customBody;

  ImageResponseMode customResponseMode;

  /// JSON 取值路径，如 `data.0.b64_json`。
  String customResponsePath;

  /// 是否把生成的图片写进数据目录（关掉就只在内存里显示）。
  bool saveToDisk;

  bool get isConfigured => provider != ImageGenProvider.none;

  String get effectiveBaseUrl {
    var url = baseUrl.trim();
    if (url.isEmpty) url = 'https://api.openai.com/v1';
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  ImageGenConfig copyWith({
    ImageGenProvider? provider,
    String? baseUrl,
    String? apiKey,
    String? model,
    String? size,
    String? quality,
    String? style,
    Map<String, String>? extraHeaders,
    bool? sendResponseFormat,
    String? customUrl,
    String? customBody,
    ImageResponseMode? customResponseMode,
    String? customResponsePath,
    bool? saveToDisk,
  }) {
    return ImageGenConfig(
      provider: provider ?? this.provider,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
      size: size ?? this.size,
      quality: quality ?? this.quality,
      style: style ?? this.style,
      extraHeaders: extraHeaders ?? this.extraHeaders,
      sendResponseFormat: sendResponseFormat ?? this.sendResponseFormat,
      customUrl: customUrl ?? this.customUrl,
      customBody: customBody ?? this.customBody,
      customResponseMode: customResponseMode ?? this.customResponseMode,
      customResponsePath: customResponsePath ?? this.customResponsePath,
      saveToDisk: saveToDisk ?? this.saveToDisk,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'provider': provider.id,
        'baseUrl': baseUrl,
        'apiKey': apiKey,
        'model': model,
        'size': size,
        'quality': quality,
        'style': style,
        'extraHeaders': extraHeaders,
        'sendResponseFormat': sendResponseFormat,
        'customUrl': customUrl,
        'customBody': customBody,
        'customResponseMode': customResponseMode.id,
        'customResponsePath': customResponsePath,
        'saveToDisk': saveToDisk,
      };

  factory ImageGenConfig.fromJson(Map<String, dynamic> json) => ImageGenConfig(
        provider: ImageGenProviderLabel.parse(json['provider']?.toString()),
        baseUrl: (json['baseUrl'] ?? 'https://api.openai.com/v1').toString(),
        apiKey: (json['apiKey'] ?? '').toString(),
        model: (json['model'] ?? 'gpt-image-1').toString(),
        size: (json['size'] ?? '1024x1024').toString(),
        quality: (json['quality'] ?? '').toString(),
        style: (json['style'] ?? '').toString(),
        extraHeaders: json['extraHeaders'] is Map
            ? (json['extraHeaders'] as Map)
                .map((k, v) => MapEntry(k.toString(), v.toString()))
            : <String, String>{},
        sendResponseFormat: json['sendResponseFormat'] != false,
        customUrl: (json['customUrl'] ?? '').toString(),
        customBody: (json['customBody'] ?? '').toString(),
        customResponseMode: ImageResponseModeLabel.parse(json['customResponseMode']?.toString()),
        customResponsePath: (json['customResponsePath'] ?? 'data.0.b64_json').toString(),
        saveToDisk: json['saveToDisk'] != false,
      );

  /// 自定义请求体默认模板。
  static const String defaultCustomBody = '''
{
  "model": "{{model}}",
  "prompt": "{{prompt}}",
  "n": {{n}},
  "size": "{{size}}",
  "response_format": "b64_json"
}''';

  static const List<String> commonSizes = <String>[
    '1024x1024',
    '1024x1792',
    '1792x1024',
    '512x512',
    '768x768',
    '1328x1328',
  ];
}

/// 一次生图请求。
class ImageGenRequest {
  const ImageGenRequest({
    required this.prompt,
    this.negativePrompt = '',
    this.size = '',
    this.count = 1,
    this.seed,
    this.characterId,
  });

  final String prompt;
  final String negativePrompt;
  final String size;
  final int count;
  final int? seed;
  final String? characterId;
}

/// 生成出来的图片。
class GeneratedImage {
  const GeneratedImage({
    required this.bytes,
    this.mimeType = 'image/png',
    this.extension = 'png',
    this.revisedPrompt = '',
    this.sourceUrl = '',
  });

  final Uint8List bytes;
  final String mimeType;
  final String extension;
  final String revisedPrompt;
  final String sourceUrl;

  int get sizeBytes => bytes.length;
}

/// 生图失败。
class ImageGenException implements Exception {
  ImageGenException(this.message, {this.statusCode = 0});

  final String message;
  final int statusCode;

  @override
  String toString() => message;
}

/// 生图引擎契约：只负责「提示词 → 图片字节」。
abstract class ImageGenEngine {
  String get engineId;

  bool get isConfigured;

  Future<GeneratedImage> generate(ImageGenRequest request);
}

/// 按文件头猜图片格式（很多接口不返回可靠的 Content-Type）。
String guessImageExtension(Uint8List bytes) {
  // 每种格式只检查自己需要的字节数：JPEG 只要 3 个字节，
  // 之前统一要求 8 个字节，导致短 JPEG 被误判成 PNG。
  if (bytes.length >= 4 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return 'png';
  }
  if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
    return 'jpg';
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
    return 'webp';
  }
  if (bytes.length >= 4 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) {
    return 'gif';
  }
  return 'png';
}

String mimeForImageExtension(String ext) {
  switch (ext.toLowerCase()) {
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'webp':
      return 'image/webp';
    case 'gif':
      return 'image/gif';
    default:
      return 'image/png';
  }
}
