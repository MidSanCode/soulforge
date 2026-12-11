import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/settings.dart';
import '../prompt/prompt_builder.dart';
import 'backend_adapter.dart';

/// OpenAI Responses API（`POST /v1/responses`）。
///
/// 和 `/chat/completions` 的差别不只是路径：
///
/// - 历史叫 `input`，元素是 `{role, content: [内容块]}`，**没有 messages**
/// - system 消息可以照常作为 `{role: 'system'}` 放进 input（顺序保留），
///   所以不像 Claude 那样需要把 system 抽到顶层
/// - 上限参数叫 `max_output_tokens`（推理模型必填，不填会被拒）
/// - 不支持 `stop` / `frequency_penalty` / `seed`，传了会 400
/// - 流式事件的类型是 `response.output_text.delta` 这类长名字，
///   而不是 `choices[0].delta.content`
///
/// 这里按「最小公分母」写：只用官方文档里稳定的字段，别家兼容网关
/// （One API / New API 之类）转发 Responses 时通常也只实现这些。
class ResponsesAdapter extends BackendAdapter {
  const ResponsesAdapter();

  Uri endpoint(ConnectionProfile c) {
    final base = c.effectiveBaseUrl;
    if (base.endsWith('/responses')) return resolveUrl(c, Uri.parse(base));
    return resolveUrl(c, Uri.parse('$base/responses'));
  }

