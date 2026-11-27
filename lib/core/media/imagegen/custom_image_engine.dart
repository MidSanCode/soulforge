import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../http_call.dart';
import '../tts/tts_types.dart' show escapeForJsonTemplate, readJsonPath;
import 'image_gen_types.dart';

/// 自定义 HTTP 生图引擎。
///
/// 面向「接口形状不标准」的服务：自己写 URL 与请求体，
/// 三种响应解析方式覆盖 base64 / 链接 / 裸字节。
class CustomImageEngine implements ImageGenEngine {
  CustomImageEngine(this.config, {http.Client? client}) : _client = client ?? http.Client();

  final ImageGenConfig config;
  final http.Client _client;

  @override
  String get engineId => 'custom';

  @override
  bool get isConfigured =>
      config.provider == ImageGenProvider.custom && config.customUrl.trim().isNotEmpty;

  HttpCall buildCall(ImageGenRequest request) {
    final prompt = escapeForJsonTemplate(request.prompt);
    final negative = escapeForJsonTemplate(request.negativePrompt);
    final model = escapeForJsonTemplate(config.model);
    final size = escapeForJsonTemplate(
      request.size.trim().isEmpty ? config.size : request.size.trim(),
    );
    final n = (request.count < 1 ? 1 : request.count).toString();

    String fill(String template) {
      var out = template;
      out = out.replaceAll('{{baseUrl}}', config.effectiveBaseUrl);
      out = out.replaceAll('{{prompt}}', prompt);
      out = out.replaceAll('{{negative}}', negative);
      out = out.replaceAll('{{model}}', model);
      out = out.replaceAll('{{size}}', size);
      out = out.replaceAll('{{n}}', n);
      return out;
    }

    final rawBody =
        config.customBody.trim().isEmpty ? ImageGenConfig.defaultCustomBody : config.customBody;

    return HttpCall(
      uri: Uri.parse(fill(config.customUrl.trim())),
      headers: <String, String>{
        'Content-Type': 'application/json',
        if (config.apiKey.isNotEmpty) 'Authorization': 'Bearer ${config.apiKey}',
        ...config.extraHeaders,
      },
      body: fill(rawBody),
    );
  }

  @override
  Future<GeneratedImage> generate(ImageGenRequest request) async {
    if (!isConfigured) throw ImageGenException('未配置自定义生图接口地址');
    final call = buildCall(request);

    final http.Response response;
    try {
      response = await _client
          .post(call.uri, headers: call.headers, body: call.body)
          .timeout(const Duration(seconds: 180));
    } catch (e) {
      throw ImageGenException('生图请求失败：$e');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ImageGenException('生图接口返回 ${response.statusCode}', statusCode: response.statusCode);
    }

    final bytes = Uint8List.fromList(response.bodyBytes);
    switch (config.customResponseMode) {
      case ImageResponseMode.binary:
        if (bytes.isEmpty) throw ImageGenException('生图接口返回了空内容');
        final ext = guessImageExtension(bytes);
        return GeneratedImage(bytes: bytes, mimeType: mimeForImageExtension(ext), extension: ext);

      case ImageResponseMode.jsonBase64:
        final map = _decodeJson(bytes);
        final raw = readJsonPath(map, config.customResponsePath);
        if (raw.isEmpty) {
          throw ImageGenException('JSON 里找不到图片字段：${config.customResponsePath}');
        }
        final base64Part =
            raw.contains(',') && raw.startsWith('data:') ? raw.substring(raw.indexOf(',') + 1) : raw;
        try {
          final decoded = base64Decode(base64Part);
          final ext = guessImageExtension(decoded);
          return GeneratedImage(
            bytes: decoded,
            mimeType: mimeForImageExtension(ext),
            extension: ext,
            revisedPrompt: readJsonPath(map, 'revised_prompt'),
          );
        } catch (e) {
          throw ImageGenException('base64 解码失败：$e');
        }

      case ImageResponseMode.jsonUrl:
        final map = _decodeJson(bytes);
        final url = readJsonPath(map, config.customResponsePath);
        if (url.isEmpty) {
          throw ImageGenException('JSON 里找不到图片链接：${config.customResponsePath}');
        }
        var target = url;
        if (!target.startsWith('http://') && !target.startsWith('https://')) {
          final base = config.effectiveBaseUrl;
          target = url.startsWith('/') ? '$base$url' : '$base/$url';
        }
        final http.Response image;
        try {
          image = await _client
              .get(Uri.parse(target), headers: <String, String>{...config.extraHeaders})
              .timeout(const Duration(seconds: 120));
        } catch (e) {
          throw ImageGenException('下载图片失败：$e');
        }
        if (image.statusCode < 200 || image.statusCode >= 300) {
          throw ImageGenException('下载图片失败：HTTP ${image.statusCode}',
              statusCode: image.statusCode);
        }
        final data = Uint8List.fromList(image.bodyBytes);
        if (data.isEmpty) throw ImageGenException('下载到的图片为空');
        final ext = guessImageExtension(data);
        return GeneratedImage(
          bytes: data,
          mimeType: mimeForImageExtension(ext),
          extension: ext,
          sourceUrl: target,
        );
    }
  }

  Map<String, dynamic> _decodeJson(Uint8List bytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      throw ImageGenException('响应不是 JSON 对象');
    } on ImageGenException {
      rethrow;
    } catch (e) {
      throw ImageGenException('响应不是合法 JSON：$e');
    }
  }
}
