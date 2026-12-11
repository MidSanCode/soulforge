import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/settings.dart';
import '../prompt/prompt_builder.dart';
import 'backend_adapter.dart';

/// Ollama 原生 API（/api/chat）适配器。
class OllamaAdapter extends BackendAdapter {
  const OllamaAdapter();

  Uri endpoint(ConnectionProfile c) {
    final base = c.effectiveBaseUrl;
    if (base.endsWith('/api/chat')) return resolveUrl(c, Uri.parse(base));
    return resolveUrl(c, Uri.parse('$base/api/chat'));
  }

  Map<String, dynamic> buildBody(GenerationRequest r) {
    final maxTokens = r.maxTokens ?? r.connection.maxResponseTokens;
    final options = <String, dynamic>{
      'temperature': r.samplers.temperature,
      'top_p': r.samplers.topP,
    };
    if (r.samplers.topK > 0) options['top_k'] = r.samplers.topK;
    if (maxTokens > 0) options['num_predict'] = maxTokens;
    if (r.samplers.repetitionPenalty != 1.0) options['repeat_penalty'] = r.samplers.repetitionPenalty;
    final stops = r.stopStrings.isNotEmpty ? r.stopStrings : r.samplers.stopStrings;
    if (stops.isNotEmpty) options['stop'] = stops;

    final body = <String, dynamic>{
      'model': r.model ?? r.connection.model,
      'messages': r.messages.map(_messageJson).toList(),
      'stream': r.stream,
      'options': options,
    };
    body.addAll(r.connection.extraBody);
    body.addAll(r.extraBody);
    return body;
  }

  /// Ollama 的多模态格式：`images` 是裸 base64 数组，不认 data URL。
  Map<String, dynamic> _messageJson(BuiltPromptMessage m) {
    final json = <String, dynamic>{'role': m.role, 'content': m.content};
    if (m.hasImages) {
      json['images'] = m.images.map((e) => e.base64Data).toList();
    }
    return json;
  }

  @override
  Stream<GenerationChunk> generate(GenerationRequest request, http.Client client) async* {
    final req = http.Request('POST', endpoint(request.connection))
      ..headers.addAll(<String, String>{'Content-Type': 'application/json'})
      ..body = jsonEncode(buildBody(request));

    final response = await client.send(req).timeout(const Duration(seconds: 90));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.stream.bytesToString();
      throw BackendException(body, statusCode: response.statusCode, body: body);
    }

    if (!request.stream) {
      final body = await response.stream.bytesToString();
      yield GenerationChunk(text: _extractText(body), done: true);
      return;
    }

    final buffer = StringBuffer();
    final decoder = const Utf8Decoder(allowMalformed: true);
    var usage = const TokenUsage();