  Map<String, dynamic> buildBody(GenerationRequest r) {
    final body = <String, dynamic>{
      'model': r.model ?? r.connection.model,
      'input': r.messages.map(_inputItem).toList(),
      'stream': r.stream,
      'temperature': r.samplers.temperature,
      'top_p': r.samplers.topP,
    };

    // 推理模型（o 系列 / gpt-5）不填这个会直接 400。
    final maxTokens = r.maxTokens ?? r.connection.maxResponseTokens;
    if (maxTokens > 0) body['max_output_tokens'] = maxTokens;

    // 续写时把已有前缀当作「已经生成了一半」的 assistant 消息，
    // 再让模型接着写——和 chat/completions 的做法一致。
    if (r.prefixText.isNotEmpty) {
      final input = body['input'] as List<dynamic>;
      input.add(<String, dynamic>{
        'role': 'assistant',
        'content': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'output_text', 'text': r.prefixText},
        ],
      });
    }

    body.addAll(r.connection.extraBody);
    body.addAll(r.extraBody);
    return body;
  }

  /// 一条历史消息 → Responses 的 input item。
  ///
  /// 注意文本块的类型按角色区分：assistant 必须是 `output_text`，
  /// 其他角色是 `input_text`。用反了不会报错，但模型会把 assistant
  /// 的历史当成「用户贴的一段引用」，人设会漂。
  Map<String, dynamic> _inputItem(BuiltPromptMessage m) {
    final isAssistant = m.role == 'assistant';
    final textType = isAssistant ? 'output_text' : 'input_text';

    if (!m.hasImages) {
      return <String, dynamic>{
        'role': m.role,
        'content': <Map<String, dynamic>>[
          <String, dynamic>{'type': textType, 'text': m.content},
        ],
      };
    }

    return <String, dynamic>{
      'role': m.role,
      'content': <Map<String, dynamic>>[
        if (m.content.trim().isNotEmpty)
          <String, dynamic>{'type': textType, 'text': m.content},
        for (final img in m.images)
          <String, dynamic>{'type': 'input_image', 'image_url': img.dataUrl},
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

    final req = http.Request('POST', endpoint(request.connection))
      ..headers.addAll(baseHeaders(request.connection))
      ..body = jsonEncode(buildBody(request));

    final streamed = await client
        .send(req)
        .timeout(Duration(seconds: request.connection.requestTimeoutSeconds));
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      final body = await streamed.stream.bytesToString();
      throw BackendException(_extractError(body),
          statusCode: streamed.statusCode, body: body);
    }

    final buffer = StringBuffer();
    final decoder = const Utf8Decoder(allowMalformed: true);
    var usage = const TokenUsage();

    await for (final bytes in streamed.stream) {
      buffer.write(decoder.convert(bytes));
      final content = buffer.toString();
      buffer.clear();

      final lines = content.split('\n');
      // 最后一段可能是半行，留到下一轮再拼
      final tail = lines.removeLast();
      if (tail.trim().isNotEmpty) buffer.write(tail);

      for (var line in lines) {
        line = line.trim();
        if (line.isEmpty || !line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload.isEmpty || payload == '[DONE]') continue;

        Map<dynamic, dynamic> json;
        try {
          final decoded = jsonDecode(payload);
          if (decoded is! Map) continue;
          json = decoded;
        } catch (_) {
          continue;
        }

        final type = json['type']?.toString() ?? '';
        switch (type) {
          case 'response.output_text.delta':
            final delta = json['delta'];
            if (delta is String && delta.isNotEmpty) {
              yield GenerationChunk(text: delta);
            }
            break;
          case 'response.completed':
          case 'response.incomplete':
            final response = json['response'];
            if (response is Map) {
              usage = _usageOf(response['usage']) ?? usage;
            }
            yield GenerationChunk(done: true, usage: usage);
            return;
          case 'response.failed':
            final response = json['response'];
            final err = response is Map ? response['error'] : null;
            final msg = err is Map ? (err['message'] ?? '').toString() : '';
            yield GenerationChunk(
              done: true,
              error: msg.isEmpty ? '模型返回失败（response.failed）' : msg,
            );
            return;
          case 'error':
            final err = json['error'];
            final msg = err is Map
                ? (err['message'] ?? '').toString()
                : (json['message'] ?? '未知错误').toString();
            yield GenerationChunk(done: true, error: msg);
            return;
          default:
            // response.created / output_item.added / content_part.added /
            // reasoning 相关的增量……都不带正文，忽略即可。
            break;
        }
      }
    }

    yield GenerationChunk(done: true, usage: usage);
  }

  @override
  Future<String> generateOnce(GenerationRequest request, http.Client client) async {
    final req = request..stream = false;
    final response = await client
        .post(endpoint(req.connection),
            headers: baseHeaders(req.connection), body: jsonEncode(buildBody(req)))
        .timeout(Duration(seconds: req.connection.requestTimeoutSeconds));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BackendException(_extractError(response.body),
          statusCode: response.statusCode, body: response.body);
    }

    final json = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    if (json is! Map) throw BackendException('响应格式异常');
    return _textOf(json);
  }

  /// 从非流式响应里取正文。
  ///
  /// `output` 里除了 message 还有 reasoning / tool_call 之类的条目，
  /// 只挑 `type == 'message'` 的 `output_text` 块，不然会把思维链
  /// 当成正文显示出来。
  String _textOf(Map<dynamic, dynamic> json) {
    // 部分兼容网关会直接给个便利字段，先看它
    final flat = json['output_text'];
    if (flat is String && flat.isNotEmpty) return flat;

    final output = json['output'];
    if (output is! List) return '';
    final buffer = StringBuffer();
    for (final item in output) {
      if (item is! Map) continue;
      if (item['type'] != null && item['type'].toString() != 'message') continue;
      final content = item['content'];
      if (content is! List) continue;
      for (final part in content) {
        if (part is! Map) continue;
        final type = part['type']?.toString() ?? '';
        if (type != 'output_text' && type != 'text') continue;
        final text = part['text'];
        if (text is String) buffer.write(text);
      }
    }
    return buffer.toString();
  }

  TokenUsage? _usageOf(Object? raw) {
    if (raw is! Map) return null;
    final input = (raw['input_tokens'] as num?)?.toInt() ?? 0;
    final output = (raw['output_tokens'] as num?)?.toInt() ?? 0;
    final total = (raw['total_tokens'] as num?)?.toInt() ?? (input + output);
    return TokenUsage(promptTokens: input, completionTokens: output, totalTokens: total);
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
