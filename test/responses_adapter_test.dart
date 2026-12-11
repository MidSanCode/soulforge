import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soulforge/core/api/backend_adapter.dart';
import 'package:soulforge/core/api/responses_adapter.dart';
import 'package:soulforge/core/models/preset.dart';
import 'package:soulforge/core/models/settings.dart';
import 'package:soulforge/core/prompt/prompt_builder.dart';
import 'package:soulforge/core/prompt/prompt_image.dart';

ConnectionProfile _conn({String proxy = ''}) => ConnectionProfile(
      id: 'c1',
      name: 'OpenAI',
      backend: ApiBackend.openaiResponses,
      baseUrl: 'https://api.openai.com/v1',
      model: 'gpt-4.1-mini',
      apiKey: 'sk-test',
      proxyUrl: proxy,
    );

BuiltPromptMessage _msg(String role, String text, {List<PromptImage> images = const <PromptImage>[]}) =>
    BuiltPromptMessage(role: role, content: text, images: images);

GenerationRequest _req(List<BuiltPromptMessage> messages, {bool stream = false}) =>
    GenerationRequest(
      messages: messages,
      connection: _conn(),
      samplers: SamplerSettings(),
      maxTokens: 256,
      stream: stream,
    );

/// 一段 SSE 文本，模拟 Responses API 的流式事件。
String _sse(List<Map<String, dynamic>> events) => events
    .map((e) => 'data: ${jsonEncode(e)}\n\n')
    .join();

