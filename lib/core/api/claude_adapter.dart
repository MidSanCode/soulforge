import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/settings.dart';
import '../prompt/prompt_builder.dart';
import 'backend_adapter.dart';

/// Anthropic Claude Messages API 适配器。
///
/// Claude 要求 system 单独传递、user/assistant 交替，这里做转换。
class ClaudeAdapter extends BackendAdapter {
  const ClaudeAdapter();

  Uri endpoint(ConnectionProfile c) {
    final base = c.effectiveBaseUrl;
    if (base.endsWith('/messages')) return resolveUrl(c, Uri.parse(base));
    return resolveUrl(c, Uri.parse('$base/messages'));
  }

  @override
  Map<String, String> baseHeaders(ConnectionProfile c) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'text/event-stream',
      'anthropic-version': '2023-06-01',
    };
    if (c.apiKey.trim().isNotEmpty) {
      headers['x-api-key'] = c.apiKey.trim();
    }
    headers.addAll(c.extraHeaders);
    return headers;
  }

  Map<String, dynamic> buildBody(GenerationRequest r) {
    final systemParts = <String>[];
    final messages = <Map<String, dynamic>>[];

    for (final m in r.messages) {
      if (m.role == 'system') {
        systemParts.add(m.content);
        continue;
      }
      final role = m.role == 'assistant' ? 'assistant' : 'user';
      // 合并相邻同角色消息（Claude 要求交替）
      if (messages.isNotEmpty && messages.last['role'] == role) {
        _mergeInto(messages.last, m);
      } else {
        messages.add(<String, dynamic>{'role': role, 'content': _contentOf(m)});
      }
    }

    // Claude 要求以 user 开始；必要时补一条
    if (messages.isEmpty || messages.first['role'] != 'user') {
      messages.insert(0, <String, dynamic>{
        'role': 'user',
        'content': r.prefixText.isNotEmpty ? r.prefixText : '[Continue]',
      });
    }

    final maxTokens = r.maxTokens ?? r.connection.maxResponseTokens;
    final body = <String, dynamic>{
      'model': r.model ?? r.connection.model,
      'max_tokens': maxTokens > 0 ? maxTokens : 4096,
      'messages': messages,
      'temperature': r.samplers.temperature.clamp(0.0, 1.0),
      'top_p': r.samplers.topP,
      'stream': r.stream,
    };
    if (systemParts.isNotEmpty) {
      body['system'] = systemParts.join('\n\n');
    }
    final stops = r.stopStrings.isNotEmpty ? r.stopStrings : r.samplers.stopStrings;
    if (stops.isNotEmpty) body['stop_sequences'] = stops;

    // assistant prefill
    if (r.prefixText.isNotEmpty && messages.isNotEmpty && messages.last['role'] == 'user') {
      messages.add(<String, dynamic>{'role': 'assistant', 'content': r.prefixText});
    }

    body.addAll(r.connection.extraBody);
    body.addAll(r.extraBody);
    return body;
  }

  /// 一条消息的 `content`。
  ///
  /// 没有图片时保持纯字符串——大多数 Claude 兼容代理对「单文本块数组」也认，
  /// 但字符串形式最保险，能少踩一些第三方网关的坑。
  dynamic _contentOf(BuiltPromptMessage m) {
    if (!m.hasImages) return m.content;
    final blocks = _blocksOf(m);
    return blocks.isEmpty
        ? <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': ''},
          ]
        : blocks;
  }

  /// 把一条消息拆成 Claude 的内容块（图片在前、文本在后）。
  List<Map<String, dynamic>> _blocksOf(BuiltPromptMessage m) => <Map<String, dynamic>>[
        for (final img in m.images)
          <String, dynamic>{
            'type': 'image',
            'source': <String, dynamic>{
              'type': 'base64',
              'media_type': img.mimeType,
              'data': img.base64Data,
            },
          },
        if (m.content.trim().isNotEmpty)
          <String, dynamic>{'type': 'text', 'text': m.content},
      ];

  /// 把 [m] 合并进已有的同角色消息。
  ///
  /// 纯文本走原来的 `\n\n` 拼接；一旦涉及图片就必须升级成块数组，
  /// 否则会把 List 插值成字符串（`[Instance of ...]`）发出去。
  void _mergeInto(Map<String, dynamic> target, BuiltPromptMessage m) {
    final current = target['content'];
    final incoming = _blocksOf(m);

    if (current is String && !m.hasImages) {
      target['content'] = '$current\n\n${m.content}';
      return;
    }

    final blocks = <Map<String, dynamic>>[];
    if (current is String) {
      if (current.trim().isNotEmpty) {
        blocks.add(<String, dynamic>{'type': 'text', 'text': current});
      }
    } else if (current is List) {
      for (final b in current) {
        if (b is Map<String, dynamic>) blocks.add(b);
      }
    }

    final onlyText = incoming.length == 1 && incoming.first['type'] == 'text';
    if (onlyText && blocks.isNotEmpty && blocks.last['type'] == 'text') {
      blocks.last['text'] = '${blocks.last['text']}\n\n${incoming.first['text']}';
    } else {
      blocks.addAll(incoming);
    }
    target['content'] = blocks.isEmpty
        ? <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': ''},
          ]
        : blocks;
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

    final response = await client.send(req).timeout(const Duration(seconds: 90));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.stream.bytesToString();
      throw BackendException(_extractError(body), statusCode: response.statusCode, body: body);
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
        if (payload.isEmpty) continue;
        try {
          final json = jsonDecode(payload);
          if (json is! Map) continue;
          final type = json['type']?.toString();
          switch (type) {
            case 'content_block_delta':
              final delta = json['delta'];
              if (delta is Map) {
                final text = delta['text'];
                if (text is String && text.isNotEmpty) {
                  yield GenerationChunk(text: text);
                }
              }
              break;
            case 'message_start':
              final message = json['message'];
              if (message is Map && message['usage'] is Map) {
                final u = message['usage'] as Map;
                usage = TokenUsage(
                  promptTokens: (u['input_tokens'] as num?)?.toInt() ?? 0,
                );
              }
              break;
            case 'message_delta':
              final u = json['usage'];
              if (u is Map) {
                usage = TokenUsage(
                  promptTokens: usage.promptTokens,
                  completionTokens: (u['output_tokens'] as num?)?.toInt() ?? 0,
                  totalTokens: usage.promptTokens + ((u['output_tokens'] as num?)?.toInt() ?? 0),
                );
              }
              break;
            case 'message_stop':
              yield GenerationChunk(done: true, usage: usage);
              return;
            case 'error':
              final error = json['error'];
              final msg = error is Map ? (error['message'] ?? '').toString() : '未知错误';
              yield GenerationChunk(done: true, error: msg);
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
            headers: baseHeaders(req.connection), body: jsonEncode(buildBody(req)))
        .timeout(Duration(seconds: req.connection.requestTimeoutSeconds));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BackendException(_extractError(response.body),
          statusCode: response.statusCode, body: response.body);
    }
    final json = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    if (json is! Map) throw BackendException('响应格式异常');
    final content = json['content'];
    if (content is List) {
      return content
          .whereType<Map>()
          .where((e) => e['type'] == 'text')
          .map((e) => (e['text'] ?? '').toString())
          .join();
    }
    return '';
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
