import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soulforge/core/io/app_paths.dart';
import 'package:soulforge/core/media/imagegen/custom_image_engine.dart';
import 'package:soulforge/core/media/imagegen/image_gen_service.dart';
import 'package:soulforge/core/media/imagegen/image_gen_types.dart';
import 'package:soulforge/core/media/imagegen/openai_image_engine.dart';
import 'package:soulforge/core/media/media_config.dart';
import 'package:soulforge/core/media/tts/api_speech_service.dart';
import 'package:soulforge/core/media/tts/custom_tts_engine.dart';
import 'package:soulforge/core/media/tts/openai_tts_engine.dart';
import 'package:soulforge/core/media/tts/tts_types.dart';
import 'package:soulforge/core/models/settings.dart';

void main() {
  group('cleanForSpeech', () {
    test('去掉 *动作描写*', () {
      expect(cleanForSpeech('「你回来了。」*她放下手里的书*'), '「你回来了。」');
    });

    test('去掉 markdown 记号并折叠空白', () {
      expect(cleanForSpeech('# 标题\n\n**重点**  内容'), '标题 重点 内容');
    });

    test('去掉代码块', () {
      expect(cleanForSpeech('看这里\n```dart\nprint(1);\n```\n完了'), '看这里 完了');
    });

    test('空文本返回空串', () {
      expect(cleanForSpeech('   \n  '), '');
    });

    test('超长文本在句子边界截断', () {
      final long = '这是一句话。' * 400;
      final out = cleanForSpeech(long, maxChars: 100);
      expect(out.length, lessThanOrEqualTo(101));
      expect(out.endsWith('。'), isTrue);
    });

    test('没有标点时用省略号截断', () {
      final long = 'a' * 300;
      final out = cleanForSpeech(long, maxChars: 50);
      expect(out.endsWith('…'), isTrue);
      expect(out.length, 51);
    });
  });

  group('TtsConfig', () {
    test('JSON 往返保留全部字段', () {
      final config = TtsConfig(
        provider: TtsProvider.custom,
        baseUrl: 'https://tts.example.com',
        apiKey: 'k-1',
        model: 'm',
        voice: 'v',
        format: 'wav',
        speed: 1.5,
        customUrl: 'https://tts.example.com/speak',
        customBody: '{"t":"{{text}}"}',
        customResponseMode: TtsResponseMode.jsonUrl,
        customResponsePath: 'data.url',
        maxChars: 500,
        autoSpeak: false,
      );
      final restored = TtsConfig.fromJson(config.toJson());
      expect(restored.provider, TtsProvider.custom);
      expect(restored.baseUrl, 'https://tts.example.com');
      expect(restored.apiKey, 'k-1');
      expect(restored.format, 'wav');
      expect(restored.speed, 1.5);
      expect(restored.customResponseMode, TtsResponseMode.jsonUrl);
      expect(restored.customResponsePath, 'data.url');
      expect(restored.maxChars, 500);
      expect(restored.autoSpeak, isFalse);
    });

    test('未知 provider 退回 none', () {
      final config = TtsConfig.fromJson(<String, dynamic>{'provider': 'nonsense'});
      expect(config.provider, TtsProvider.none);
      expect(config.isConfigured, isFalse);
    });

    test('baseUrl 末尾斜杠被剥掉', () {
      final config = TtsConfig(baseUrl: 'https://a.com/v1///');
      expect(config.effectiveBaseUrl, 'https://a.com/v1');
    });

    test('格式映射到 mime', () {
      expect(TtsConfig(format: 'mp3').mimeType, 'audio/mpeg');
      expect(TtsConfig(format: 'wav').mimeType, 'audio/wav');
      expect(TtsConfig(format: 'opus').mimeType, 'audio/ogg');
    });
  });

  group('OpenAiTtsEngine', () {
    final config = TtsConfig(
      provider: TtsProvider.openai,
      baseUrl: 'https://api.example.com/v1/',
      apiKey: 'sk-test',
      model: 'tts-1',
      voice: 'nova',
      format: 'mp3',
      speed: 1.2,
    );

    test('请求地址与鉴权头正确', () {
      final call = OpenAiTtsEngine(config).buildCall(const TtsRequest(text: '你好'));
      expect(call.uri.toString(), 'https://api.example.com/v1/audio/speech');
      expect(call.headers['Authorization'], 'Bearer sk-test');
      expect(call.headers['Content-Type'], 'application/json');
    });

    test('请求体使用配置里的模型与音色', () {
      final call = OpenAiTtsEngine(config).buildCall(const TtsRequest(text: '你好'));
      final body = jsonDecode(call.body) as Map<String, dynamic>;
      expect(body['model'], 'tts-1');
      expect(body['voice'], 'nova');
      expect(body['input'], '你好');
      expect(body['response_format'], 'mp3');
      expect(body['speed'], 1.2);
    });

    test('rate 覆盖配置里的 speed，并被夹到合法区间', () {
      final engine = OpenAiTtsEngine(config);
      final fast = jsonDecode(engine.buildCall(const TtsRequest(text: 'a', rate: 9)).body);
      expect(fast['speed'], 4.0);
      final slow = jsonDecode(engine.buildCall(const TtsRequest(text: 'a', rate: 0.01)).body);
      expect(slow['speed'], 0.25);
    });

    test('没配密钥时判定为未配置', () {
      final engine = OpenAiTtsEngine(TtsConfig(provider: TtsProvider.openai));
      expect(engine.isConfigured, isFalse);
    });

    test('返回字节被包装成 TtsAudio', () async {
      final bytes = Uint8List.fromList(<int>[0x49, 0x44, 0x33, 0x04]);
      final client = MockClient((request) async {
        expect(request.url.path, '/v1/audio/speech');
        return http.Response.bytes(bytes, 200, headers: <String, String>{
          'content-type': 'audio/mpeg',
        });
      });
      final audio = await OpenAiTtsEngine(config, client: client)
          .synthesize(const TtsRequest(text: '你好'));
      expect(audio.bytes, bytes);
      expect(audio.mimeType, 'audio/mpeg');
      expect(audio.extension, 'mp3');
    });

    test('非 2xx 抛 TtsException 并带上服务端消息', () async {
      final client = MockClient((request) async => http.Response.bytes(
            utf8.encode(jsonEncode(<String, dynamic>{
              'error': <String, dynamic>{'message': 'invalid api key'},
            })),
            401,
          ));
      expect(
        () => OpenAiTtsEngine(config, client: client).synthesize(const TtsRequest(text: 'a')),
        throwsA(isA<TtsException>().having((e) => e.message, 'message', contains('invalid api key'))),
      );
    });
  });

  group('CustomTtsEngine', () {
    test('占位符被替换且文本被正确转义', () {
      final config = TtsConfig(
        provider: TtsProvider.custom,
        baseUrl: 'https://x.com',
        apiKey: 'k',
        model: 'mm',
        voice: 'vv',
        customUrl: '{{baseUrl}}/tts/speak',
        customBody: '{"text":"{{text}}","voice":"{{voice}}","model":"{{model}}"}',
      );
      final call = CustomTtsEngine(config).buildCall(
        const TtsRequest(text: '他说"你好"\n换行'),
      );
      expect(call.uri.toString(), 'https://x.com/tts/speak');
      expect(call.headers['Authorization'], 'Bearer k');

      // 关键：含引号与换行的文本必须仍然是合法 JSON
      final body = jsonDecode(call.body) as Map<String, dynamic>;
      expect(body['text'], '他说"你好"\n换行');
      expect(body['voice'], 'vv');
      expect(body['model'], 'mm');
    });

    test('base64 响应被解码', () async {
      final audio = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
      final client = MockClient((request) async => http.Response.bytes(
            utf8.encode(jsonEncode(<String, dynamic>{
              'data': <String, dynamic>{'audio': base64Encode(audio)},
            })),
            200,
          ));
      final config = TtsConfig(
        provider: TtsProvider.custom,
        customUrl: 'https://x.com/tts',
        customResponseMode: TtsResponseMode.jsonBase64,
        customResponsePath: 'data.audio',
      );
      final result = await CustomTtsEngine(config, client: client)
          .synthesize(const TtsRequest(text: 'hi'));
      expect(result.bytes, audio);
    });

    test('data URI 前缀被剥掉', () async {
      final audio = Uint8List.fromList(<int>[9, 9, 9]);
      final client = MockClient((request) async => http.Response.bytes(
            utf8.encode(jsonEncode(<String, dynamic>{
              'audio': 'data:audio/mp3;base64,${base64Encode(audio)}',
            })),
            200,
          ));
      final config = TtsConfig(
        provider: TtsProvider.custom,
        customUrl: 'https://x.com/tts',
        customResponseMode: TtsResponseMode.jsonBase64,
        customResponsePath: 'audio',
      );
      final result = await CustomTtsEngine(config, client: client)
          .synthesize(const TtsRequest(text: 'hi'));
      expect(result.bytes, audio);
    });

    test('jsonUrl 模式会再下载一次', () async {
      final audio = Uint8List.fromList(<int>[7, 7]);
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        if (request.url.path.endsWith('/tts')) {
          return http.Response.bytes(
            utf8.encode(jsonEncode(<String, dynamic>{
              'data': <String, dynamic>{'url': '/files/a.mp3'},
            })),
            200,
          );
        }
        expect(request.url.toString(), 'https://x.com/files/a.mp3');
        return http.Response.bytes(audio, 200);
      });
      final config = TtsConfig(
        provider: TtsProvider.custom,
        baseUrl: 'https://x.com',
        customUrl: 'https://x.com/tts',
        customResponseMode: TtsResponseMode.jsonUrl,
        customResponsePath: 'data.url',
      );
      final result = await CustomTtsEngine(config, client: client)
          .synthesize(const TtsRequest(text: 'hi'));
      expect(result.bytes, audio);
      expect(calls, 2);
    });

    test('字段路径找不到时报错', () async {
      final client = MockClient((request) async => http.Response.bytes(
            utf8.encode(jsonEncode(<String, dynamic>{'other': 1})),
            200,
          ));
      final config = TtsConfig(
        provider: TtsProvider.custom,
        customUrl: 'https://x.com/tts',
        customResponseMode: TtsResponseMode.jsonBase64,
        customResponsePath: 'data.audio',
      );
      expect(
        () => CustomTtsEngine(config, client: client).synthesize(const TtsRequest(text: 'a')),
        throwsA(isA<TtsException>()),
      );
    });
  });

  group('readJsonPath', () {
    test('按点号取值', () {
      final json = <String, dynamic>{
        'data': <String, dynamic>{
          'items': <dynamic>[
            <String, dynamic>{'url': 'u1'},
            <String, dynamic>{'url': 'u2'},
          ],
        },
      };
      expect(readJsonPath(json, 'data.items.1.url'), 'u2');
      expect(readJsonPath(json, 'data.items.5.url'), '');
      expect(readJsonPath(json, 'missing.path'), '');
      expect(readJsonPath(json, ''), '');
    });
  });

  group('ImageGenConfig', () {
    test('JSON 往返', () {
      final config = ImageGenConfig(
        provider: ImageGenProvider.custom,
        baseUrl: 'https://img.example.com',
        apiKey: 'k',
        model: 'flux',
        size: '768x768',
        customUrl: 'https://img.example.com/gen',
        customResponseMode: ImageResponseMode.jsonUrl,
        customResponsePath: 'data.0.url',
        saveToDisk: false,
      );
      final restored = ImageGenConfig.fromJson(config.toJson());
      expect(restored.provider, ImageGenProvider.custom);
      expect(restored.model, 'flux');
      expect(restored.size, '768x768');
      expect(restored.customResponseMode, ImageResponseMode.jsonUrl);
      expect(restored.saveToDisk, isFalse);
    });

    test('默认模板替换后是合法 JSON', () {
      final config = ImageGenConfig(
        provider: ImageGenProvider.custom,
        model: 'flux',
        size: '1024x1024',
      );
      final body = ImageGenConfig.defaultCustomBody
          .replaceAll('{{model}}', config.model)
          .replaceAll('{{prompt}}', 'a cat')
          .replaceAll('{{n}}', '1')
          .replaceAll('{{size}}', config.size);
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      expect(decoded['prompt'], 'a cat');
    });
  });

  group('guessImageExtension', () {
    test('识别 PNG', () {
      expect(guessImageExtension(Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0])), 'png');
    });

    test('识别 JPEG', () {
      expect(guessImageExtension(Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0])), 'jpg');
    });

    test('识别 WEBP', () {
      final bytes = Uint8List.fromList(<int>[
        0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50,
      ]);
      expect(guessImageExtension(bytes), 'webp');
    });

    test('未知格式退回 png', () {
      expect(guessImageExtension(Uint8List.fromList(<int>[1, 2, 3])), 'png');
    });
  });

  group('OpenAiImageEngine', () {
    final config = ImageGenConfig(
      provider: ImageGenProvider.openai,
      baseUrl: 'https://api.example.com/v1/',
      apiKey: 'sk-x',
      model: 'gpt-image-1',
      size: '1024x1024',
      sendResponseFormat: false,
    );

    test('默认不带 response_format（gpt-image-1 不接受）', () {
      final call = OpenAiImageEngine(config).buildCall(const ImageGenRequest(prompt: 'a cat'));
      expect(call.uri.toString(), 'https://api.example.com/v1/images/generations');
      final body = jsonDecode(call.body) as Map<String, dynamic>;
      expect(body.containsKey('response_format'), isFalse);
      expect(body['model'], 'gpt-image-1');
      expect(body['prompt'], 'a cat');
      expect(body['n'], 1);
      expect(body['size'], '1024x1024');
    });

    test('开启后带上 response_format', () {
      final call = OpenAiImageEngine(config.copyWith(sendResponseFormat: true))
          .buildCall(const ImageGenRequest(prompt: 'a cat'));
      final body = jsonDecode(call.body) as Map<String, dynamic>;
      expect(body['response_format'], 'b64_json');
    });

    test('请求尺寸优先用请求里的值', () {
      final call = OpenAiImageEngine(config)
          .buildCall(const ImageGenRequest(prompt: 'a cat', size: '512x512'));
      final body = jsonDecode(call.body) as Map<String, dynamic>;
      expect(body['size'], '512x512');
    });

    test('解析 b64_json 响应', () async {
      // 1x1 PNG 的头 4 字节足够判断格式
      final png = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
      final engine = OpenAiImageEngine(config);
      final image = await engine.parseResponse(Uint8List.fromList(utf8.encode(jsonEncode(
        <String, dynamic>{
          'data': <dynamic>[
            <String, dynamic>{
              'b64_json': base64Encode(png),
              'revised_prompt': 'a cute cat',
            },
          ],
        },
      ))));
      expect(image.bytes, png);
      expect(image.extension, 'png');
      expect(image.revisedPrompt, 'a cute cat');
    });

    test('响应里既无 b64 也无 url 时报错', () async {
      final engine = OpenAiImageEngine(config);
      expect(
        () => engine.parseResponse(
          Uint8List.fromList(utf8.encode(jsonEncode(<String, dynamic>{'data': <dynamic>[]}))),
        ),
        throwsA(isA<ImageGenException>()),
      );
    });

    test('url 模式会下载图片', () async {
      final png = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 9]);
      final client = MockClient((request) async {
        if (request.url.host == 'api.example.com') {
          return http.Response.bytes(
            utf8.encode(jsonEncode(<String, dynamic>{
              'data': <dynamic>[
                <String, dynamic>{'url': 'https://cdn.example.com/a.png'},
              ],
            })),
            200,
          );
        }
        return http.Response.bytes(png, 200);
      });
      final image = await OpenAiImageEngine(config, client: client)
          .generate(const ImageGenRequest(prompt: 'a cat'));
      expect(image.bytes, png);
      expect(image.sourceUrl, 'https://cdn.example.com/a.png');
    });
  });

  group('CustomImageEngine', () {
    test('base64 模式解析', () async {
      final png = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 5, 6]);
      final client = MockClient((request) async => http.Response.bytes(
            utf8.encode(jsonEncode(<String, dynamic>{
              'data': <dynamic>[
                <String, dynamic>{'b64_json': base64Encode(png)},
              ],
            })),
            200,
          ));
      final config = ImageGenConfig(
        provider: ImageGenProvider.custom,
        customUrl: 'https://x.com/gen',
        customResponseMode: ImageResponseMode.jsonBase64,
        customResponsePath: 'data.0.b64_json',
      );
      final image = await CustomImageEngine(config, client: client)
          .generate(const ImageGenRequest(prompt: 'a cat'));
      expect(image.bytes, png);
    });

    test('请求体里的提示词被转义', () {
      final config = ImageGenConfig(
        provider: ImageGenProvider.custom,
        customUrl: 'https://x.com/gen',
        customBody: '{"p":"{{prompt}}"}',
      );
      final call = CustomImageEngine(config)
          .buildCall(const ImageGenRequest(prompt: '带"引号"的描述'));
      final body = jsonDecode(call.body) as Map<String, dynamic>;
      expect(body['p'], '带"引号"的描述');
    });
  });

  group('ImageGenService', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('media_test_');
      await AppPaths.override(tempDir.path);
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('生成后写入 images/generated', () async {
      final png = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 42]);
      final client = MockClient((request) async => http.Response.bytes(
            utf8.encode(jsonEncode(<String, dynamic>{
              'data': <dynamic>[
                <String, dynamic>{'b64_json': base64Encode(png)},
              ],
            })),
            200,
          ));
      final config = ImageGenConfig(
        provider: ImageGenProvider.openai,
        apiKey: 'sk-x',
        baseUrl: 'https://api.example.com/v1',
        sendResponseFormat: true,
      );
      final service = ImageGenService(configResolver: () => config, client: client);
      final outcome = await service.generate(prompt: 'a cat');

      expect(outcome.ok, isTrue);
      expect(outcome.savedPath, isNotEmpty);
      expect(outcome.savedPath.contains('images'), isTrue);
      final file = File(outcome.savedPath);
      expect(await file.exists(), isTrue);
      expect(await file.readAsBytes(), png);
    });

    test('未配置时直接失败，不发请求', () async {
      final client = MockClient((request) async {
        fail('不应该发出请求');
      });
      final service = ImageGenService(configResolver: () => ImageGenConfig(), client: client);
      final outcome = await service.generate(prompt: 'a cat');
      expect(outcome.ok, isFalse);
      expect(outcome.error, contains('未配置'));
    });

    test('空提示词直接失败', () async {
      final config = ImageGenConfig(provider: ImageGenProvider.openai, apiKey: 'k');
      final service = ImageGenService(
        configResolver: () => config,
        client: MockClient((request) async => http.Response.bytes(<int>[], 200)),
      );
      final outcome = await service.generate(prompt: '   ');
      expect(outcome.ok, isFalse);
      expect(outcome.error, contains('提示词'));
    });
  });

  group('media_config', () {
    test('默认返回未配置', () {
      final settings = AppSettings();
      expect(ttsConfigFromSettings(settings).isConfigured, isFalse);
      expect(imageGenConfigFromSettings(settings).isConfigured, isFalse);
    });

    test('写入后能读回，并同步旧的扁平字段', () {
      final settings = AppSettings();
      setTtsConfig(
        settings,
        TtsConfig(provider: TtsProvider.openai, apiKey: 'k', voice: 'nova'),
      );
      setImageGenConfig(
        settings,
        ImageGenConfig(provider: ImageGenProvider.openai, apiKey: 'k'),
      );

      expect(ttsConfigFromSettings(settings).provider, TtsProvider.openai);
      expect(ttsConfigFromSettings(settings).voice, 'nova');
      expect(settings.ttsProvider, 'openai');
      expect(settings.ttsVoiceId, 'nova');
      expect(imageGenConfigFromSettings(settings).provider, ImageGenProvider.openai);
      expect(settings.imageGenProvider, 'openai');
    });

    test('配置随 settings JSON 一起持久化', () {
      final settings = AppSettings();
      setTtsConfig(settings, TtsConfig(provider: TtsProvider.openai, apiKey: 'secret'));
      final restored = AppSettings.fromJson(settings.toJson());
      expect(ttsConfigFromSettings(restored).apiKey, 'secret');
    });

    test('损坏的配置不会抛异常', () {
      final settings = AppSettings();
      settings.extensionSettings[kTtsConfigKey] = 'not a map';
      settings.extensionSettings[kImageGenConfigKey] = <String, dynamic>{'provider': 'x'};
      expect(ttsConfigFromSettings(settings).provider, TtsProvider.none);
      expect(imageGenConfigFromSettings(settings).provider, ImageGenProvider.none);
    });
  });
}
