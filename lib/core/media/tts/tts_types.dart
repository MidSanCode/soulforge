import 'dart:convert';
import 'dart:typed_data';

/// TTS 引擎类型。
enum TtsProvider {
  /// 未配置。
  none,

  /// OpenAI 兼容的 `/audio/speech`（OpenAI、SiliconFlow、各类中转站）。
  openai,

  /// 自定义模板：URL 与请求体都自己写，适配任何 HTTP TTS 接口。
  custom,
}

extension TtsProviderLabel on TtsProvider {
  String get label {
    switch (this) {
      case TtsProvider.none:
        return '未配置';
      case TtsProvider.openai:
        return 'OpenAI 兼容 /audio/speech';
      case TtsProvider.custom:
        return '自定义接口';
    }
  }

  String get id => name;

  static TtsProvider parse(String? raw) {
    for (final p in TtsProvider.values) {
      if (p.name == raw) return p;
    }
    return TtsProvider.none;
  }
}

/// 自定义接口的响应解析方式。
enum TtsResponseMode {
  /// 响应体直接就是音频字节（`audio/mpeg` 等）。
  binary,

  /// 响应是 JSON，音频是其中某个字段的 base64。
  jsonBase64,

  /// 响应是 JSON，音频是其中某个字段里的 URL（再 GET 一次）。
  jsonUrl,
}

extension TtsResponseModeLabel on TtsResponseMode {
  String get label {
    switch (this) {
      case TtsResponseMode.binary:
        return '直接返回音频字节';
      case TtsResponseMode.jsonBase64:
        return 'JSON 里是 base64';
      case TtsResponseMode.jsonUrl:
        return 'JSON 里是音频链接';
    }
  }

  String get id => name;

  static TtsResponseMode parse(String? raw) {
    for (final m in TtsResponseMode.values) {
      if (m.name == raw) return m;
    }
    return TtsResponseMode.binary;
  }
}

/// TTS 配置。
///
/// 存在 `AppSettings.extensionSettings['ttsConfig']` 里，
/// 这样不必往 [AppSettings] 上再堆十几个字段。
class TtsConfig {
  TtsConfig({
    this.provider = TtsProvider.none,
    this.baseUrl = 'https://api.openai.com/v1',
    this.apiKey = '',
    this.model = 'gpt-4o-mini-tts',
    this.voice = 'alloy',
    this.format = 'mp3',
    this.speed = 1.0,
    this.extraHeaders = const <String, String>{},
    this.customUrl = '',
    this.customBody = '',
    this.customResponseMode = TtsResponseMode.binary,
    this.customResponsePath = '',
    this.maxChars = 1200,
    this.autoSpeak = true,
  });

  /// 引擎类型。
  TtsProvider provider;

  /// OpenAI 兼容接口的 base（不含 `/audio/speech`）。
  String baseUrl;
  String apiKey;
  String model;
  String voice;

  /// 音频容器格式：mp3 / wav / opus / aac / flac。
  String format;
  double speed;

  /// 额外请求头（自建服务常需要）。
  Map<String, String> extraHeaders;

  // ---------- 自定义模板 ----------

  /// 完整请求地址，支持 `{{baseUrl}}` 占位。
  String customUrl;

  /// 请求体模板（JSON），支持 `{{text}}` `{{voice}}` `{{model}}`
  /// `{{speed}}` `{{format}}`，文本会被正确 JSON 转义。
  String customBody;

  /// 响应解析方式。
  TtsResponseMode customResponseMode;

  /// JSON 取值路径，如 `data.audio` 或 `audio`。
  String customResponsePath;

  // ---------- 行为 ----------

  /// 单次朗读的最大字符数（超长会截断，避免一次性请求几万字）。
  int maxChars;

  /// AI 回复后是否自动朗读。
  bool autoSpeak;

  bool get isConfigured => provider != TtsProvider.none;

