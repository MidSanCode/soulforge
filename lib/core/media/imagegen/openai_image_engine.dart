import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../http_call.dart';
import 'image_gen_types.dart';

/// OpenAI 兼容的生图引擎。
///
/// 请求：`POST {baseUrl}/images/generations`
/// ```json
/// {"model":"gpt-image-1","prompt":"...","n":1,"size":"1024x1024"}
/// ```
/// 响应可能是 `data[0].b64_json`（多数情况）或 `data[0].url`（dall-e 系列），
/// 两种都处理，因为中转站的行为并不统一。
class OpenAiImageEngine implements ImageGenEngine {
  OpenAiImageEngine(this.config, {http.Client? client}) : _client = client ?? http.Client();

  final ImageGenConfig config;
  final http.Client _client;

  @override
  String get engineId => 'openai';

  @override
  bool get isConfigured => config.provider == ImageGenProvider.openai && config.apiKey.isNotEmpty;

  HttpCall buildCall(ImageGenRequest request) {
    final body = <String, dynamic>{
      'model': config.model,
      'prompt': request.prompt,
      'n': request.count < 1 ? 1 : request.count,
      'size': request.size.trim().isEmpty ? config.size : request.size.trim(),
    };
    if (config.sendResponseFormat) {
      body['response_format'] = 'b64_json';
    }
    if (config.quality.trim().isNotEmpty) body['quality'] = config.quality.trim();
    if (config.style.trim().isNotEmpty) body['style'] = config.style.trim();

    return HttpCall(
      uri: Uri.parse('${config.effectiveBaseUrl}/images/generations'),
      headers: <String, String>{
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${config.apiKey}',
        ...config.extraHeaders,
      },
      body: jsonEncode(body),
    );
  }

  @override
  Future<GeneratedImage> generate(ImageGenRequest request) async {
    if (!isConfigured) {
      throw ImageGenException('未配置生图：请在 设置 → 图像生成 里填写接口与密钥');
    }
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
      throw ImageGenException(
        '生图接口返回 ${response.statusCode}：${_errorMessage(response.bodyBytes)}',
        statusCode: response.statusCode,
      );
    }

    return parseResponse(response.bodyBytes);
  }

  /// 解析响应（拆出来便于单测）。
  Future<GeneratedImage> parseResponse(Uint8List bytes) async {
    final Map<String, dynamic> json;
    try {
      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (decoded is! Map) {
        throw ImageGenException('生图响应不是 JSON 对象');
      }
      json = Map<String, dynamic>.from(decoded);
    } catch (e) {
      if (e is ImageGenException) rethrow;
      // 有些自建服务直接返回图片字节
      if (bytes.isNotEmpty) {
        final ext = guessImageExtension(bytes);
        return GeneratedImage(
          bytes: bytes,
          mimeType: mimeForImageExtension(ext),
          extension: ext,
        );
      }
      throw ImageGenException('生图响应解析失败：$e');
    }

    final data = json['data'];
    if (data is! List || data.isEmpty) {
      throw ImageGenException('生图响应里没有 data 数组');
    }
    final first = data.first;
    if (first is! Map) throw ImageGenException('生图响应的 data[0] 不是对象');

    final b64 = first['b64_json']?.toString() ?? '';
    final url = first['url']?.toString() ?? '';
    final revised = first['revised_prompt']?.toString() ?? '';

    if (b64.isNotEmpty) {
      try {
        final raw = b64.contains(',') && b64.startsWith('data:')
            ? b64.substring(b64.indexOf(',') + 1)
            : b64;
        final decoded = base64Decode(raw);
        final ext = guessImageExtension(decoded);
        return GeneratedImage(
          bytes: decoded,
          mimeType: mimeForImageExtension(ext),
          extension: ext,
          revisedPrompt: revised,
        );
      } catch (e) {
        throw ImageGenException('base64 解码失败：$e');
      }
    }

    if (url.isNotEmpty) {
      return downloadImage(url, headers: config.extraHeaders);
    }

    throw ImageGenException('生图响应里既没有 b64_json 也没有 url');
  }

  /// 下载图片（部分接口只给链接）。
  Future<GeneratedImage> downloadImage(
    String url, {
    Map<String, String> headers = const <String, String>{},
  }) async {
    final http.Response response;
    try {
      response = await _client
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 120));
    } catch (e) {
      throw ImageGenException('下载图片失败：$e');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ImageGenException('下载图片失败：HTTP ${response.statusCode}',
          statusCode: response.statusCode);
    }
    if (response.bodyBytes.isEmpty) throw ImageGenException('下载到的图片为空');
    final bytes = Uint8List.fromList(response.bodyBytes);
    final ext = guessImageExtension(bytes);
    return GeneratedImage(
      bytes: bytes,
      mimeType: mimeForImageExtension(ext),
      extension: ext,
      sourceUrl: url,
    );
  }

  String _errorMessage(List<int> body) {
    if (body.isEmpty) return '（无响应体）';
    try {
      final text = utf8.decode(body, allowMalformed: true);
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        final err = decoded['error'];
        if (err is Map && err['message'] != null) return err['message'].toString();
        if (err != null) return err.toString();
        if (decoded['message'] != null) return decoded['message'].toString();
      }
      return text.length > 300 ? '${text.substring(0, 300)}…' : text;
    } catch (_) {
      return '（无法解析响应体）';
    }
  }
}
