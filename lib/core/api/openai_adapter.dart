import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/settings.dart';
import '../prompt/prompt_builder.dart';
import 'backend_adapter.dart';

/// OpenAI 兼容后端（/v1/chat/completions）。
///
/// 适用于：OpenAI、DeepSeek、Moonshot、OpenRouter、Groq、Together、
/// LM Studio、vLLM、llama.cpp server、One API、Ollama(OpenAI 模式) 等。
class OpenAiAdapter extends BackendAdapter {
  const OpenAiAdapter();

  Uri endpoint(ConnectionProfile c) {
    final base = c.effectiveBaseUrl;
    if (base.endsWith('/chat/completions')) return resolveUrl(c, Uri.parse(base));
    return resolveUrl(c, Uri.parse('$base/chat/completions'));
  }

  Map<String, dynamic> buildBody(GenerationRequest r) {
    final body = <String, dynamic>{
      'model': r.model ?? r.connection.model,
      'messages': r.messages.map(_messageJson).toList(),
      'stream': r.stream,
      'temperature': r.samplers.temperature,
      'top_p': r.samplers.topP,
    };

    final maxTokens = r.maxTokens ?? r.connection.maxResponseTokens;
    if (maxTokens > 0) body['max_tokens'] = maxTokens;

    if (r.samplers.frequencyPenalty != 0) body['frequency_penalty'] = r.samplers.frequencyPenalty;
    if (r.samplers.presencePenalty != 0) body['presence_penalty'] = r.samplers.presencePenalty;
    if (r.samplers.seed >= 0) body['seed'] = r.samplers.seed;

    final stops = r.stopStrings.isNotEmpty ? r.stopStrings : r.samplers.stopStrings;
    if (stops.isNotEmpty) body['stop'] = stops.take(4).toList();

    // 部分后端支持非标准采样参数
    if (r.samplers.topK > 0) body['top_k'] = r.samplers.topK;
    if (r.samplers.minP > 0) body['min_p'] = r.samplers.minP;
    if (r.samplers.repetitionPenalty != 1.0) body['repetition_penalty'] = r.samplers.repetitionPenalty;

    if (r.stream) {
      body['stream_options'] = <String, dynamic>{'include_usage': true};
    }

    body.addAll(r.connection.extraBody);
    body.addAll(r.extraBody);
    return body;
  }

  /// 单条消息的 JSON。
  ///
  /// 有图片时 `content` 必须变成「内容块数组」，纯文本后端也认这种格式
  /// （OpenAI 兼容实现基本都支持），所以只在真有图时才切换，避免
  /// 给那些只认字符串的老后端添麻烦。
  Map<String, dynamic> _messageJson(BuiltPromptMessage m) {
    if (!m.hasImages) {
      return <String, dynamic>{'role': m.role, 'content': m.content};
    }
    return <String, dynamic>{
      'role': m.role,
      'content': <Map<String, dynamic>>[
        if (m.content.trim().isNotEmpty)
          <String, dynamic>{'type': 'text', 'text': m.content},
        for (final img in m.images)
          <String, dynamic>{
            'type': 'image_url',
            'image_url': <String, dynamic>{'url': img.dataUrl},
          },
      ],
    };
  }

