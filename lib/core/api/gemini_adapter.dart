import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/settings.dart';
import '../prompt/prompt_builder.dart';
import 'backend_adapter.dart';

/// Google Gemini（Generative Language API）适配器。
class GeminiAdapter extends BackendAdapter {
  const GeminiAdapter();

  Uri endpoint(ConnectionProfile c, {required String model, required bool stream}) {
    final base = c.effectiveBaseUrl;
    final action = stream ? 'streamGenerateContent' : 'generateContent';
    return resolveUrl(
      c,
      Uri.parse('$base/models/$model:$action?key=${Uri.encodeQueryComponent(c.apiKey.trim())}&alt=sse'),
    );
  }

  Map<String, dynamic> buildBody(GenerationRequest r) {
    final systemParts = <String>[];
    final contents = <Map<String, dynamic>>[];

    for (final m in r.messages) {
      if (m.role == 'system') {
        systemParts.add(m.content);
        continue;
      }
      final role = m.role == 'assistant' ? 'model' : 'user';
      final parts = _partsOf(m);
      if (contents.isNotEmpty && contents.last['role'] == role) {
        (contents.last['parts'] as List).addAll(parts);
      } else {
        contents.add(<String, dynamic>{'role': role, 'parts': parts});
      }
    }

    if (contents.isEmpty || contents.first['role'] != 'user') {
      contents.insert(0, <String, dynamic>{
        'role': 'user',
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': '[Continue]'},
        ],
      });
    }

    final maxTokens = r.maxTokens ?? r.connection.maxResponseTokens;
    final generationConfig = <String, dynamic>{
      'temperature': r.samplers.temperature,
      'topP': r.samplers.topP,
    };
    if (maxTokens > 0) generationConfig['maxOutputTokens'] = maxTokens;
    if (r.samplers.topK > 0) generationConfig['topK'] = r.samplers.topK;
    final stops = r.stopStrings.isNotEmpty ? r.stopStrings : r.samplers.stopStrings;
    if (stops.isNotEmpty) generationConfig['stopSequences'] = stops.take(5).toList();

    final body = <String, dynamic>{
      'contents': contents,
      'generationConfig': generationConfig,
    };
    if (systemParts.isNotEmpty) {
      body['systemInstruction'] = <String, dynamic>{
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': systemParts.join('\n\n')},
        ],
      };
    }

    // 安全设置全部放开，角色扮演需要
    body['safetySettings'] = <Map<String, dynamic>>[
      <String, dynamic>{'category': 'HARM_CATEGORY_HARASSMENT', 'threshold': 'BLOCK_NONE'},
      <String, dynamic>{'category': 'HARM_CATEGORY_HATE_SPEECH', 'threshold': 'BLOCK_NONE'},
      <String, dynamic>{'category': 'HARM_CATEGORY_SEXUALLY_EXPLICIT', 'threshold': 'BLOCK_NONE'},
      <String, dynamic>{'category': 'HARM_CATEGORY_DANGEROUS_CONTENT', 'threshold': 'BLOCK_NONE'},
    ];

    body.addAll(r.connection.extraBody);
    body.addAll(r.extraBody);
    return body;
  }

  /// 一条消息拆成 Gemini 的 `parts`（图片在前、文本在后）。
  ///
  /// Gemini 的图片走 `inline_data`，base64 不能带 `data:` 前缀。
  List<Map<String, dynamic>> _partsOf(BuiltPromptMessage m) {
    final parts = <Map<String, dynamic>>[
      for (final img in m.images)
        <String, dynamic>{
          'inline_data': <String, dynamic>{
            'mime_type': img.mimeType,
            'data': img.base64Data,
          },
        },
      if (m.content.trim().isNotEmpty)
        <String, dynamic>{'text': m.content},
    ];
    if (parts.isEmpty) parts.add(<String, dynamic>{'text': ''});
    return parts;
  }

  @override
  Stream<GenerationChunk> generate(GenerationRequest request, http.Client client) async* {
    final model = request.model ?? request.connection.model;
    final stream = request.stream;

    final req = http.Request('POST', endpoint(request.connection, model: model, stream: stream))
      ..headers.addAll(<String, String>{
        'Content-Type': 'application/json',
        'Accept': stream ? 'text/event-stream' : 'application/json',
      })
      ..body = jsonEncode(buildBody(request));

    final response = await client.send(req).timeout(const Duration(seconds: 90));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.stream.bytesToString();
      throw BackendException(_extractError(body), statusCode: response.statusCode, body: body);
    }

    if (!stream) {
      final body = await response.stream.bytesToString();
      final text = _extractText(body);
      yield GenerationChunk(text: text, done: true);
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
        if (line.isEmpty || !line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload.isEmpty || payload == '[DONE]') continue;
        try {
          final json = jsonDecode(payload);
          if (json is! Map) continue;
          final candidates = json['candidates'];
          if (candidates is List && candidates.isNotEmpty) {
            final c = candidates[0];
            if (c is Map) {
              final parts = c['content']?['parts'];
              if (parts is List) {
                for (final p in parts) {
                  if (p is Map && p['text'] is String) {
                    final t = p['text'] as String;
                    if (t.isNotEmpty) yield GenerationChunk(text: t);
                  }
                }
              }
            }
          }
          final meta = json['usageMetadata'];
          if (meta is Map) {
            usage = TokenUsage(
              promptTokens: (meta['promptTokenCount'] as num?)?.toInt() ?? 0,
              completionTokens: (meta['candidatesTokenCount'] as num?)?.toInt() ?? 0,
              totalTokens: (meta['totalTokenCount'] as num?)?.toInt() ?? 0,
            );
          }
        } catch (_) {}
      }
    }
    yield GenerationChunk(done: true, usage: usage);
  }

  @override
  Future<String> generateOnce(GenerationRequest request, http.Client client) async {
    final model = request.model ?? request.connection.model;
    final response = await client
        .post(endpoint(request.connection, model: model, stream: false),
            headers: <String, String>{'Content-Type': 'application/json'},
            body: jsonEncode(buildBody(request)))
        .timeout(Duration(seconds: request.connection.requestTimeoutSeconds));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BackendException(_extractError(response.body),
          statusCode: response.statusCode, body: response.body);
    }
    return _extractText(utf8.decode(response.bodyBytes, allowMalformed: true));
  }

  String _extractText(String body) {
    try {
      final json = jsonDecode(body);
      if (json is! Map) return '';
      final candidates = json['candidates'];
      if (candidates is! List || candidates.isEmpty) return '';
      final parts = candidates[0]['content']?['parts'];
      if (parts is List) {
        return parts
            .whereType<Map>()
            .map((e) => (e['text'] ?? '').toString())
            .join();
      }
    } catch (_) {}
    return '';
  }

  @override
  Future<List<String>> listModels(ConnectionProfile connection, http.Client client) async {
    try {
      final base = connection.effectiveBaseUrl;
      final uri = resolveUrl(
        connection,
        Uri.parse('$base/models?key=${Uri.encodeQueryComponent(connection.apiKey.trim())}'),
      );
      final response = await client.get(uri).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return <String>[];
      final json = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (json is Map && json['models'] is List) {
        return (json['models'] as List)
            .whereType<Map>()
            .map((e) => (e['name'] ?? '').toString().replaceFirst('models/', ''))
            .where((e) => e.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return <String>[];
  }

  String _extractError(String body) {
    try {
      final json = jsonDecode(body);
      if (json is Map && json['error'] is Map) {
        return (json['error'] as Map)['message']?.toString() ?? body;
      }
    } catch (_) {}
    return body.length > 300 ? '${body.substring(0, 300)}…' : body;
  }
}