    await for (final bytes in response.stream) {
      buffer.write(decoder.convert(bytes));
      final content = buffer.toString();
      buffer.clear();
      final lines = content.split('\n');
      final tail = lines.removeLast();
      if (tail.trim().isNotEmpty) buffer.write(tail);

      for (var line in lines) {
        line = line.trim();
        if (line.isEmpty) continue;
        try {
          final json = jsonDecode(line);
          if (json is! Map) continue;
          final message = json['message'];
          if (message is Map && message['content'] is String) {
            final t = message['content'] as String;
            if (t.isNotEmpty) yield GenerationChunk(text: t);
          }
          if (json['done'] == true) {
            usage = TokenUsage(
              promptTokens: (json['prompt_eval_count'] as num?)?.toInt() ?? 0,
              completionTokens: (json['eval_count'] as num?)?.toInt() ?? 0,
            );
            yield GenerationChunk(done: true, usage: usage);
            return;
          }
          if (json['error'] != null) {
            yield GenerationChunk(done: true, error: json['error'].toString());
            return;
          }
        } catch (_) {}
      }
    }
    yield GenerationChunk(done: true, usage: usage);
  }

  @override
  Future<String> generateOnce(GenerationRequest request, http.Client client) async {
    final req = request..stream = false;
    final response = await client
        .post(endpoint(req.connection),
            headers: <String, String>{'Content-Type': 'application/json'},
            body: jsonEncode(buildBody(req)))
        .timeout(Duration(seconds: req.connection.requestTimeoutSeconds));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BackendException(response.body, statusCode: response.statusCode);
    }
    return _extractText(utf8.decode(response.bodyBytes, allowMalformed: true));
  }

  String _extractText(String body) {
    try {
      final json = jsonDecode(body);
      if (json is Map) {
        final message = json['message'];
        if (message is Map) return (message['content'] ?? '').toString();
        if (json['response'] != null) return json['response'].toString();
      }
    } catch (_) {}
    return '';
  }

  @override
  Future<List<String>> listModels(ConnectionProfile connection, http.Client client) async {
    try {
      final base = connection.effectiveBaseUrl;
      final uri = resolveUrl(connection, Uri.parse('$base/api/tags'));
      final response = await client.get(uri).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return <String>[];
      final json = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (json is Map && json['models'] is List) {
        return (json['models'] as List)
            .whereType<Map>()
            .map((e) => (e['name'] ?? '').toString())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return <String>[];
  }
}

/// KoboldCpp（/api/v1/generate）适配器。
///
/// Kobold 使用单一 prompt 字符串 + 特殊的角色前缀。
class KoboldAdapter extends BackendAdapter {
  const KoboldAdapter();

  Uri endpoint(ConnectionProfile c) {
    final base = c.effectiveBaseUrl;
    if (base.endsWith('/generate')) return resolveUrl(c, Uri.parse(base));
    if (base.endsWith('/api/v1')) return resolveUrl(c, Uri.parse('$base/generate'));
    return resolveUrl(c, Uri.parse('$base/api/v1/generate'));
  }

  /// 把消息数组拼成 Kobold 的 prompt 格式。
  String buildPrompt(GenerationRequest r) {
    final buffer = StringBuffer();
    for (final m in r.messages) {
      switch (m.role) {
        case 'system':
          buffer.writeln(m.content);
          buffer.writeln();
          break;
        case 'user':
          buffer.writeln('User: ${m.content}');
          break;
        case 'assistant':
          buffer.writeln('${m.name.isNotEmpty ? m.name : 'Character'}: ${m.content}');
          break;
      }
    }
    if (r.prefixText.isNotEmpty) buffer.write(r.prefixText);
    return buffer.toString();
  }

  Map<String, dynamic> buildBody(GenerationRequest r) {
    final maxTokens = r.maxTokens ?? r.connection.maxResponseTokens;
    final body = <String, dynamic>{
      'prompt': buildPrompt(r),
      'temperature': r.samplers.temperature,
      'top_p': r.samplers.topP,
      'top_k': r.samplers.topK > 0 ? r.samplers.topK : 0,
      'rep_pen': r.samplers.repetitionPenalty,
      'max_length': maxTokens > 0 ? maxTokens : 256,
      'stream': true,
    };
    final stops = r.stopStrings.isNotEmpty ? r.stopStrings : r.samplers.stopStrings;
    if (stops.isNotEmpty) {
      body['stop_sequence'] = stops;
    }
    body.addAll(r.connection.extraBody);
    body.addAll(r.extraBody);
    return body;
  }

  @override
  Stream<GenerationChunk> generate(GenerationRequest request, http.Client client) async* {
    final req = http.Request('POST', endpoint(request.connection))
      ..headers.addAll(<String, String>{'Content-Type': 'application/json'})
      ..body = jsonEncode(buildBody(request));

    final response = await client.send(req).timeout(const Duration(seconds: 90));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.stream.bytesToString();
      throw BackendException(body, statusCode: response.statusCode, body: body);
    }

    final buffer = StringBuffer();
    final decoder = const Utf8Decoder(allowMalformed: true);

    await for (final bytes in response.stream) {
      buffer.write(decoder.convert(bytes));
      final content = buffer.toString();
      buffer.clear();
      final lines = content.split('\n');
      final tail = lines.removeLast();
      if (tail.trim().isNotEmpty) buffer.write(tail);

      for (var line in lines) {
        line = line.trim();
        if (line.isEmpty) continue;
        try {
          final json = jsonDecode(line);
          if (json is! Map) continue;
          final results = json['results'];
          if (results is List && results.isNotEmpty) {
            final text = results[0]['text'];
            if (text is String && text.isNotEmpty) {
              yield GenerationChunk(text: text);
            }
          }
          if (json['done'] == true) {
            yield GenerationChunk(done: true);
            return;
          }
        } catch (_) {}
      }
    }
    yield GenerationChunk(done: true);
  }

  @override
  Future<String> generateOnce(GenerationRequest request, http.Client client) async {
    final response = await client
        .post(endpoint(request.connection),
            headers: <String, String>{'Content-Type': 'application/json'},
            body: jsonEncode(buildBody(request)))
        .timeout(Duration(seconds: request.connection.requestTimeoutSeconds));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BackendException(response.body, statusCode: response.statusCode);
    }
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (json is Map && json['results'] is List && (json['results'] as List).isNotEmpty) {
        return ((json['results'] as List)[0]['text'] ?? '').toString();
      }
    } catch (_) {}
    return '';
  }

  @override
  Future<List<String>> listModels(ConnectionProfile connection, http.Client client) async {
    try {
      final base = connection.effectiveBaseUrl;
      final uri = resolveUrl(connection, Uri.parse('$base/api/v1/model'));
      final response = await client.get(uri).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return <String>[];
      final json = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (json is Map && json['result'] != null) return <String>[json['result'].toString()];
    } catch (_) {}
    return <String>[];
  }
}