  String get effectiveBaseUrl {
    var url = baseUrl.trim();
    if (url.isEmpty) url = 'https://api.openai.com/v1';
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  String get mimeType {
    switch (format.toLowerCase()) {
      case 'wav':
        return 'audio/wav';
      case 'opus':
        return 'audio/ogg';
      case 'aac':
        return 'audio/aac';
      case 'flac':
        return 'audio/flac';
      default:
        return 'audio/mpeg';
    }
  }

  TtsConfig copyWith({
    TtsProvider? provider,
    String? baseUrl,
    String? apiKey,
    String? model,
    String? voice,
    String? format,
    double? speed,
    Map<String, String>? extraHeaders,
    String? customUrl,
    String? customBody,
    TtsResponseMode? customResponseMode,
    String? customResponsePath,
    int? maxChars,
    bool? autoSpeak,
  }) {
    return TtsConfig(
      provider: provider ?? this.provider,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
      voice: voice ?? this.voice,
      format: format ?? this.format,
      speed: speed ?? this.speed,
      extraHeaders: extraHeaders ?? this.extraHeaders,
      customUrl: customUrl ?? this.customUrl,
      customBody: customBody ?? this.customBody,
      customResponseMode: customResponseMode ?? this.customResponseMode,
      customResponsePath: customResponsePath ?? this.customResponsePath,
      maxChars: maxChars ?? this.maxChars,
      autoSpeak: autoSpeak ?? this.autoSpeak,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'provider': provider.id,
        'baseUrl': baseUrl,
        'apiKey': apiKey,
        'model': model,
        'voice': voice,
        'format': format,
        'speed': speed,
        'extraHeaders': extraHeaders,
        'customUrl': customUrl,
        'customBody': customBody,
        'customResponseMode': customResponseMode.id,
        'customResponsePath': customResponsePath,
        'maxChars': maxChars,
        'autoSpeak': autoSpeak,
      };

  factory TtsConfig.fromJson(Map<String, dynamic> json) => TtsConfig(
        provider: TtsProviderLabel.parse(json['provider']?.toString()),
        baseUrl: (json['baseUrl'] ?? 'https://api.openai.com/v1').toString(),
        apiKey: (json['apiKey'] ?? '').toString(),
        model: (json['model'] ?? 'gpt-4o-mini-tts').toString(),
        voice: (json['voice'] ?? 'alloy').toString(),
        format: (json['format'] ?? 'mp3').toString(),
        speed: (json['speed'] as num?)?.toDouble() ?? 1.0,
        extraHeaders: json['extraHeaders'] is Map
            ? (json['extraHeaders'] as Map)
                .map((k, v) => MapEntry(k.toString(), v.toString()))
            : <String, String>{},
        customUrl: (json['customUrl'] ?? '').toString(),
        customBody: (json['customBody'] ?? '').toString(),
        customResponseMode: TtsResponseModeLabel.parse(json['customResponseMode']?.toString()),
        customResponsePath: (json['customResponsePath'] ?? '').toString(),
        maxChars: (json['maxChars'] as num?)?.toInt() ?? 1200,
        autoSpeak: json['autoSpeak'] != false,
      );

  /// 自定义请求体的默认模板（用户点了「自定义」时先填这个）。
  static const String defaultCustomBody = '''
{
  "model": "{{model}}",
  "input": "{{text}}",
  "voice": "{{voice}}",
  "response_format": "{{format}}",
  "speed": {{speed}}
}''';

  /// OpenAI 兼容接口的常用音色（仅用于下拉提示，不强制校验）。
  static const List<String> openAiVoices = <String>[
    'alloy',
    'ash',
    'ballad',
    'coral',
    'echo',
    'fable',
    'nova',
    'onyx',
    'sage',
    'shimmer',
    'verse',
  ];
}

/// 一次合成请求。
class TtsRequest {
  const TtsRequest({
    required this.text,
    this.voice = '',
    this.model = '',
    this.rate = 0,
    this.format = 'mp3',
    this.characterId,
    this.emotion,
  });

  final String text;
  final String voice;
  final String model;

  /// 语速。0 表示「用配置里的值」。
  final double rate;
  final String format;
  final String? characterId;
  final String? emotion;
}

/// 合成出来的音频。
class TtsAudio {
  const TtsAudio({
    required this.bytes,
    required this.mimeType,
    this.extension = 'mp3',
    this.sourceUrl = '',
  });

  final Uint8List bytes;
  final String mimeType;
  final String extension;

  /// 音频来源 URL（自定义接口返回链接时保留，便于排查）。
  final String sourceUrl;

  int get sizeBytes => bytes.length;
}

/// TTS 调用失败。
class TtsException implements Exception {
  TtsException(this.message, {this.statusCode = 0});

  final String message;
  final int statusCode;

  @override
  String toString() => message;
}

/// 合成引擎的契约。
///
/// 只负责「文本 → 音频字节」，播放由 `AudioSink` 负责。
/// 分开的好处：换播放器不影响引擎，换引擎不影响播放。
abstract class TtsEngine {
  String get engineId;

  bool get isConfigured;

  Future<TtsAudio> synthesize(TtsRequest request);
}

/// 把文本塞进 JSON 模板时的安全转义。
///
/// `jsonEncode` 会加首尾引号，这里去掉，只保留内部转义。
String escapeForJsonTemplate(String value) {
  final encoded = jsonEncode(value);
  if (encoded.length >= 2) return encoded.substring(1, encoded.length - 1);
  return encoded;
}

/// 从嵌套 Map 里按 `a.b.c` 取字符串。
String readJsonPath(Map<String, dynamic> json, String path) {
  if (path.trim().isEmpty) return '';
  dynamic current = json;
  for (final segment in path.split('.')) {
    if (current is Map) {
      current = current[segment];
    } else if (current is List && int.tryParse(segment) != null) {
      final index = int.parse(segment);
      current = index < current.length ? current[index] : null;
    } else {
      return '';
    }
    if (current == null) return '';
  }
  return current.toString();
}