  @override
  Stream<GenerationChunk> generate(GenerationRequest request, http.Client client) async* {
    if (!request.stream) {
      final text = await generateOnce(request, client);
      yield GenerationChunk(text: text, done: true);
      return;
    }

    final body = buildBody(request);
    final req = http.Request('POST', endpoint(request.connection))
      ..headers.addAll(baseHeaders(request.connection))
      ..body = jsonEncode(body);

    final streamed = await _send(req, client);
    final buffer = StringBuffer();
    var usage = const TokenUsage();
    final decoder = const Utf8Decoder(allowMalformed: true);

    await for (final bytes in streamed.stream) {
      buffer.write(decoder.convert(bytes));
      var content = buffer.toString();
      buffer.clear();

      // 按行解析 SSE
      final lines = content.split('\n');
      // 最后一段可能不完整，留到下一轮
      final tail = lines.removeLast();
      if (tail.trim().isNotEmpty && !tail.startsWith('data:')) {
        buffer.write(tail);
      } else if (tail.trim().isNotEmpty) {
        // 完整的 data 行，但可能是最后一行没有换行符
        lines.add(tail);
      }

      for (var line in lines) {
        line = line.trim();
        if (line.isEmpty) continue;
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload == '[DONE]') {
          yield GenerationChunk(done: true, usage: usage);
          return;
        }
        try {
          final json = jsonDecode(payload);
          if (json is! Map) continue;
          final choices = json['choices'];
          if (choices is List && choices.isNotEmpty) {
            final delta = choices[0]['delta'];
            if (delta is Map) {
              final piece = delta['content'];
              if (piece is String && piece.isNotEmpty) {
                yield GenerationChunk(text: piece);
              }
              final reasoning = delta['reasoning_content'] ?? delta['reasoning'];
              if (reasoning is String && reasoning.isNotEmpty) {
                yield GenerationChunk(text: '', usage: null);
              }
            }
            final finish = choices[0]['finish_reason'];
            if (finish != null && finish.toString().isNotEmpty) {
              // 继续读，等 usage
            }
          }
          final usageJson = json['usage'];
          if (usageJson is Map) {
            usage = TokenUsage(
              promptTokens: (usageJson['prompt_tokens'] as num?)?.toInt() ?? 0,
              completionTokens: (usageJson['completion_tokens'] as num?)?.toInt() ?? 0,
              totalTokens: (usageJson['total_tokens'] as num?)?.toInt() ?? 0,
            );
          }
        } catch (_) {
          // 忽略无法解析的行
        }
      }
    }
    yield GenerationChunk(done: true, usage: usage);
  }

  @override
  Future<String> generateOnce(GenerationRequest request, http.Client client) async {
    final body = buildBody(request..stream = false);
    final response = await client
        .post(endpoint(request.connection),
            headers: baseHeaders(request.connection), body: jsonEncode(body))
        .timeout(Duration(seconds: request.connection.requestTimeoutSeconds));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BackendException(
        _extractError(response.body),
        statusCode: response.statusCode,
        body: response.body,
      );
    }

    final json = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    if (json is! Map) throw BackendException('响应格式异常');
    final choices = json['choices'];
    if (choices is! List || choices.isEmpty) throw BackendException('响应中没有 choices');
    final message = choices[0]['message'];
    if (message is Map) {
      final content = message['content'];
      if (content is String) return content;
      if (content is List) {
        return content
            .whereType<Map>()
            .map((e) => (e['text'] ?? '').toString())
            .join();
      }
    }
    final text = choices[0]['text'];
    return text?.toString() ?? '';
  }

  @override
  Future<List<String>> listModels(ConnectionProfile connection, http.Client client) async {
    try {
      final base = connection.effectiveBaseUrl;
      final uri = resolveUrl(
        connection,
        Uri.parse(base.endsWith('/models') ? base : '$base/models'),
      );
      final response = await client
          .get(uri, headers: baseHeaders(connection))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return <String>[];
      final json = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (json is Map && json['data'] is List) {
        return (json['data'] as List)
            .whereType<Map>()
            .map((e) => (e['id'] ?? '').toString())
            .where((e) => e.isNotEmpty)
            .toList()
          ..sort();
      }
      return <String>[];
    } catch (_) {
      return <String>[];
    }
  }

  Future<http.StreamedResponse> _send(http.BaseRequest req, http.Client client) async {
    final timeout = Duration(seconds: 60);
    try {
      final response = await client.send(req).timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final body = await response.stream.bytesToString();
        throw BackendException(_extractError(body),
            statusCode: response.statusCode, body: body);
      }
      return response;
    } on BackendException {
      rethrow;
    } catch (e) {
      throw BackendException('网络请求失败: $e');
    }
  }

  String _extractError(String body) {
    try {
      final json = jsonDecode(body);
      if (json is Map) {
        final error = json['error'];
        if (error is Map && error['message'] != null) return error['message'].toString();
        if (error is String) return error;
        if (json['message'] != null) return json['message'].toString();
      }
    } catch (_) {}
    return body.length > 300 ? '${body.substring(0, 300)}…' : body;
  }
}
