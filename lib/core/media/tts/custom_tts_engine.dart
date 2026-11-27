import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../http_call.dart';
import 'tts_types.dart';

/// 自定义 HTTP 语音合成引擎。
///
/// 解决的是「接口形状跟 OpenAI 不一样」的问题：用户自己写 URL 与请求体，
/// 宿主只负责填占位符、发请求、按选定的方式把音频捞出来。
///
/// 三种响应解析方式覆盖了绝大多数真实接口：
/// - `binary`：响应体就是音频（多数 TTS 网关）
/// - `jsonBase64`：`{"data":{"audio":"<base64>"}}`
/// - `jsonUrl`：`{"data":{"url":"https://.../a.mp3"}}`
class CustomTtsEngine implements TtsEngine {
  CustomTtsEngine(this.config, {http.Client? client}) : _client = client ?? http.Client();

  final TtsConfig config;
  final http.Client _client;

  @override
  String get engineId => 'custom';

  @override
  bool get isConfigured =>
      config.provider == TtsProvider.custom && config.customUrl.trim().isNotEmpty;

  HttpCall buildCall(TtsRequest request) {
    final text = escapeForJsonTemplate(request.text);
    final voice = escapeForJsonTemplate(
      request.voice.isNotEmpty ? request.voice : config.voice,
    );
    final model = escapeForJsonTemplate(
      request.model.isNotEmpty ? request.model : config.model,
    );
    final format = escapeForJsonTemplate(
      request.format.isNotEmpty ? request.format : config.format,
    );
    final speed = (request.rate <= 0 ? config.speed : request.rate).clamp(0.25, 4.0);

    String fill(String template) {
      var out = template;
      out = out.replaceAll('{{baseUrl}}', config.effectiveBaseUrl);
      out = out.replaceAll('{{text}}', text);
      out = out.replaceAll('{{voice}}', voice);
      out = out.replaceAll('{{model}}', model);
      out = out.replaceAll('{{format}}', format);
      out = out.replaceAll('{{speed}}', speed.toString());
      out = out.replaceAll('{{apiKey}}', escapeForJsonTemplate(config.apiKey));
      return out;
    }

    final rawBody = config.customBody.trim().isEmpty ? TtsConfig.defaultCustomBody : config.customBody;
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (config.apiKey.isNotEmpty) 'Authorization': 'Bearer ${config.apiKey}',
      ...config.extraHeaders,
    };

    return HttpCall(
      uri: Uri.parse(fill(config.customUrl.trim())),
      headers: headers,
      body: fill(rawBody),
    );
  }

  @override
  Future<TtsAudio> synthesize(TtsRequest request) async {
    if (!isConfigured) {
      throw TtsException('未配置自定义 TTS 接口地址');
    }
    final call = buildCall(request);

    final http.Response response;
    try {
      response = await _client
          .post(call.uri, headers: call.headers, body: call.body)
          .timeout(const Duration(seconds: 90));
    } catch (e) {
      throw TtsException('语音请求失败：$e');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TtsException(
        '语音接口返回 ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }

    switch (config.customResponseMode) {
      case TtsResponseMode.binary:
        if (response.bodyBytes.isEmpty) throw TtsException('语音接口返回了空内容');
        return TtsAudio(
          bytes: Uint8List.fromList(response.bodyBytes),
          mimeType: config.mimeType,
          extension: config.format.toLowerCase(),
        );

      case TtsResponseMode.jsonBase64:
        final map = _decodeJson(response.bodyBytes);
        final raw = readJsonPath(map, config.customResponsePath.isEmpty ? 'data' : config.customResponsePath);
        if (raw.isEmpty) {
          throw TtsException('JSON 里找不到音频字段：${config.customResponsePath}');
        }
        // 有些接口给的是 data URI，剥掉前缀再解码。
        final base64Part = raw.contains(',') && raw.startsWith('data:')
            ? raw.substring(raw.indexOf(',') + 1)
            : raw;
        try {
          return TtsAudio(
            bytes: base64Decode(base64Part),
            mimeType: config.mimeType,
            extension: config.format.toLowerCase(),
          );
        } catch (e) {
          throw TtsException('base64 解码失败：$e');
        }

      case TtsResponseMode.jsonUrl:
        final map = _decodeJson(response.bodyBytes);
        final url = readJsonPath(map, config.customResponsePath.isEmpty ? 'data.url' : config.customResponsePath);
        if (url.isEmpty) {
          throw TtsException('JSON 里找不到音频链接：${config.customResponsePath}');
        }
        return _download(url);
    }
  }

  Map<String, dynamic> _decodeJson(List<int> bytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      throw TtsException('响应不是 JSON 对象');
    } on TtsException {
      rethrow;
    } catch (e) {
      throw TtsException('响应不是合法 JSON：$e');
    }
  }

  Future<TtsAudio> _download(String url) async {
    var target = url;
    if (!target.startsWith('http://') && !target.startsWith('https://')) {
      // 相对路径按 baseUrl 补全
      final base = config.effectiveBaseUrl;
      target = url.startsWith('/') ? '$base$url' : '$base/$url';
    }
    final http.Response response;
    try {
      response = await _client
          .get(Uri.parse(target), headers: <String, String>{...config.extraHeaders})
          .timeout(const Duration(seconds: 90));
    } catch (e) {
      throw TtsException('下载音频失败：$e');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TtsException('下载音频失败：HTTP ${response.statusCode}', statusCode: response.statusCode);
    }
    if (response.bodyBytes.isEmpty) throw TtsException('下载到的音频为空');
    return TtsAudio(
      bytes: Uint8List.fromList(response.bodyBytes),
      mimeType: config.mimeType,
      extension: config.format.toLowerCase(),
      sourceUrl: target,
    );
  }
}
