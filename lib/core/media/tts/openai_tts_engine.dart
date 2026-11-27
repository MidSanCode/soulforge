import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../http_call.dart';
import 'tts_types.dart';

/// OpenAI 兼容的语音合成引擎。
///
/// 请求：`POST {baseUrl}/audio/speech`
/// ```json
/// {"model":"gpt-4o-mini-tts","input":"...","voice":"alloy",
///  "response_format":"mp3","speed":1.0}
/// ```
/// 响应体直接是音频字节。
///
/// 之所以做成「OpenAI 兼容」而不是「只支持 OpenAI」：SiliconFlow、
/// 各类 one-api / new-api 中转站、本地 vLLM-TTS 都是这套形状，
/// 填个 baseUrl 就能用。
class OpenAiTtsEngine implements TtsEngine {
  OpenAiTtsEngine(this.config, {http.Client? client}) : _client = client ?? http.Client();

  final TtsConfig config;
  final http.Client _client;

  @override
  String get engineId => 'openai';

  @override
  bool get isConfigured => config.provider == TtsProvider.openai && config.apiKey.isNotEmpty;

  /// 拼出请求（拆出来是为了能单测，不必真的发网络请求）。
  HttpCall buildCall(TtsRequest request) {
    final body = <String, dynamic>{
      'model': request.model.isNotEmpty ? request.model : config.model,
      'input': request.text,
      'voice': request.voice.isNotEmpty ? request.voice : config.voice,
      'response_format': request.format.isNotEmpty ? request.format : config.format,
    };
    final speed = (request.rate <= 0 ? config.speed : request.rate).clamp(0.25, 4.0);
    body['speed'] = speed;

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ${config.apiKey}',
      ...config.extraHeaders,
    };

    return HttpCall(
      uri: Uri.parse('${config.effectiveBaseUrl}/audio/speech'),
      headers: headers,
      body: jsonEncode(body),
    );
  }
  @override
  Future<TtsAudio> synthesize(TtsRequest request) async {
    if (!isConfigured) {
      throw TtsException('未配置 TTS：请在 设置 → 语音输出 里填写接口与密钥');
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
        '语音接口返回 ${response.statusCode}：${_errorMessage(response.bodyBytes)}',
        statusCode: response.statusCode,
      );
    }
    if (response.bodyBytes.isEmpty) {
      throw TtsException('语音接口返回了空内容');
    }

    return TtsAudio(
      bytes: Uint8List.fromList(response.bodyBytes),
      mimeType: config.mimeType,
      extension: config.format.toLowerCase(),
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