void main() {
  group('ResponsesAdapter 请求体', () {
    test('走 /responses 而不是 /chat/completions', () {
      const adapter = ResponsesAdapter();
      expect(adapter.endpoint(_conn()).toString(),
          'https://api.openai.com/v1/responses');
    });

    test('Base URL 已经写到 /responses 时不重复拼', () {
      const adapter = ResponsesAdapter();
      final c = _conn().copyWith(baseUrl: 'https://gw.example/v1/responses');
      expect(adapter.endpoint(c).toString(), 'https://gw.example/v1/responses');
    });

    test('历史叫 input，上限叫 max_output_tokens', () {
      const adapter = ResponsesAdapter();
      final body = adapter.buildBody(_req(<BuiltPromptMessage>[
        _msg('user', '你好'),
      ]));

      expect(body.containsKey('messages'), isFalse);
      expect(body['input'], isA<List<dynamic>>());
      expect(body['max_output_tokens'], 256);
      expect(body.containsKey('max_tokens'), isFalse);
      // Responses 不支持这两个，传了会 400
      expect(body.containsKey('stop'), isFalse);
      expect(body.containsKey('frequency_penalty'), isFalse);
    });

    test('system 消息留在 input 里，顺序不乱', () {
      const adapter = ResponsesAdapter();
      final body = adapter.buildBody(_req(<BuiltPromptMessage>[
        _msg('system', '你是灰烬女王'),
        _msg('user', '我来了'),
        _msg('system', '【聊天模式】回复要短'),
      ]));

      final input = body['input'] as List<dynamic>;
      expect(input, hasLength(3));
      expect((input[0] as Map)['role'], 'system');
      expect((input[2] as Map)['role'], 'system');
      // 末尾那条必须还在末尾——模式指令放到最前面会被角色设定冲淡
      final lastContent = (input[2] as Map)['content'] as List<dynamic>;
      expect((lastContent.single as Map)['text'], contains('聊天模式'));
    });

    test('assistant 的文本块类型是 output_text', () {
      const adapter = ResponsesAdapter();
      final body = adapter.buildBody(_req(<BuiltPromptMessage>[
        _msg('user', '你好'),
        _msg('assistant', '「你终于来了。」'),
      ]));

      final input = body['input'] as List<dynamic>;
      final userPart = ((input[0] as Map)['content'] as List<dynamic>).single as Map;
      final charPart = ((input[1] as Map)['content'] as List<dynamic>).single as Map;
      expect(userPart['type'], 'input_text');
      // 用反了模型会把历史当「用户贴的引用」，人设会漂
      expect(charPart['type'], 'output_text');
    });

    test('图片走 input_image + data URL', () {
      const adapter = ResponsesAdapter();
      final body = adapter.buildBody(_req(<BuiltPromptMessage>[
        _msg('user', '看图', images: const <PromptImage>[
          PromptImage(mimeType: 'image/png', base64Data: 'AAAA'),
        ]),
      ]));

      final part = ((body['input'] as List<dynamic>).first as Map)['content'];
      final blocks = part as List<dynamic>;
      expect(blocks, hasLength(2));
      expect((blocks[0] as Map)['type'], 'input_text');
      expect((blocks[1] as Map)['type'], 'input_image');
      expect((blocks[1] as Map)['image_url'], 'data:image/png;base64,AAAA');
    });

    test('续写时把前缀补成一条 assistant 消息', () {
      const adapter = ResponsesAdapter();
      final req = GenerationRequest(
        messages: <BuiltPromptMessage>[_msg('user', '继续说')],
        connection: _conn(),
        prefixText: '「你终于',
        maxTokens: 128,
      );
      final input = adapter.buildBody(req)['input'] as List<dynamic>;
      expect(input, hasLength(2));
      expect((input.last as Map)['role'], 'assistant');
    });
  });

  group('ResponsesAdapter 流式解析', () {
    test('output_text.delta 拼成正文，completed 带 usage 结束', () async {
      const adapter = ResponsesAdapter();
      final sse = _sse(<Map<String, dynamic>>[
        <String, dynamic>{'type': 'response.created'},
        <String, dynamic>{
          'type': 'response.output_text.delta',
          'delta': '「你终于',
        },
        <String, dynamic>{
          'type': 'response.output_text.delta',
          'delta': '来了。」',
        },
        <String, dynamic>{
          'type': 'response.completed',
          'response': <String, dynamic>{
            'usage': <String, dynamic>{
              'input_tokens': 120,
              'output_tokens': 9,
              'total_tokens': 129,
            },
          },
        },
      ]);

      final client = MockClient((_) async => http.Response(sse, 200,
          headers: <String, String>{
            'content-type': 'text/event-stream; charset=utf-8',
          }));

      final chunks = await adapter.generate(_req(
        <BuiltPromptMessage>[_msg('user', '你好')],
        stream: true,
      ), client).toList();

      final text = chunks.map((c) => c.text).join();
      expect(text, '「你终于来了。」');

      final done = chunks.last;
      expect(done.done, isTrue);
      expect(done.usage!.promptTokens, 120);
      expect(done.usage!.completionTokens, 9);
      expect(done.usage!.totalTokens, 129);
    });

    test('response.failed 把上游原因当错误抛出来', () async {
      const adapter = ResponsesAdapter();
      final sse = _sse(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'response.failed',
          'response': <String, dynamic>{
            'error': <String, dynamic>{'message': '模型被内容策略拦下了'},
          },
        },
      ]);
      final client = MockClient((_) async => http.Response(sse, 200,
          headers: <String, String>{
            'content-type': 'text/event-stream; charset=utf-8',
          }));

      final chunks = await adapter
          .generate(_req(<BuiltPromptMessage>[_msg('user', '你好')], stream: true), client)
          .toList();

      expect(chunks.last.error, '模型被内容策略拦下了');
    });

    test('HTTP 4xx 抛 BackendException 并带上状态码', () async {
      const adapter = ResponsesAdapter();
      final client = MockClient((_) async => http.Response(
            jsonEncode(<String, dynamic>{
              'error': <String, dynamic>{'message': 'Invalid model'},
            }),
            404,
            headers: <String, String>{'content-type': 'application/json'},
          ));

      expect(
        () => adapter
            .generate(_req(<BuiltPromptMessage>[_msg('user', 'hi')], stream: true), client)
            .toList(),
        throwsA(isA<BackendException>()
            .having((e) => e.statusCode, 'statusCode', 404)
            .having((e) => e.message, 'message', 'Invalid model')),
      );
    });
  });

  group('ResponsesAdapter 非流式', () {
    test('只取 message 里的 output_text，不把思维链当正文', () async {
      const adapter = ResponsesAdapter();
      final client = MockClient((_) async => http.Response(
            jsonEncode(<String, dynamic>{
              'output': <Map<String, dynamic>>[
                <String, dynamic>{
                  'type': 'reasoning',
                  'content': <Map<String, dynamic>>[
                    <String, dynamic>{'type': 'output_text', 'text': '我想想……'},
                  ],
                },
                <String, dynamic>{
                  'type': 'message',
                  'role': 'assistant',
                  'content': <Map<String, dynamic>>[
                    <String, dynamic>{'type': 'output_text', 'text': '「你终于来了。」'},
                  ],
                },
              ],
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          ));

      final text = await adapter.generateOnce(
        _req(<BuiltPromptMessage>[_msg('user', '你好')]),
        client,
      );
      expect(text, '「你终于来了。」');
      expect(text.contains('我想想'), isFalse);
    });

    test('流式开关关闭时 generate 直接返回整段', () async {
      const adapter = ResponsesAdapter();
      final client = MockClient((_) async => http.Response(
            jsonEncode(<String, dynamic>{
              'output_text': '好的',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
          ));

      final chunks = await adapter
          .generate(_req(<BuiltPromptMessage>[_msg('user', 'hi')]), client)
          .toList();
      expect(chunks.single.text, '好的');
      expect(chunks.single.done, isTrue);
    });
  });

  group('CORS 代理', () {
    final direct = Uri.parse('https://api.openai.com/v1/responses');

    test('留空就是直连', () {
      expect(BackendAdapter.applyProxy('', direct), direct);
      expect(BackendAdapter.applyProxy('   ', direct), direct);
    });

    test('{url} 占位符替换成编码后的地址', () {
      final proxied =
          BackendAdapter.applyProxy('https://cors.example/?url={url}', direct);
      expect(proxied.host, 'cors.example');
      // 真实地址必须被编码进查询串，否则代理只拿到前半段
      expect(proxied.query, contains('https%3A%2F%2Fapi.openai.com'));
      expect(proxied.queryParameters['url'], direct.toString());
    });

    test('{raw} 占位符保留原样', () {
      final proxied = BackendAdapter.applyProxy('https://cors.example/{raw}', direct);
      expect(proxied.toString(), 'https://cors.example/$direct');
    });

    test('纯前缀写法把地址拼在后面', () {
      final proxied = BackendAdapter.applyProxy('https://cors.example/', direct);
      expect(proxied.toString(), 'https://cors.example/https://api.openai.com/v1/responses');
    });

    test('适配器端点会经过代理', () {
      const adapter = ResponsesAdapter();
      final url = adapter.endpoint(_conn(proxy: 'https://cors.example/?url={url}'));
      expect(url.host, 'cors.example');
      expect(url.queryParameters['url'], 'https://api.openai.com/v1/responses');
    });
  });

  group('自定义请求头解析', () {
    test('冒号与等号都认', () {
      final headers = parseHeaderLines('X-Title: 灵魂熔炉\nHTTP-Referer=https://a.com');
      expect(headers['X-Title'], '灵魂熔炉');
      expect(headers['HTTP-Referer'], 'https://a.com');
    });

    test('值里带冒号不会被切断', () {
      final headers = parseHeaderLines('X-Url: https://a.com:8443/x');
      expect(headers['X-Url'], 'https://a.com:8443/x');
    });

    test('整段 JSON 也能吃', () {
      final headers = parseHeaderLines('{"X-Title": "SillyTavern"}');
      expect(headers['X-Title'], 'SillyTavern');
    });

    test('空行与注释被忽略', () {
      final headers = parseHeaderLines('\n# 说明\nX-A: 1\n\n');
      expect(headers, hasLength(1));
      expect(headers['X-A'], '1');
    });

    test('往返不丢数据', () {
      const raw = <String, String>{'X-A': '1', 'X-B': 'two words'};
      expect(parseHeaderLines(formatHeaderLines(raw)), raw);
    });

    test('请求头真的进了请求', () async {
      const adapter = ResponsesAdapter();
      late Map<String, String> seen;
      final client = MockClient((req) async {
        seen = req.headers;
        return http.Response(jsonEncode(<String, dynamic>{'output_text': 'ok'}), 200,
            headers: <String, String>{'content-type': 'application/json'});
      });

      final conn = _conn().copyWith(
        extraHeaders: <String, String>{'X-Title': 'SoulForge', 'HTTP-Referer': 'https://a.com'},
      );
      await adapter.generateOnce(
        GenerationRequest(
          messages: <BuiltPromptMessage>[_msg('user', 'hi')],
          connection: conn,
          maxTokens: 32,
        ),
        client,
      );

      expect(seen['X-Title'], 'SoulForge');
      expect(seen['HTTP-Referer'], 'https://a.com');
      expect(seen['Authorization'], 'Bearer sk-test');
    });
  });
}
