import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/api/backend_adapter.dart';
import 'package:soulforge/core/api/claude_adapter.dart';
import 'package:soulforge/core/api/gemini_adapter.dart';
import 'package:soulforge/core/api/ollama_adapter.dart';
import 'package:soulforge/core/api/openai_adapter.dart';
import 'package:soulforge/core/documents/document_extractor.dart';
import 'package:soulforge/core/media/sticker/sticker_service.dart';
import 'package:soulforge/core/models/attachment.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/chat.dart';
import 'package:soulforge/core/models/preset.dart';
import 'package:soulforge/core/models/settings.dart';
import 'package:soulforge/core/models/world_info.dart';
import 'package:soulforge/core/prompt/prompt_builder.dart';
import 'package:soulforge/core/prompt/prompt_image.dart';
import 'package:soulforge/state/chat_runtime.dart';

import 'helpers/repo_factory.dart';

/// 1×1 的 PNG（够用就行，适配器只看 base64 字符串）。
final Uint8List _pngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

PromptImage _image() => PromptImage.fromBytes(_pngBytes)!;

ConnectionProfile _connection(ApiBackend backend) => ConnectionProfile(
      id: 'conn1',
      name: 'test',
      backend: backend,
      apiKey: 'k',
      model: 'm',
    );

GenerationRequest _request(
  ApiBackend backend,
  List<BuiltPromptMessage> messages,
) =>
    GenerationRequest(
      messages: messages,
      connection: _connection(backend),
      stream: false,
    );

void main() {
  group('PromptImage', () {
    test('按文件头猜 MIME', () {
      expect(PromptImage.sniffMime(_pngBytes), 'image/png');
      expect(
        PromptImage.sniffMime(Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0])),
        'image/jpeg',
      );
      expect(
        PromptImage.sniffMime(Uint8List.fromList(<int>[
          0x47, 0x49, 0x46, 0x38, 0x39, 0x61,
        ])),
        'image/gif',
      );
    });

    test('dataUrl 带前缀，base64Data 不带', () {
      final img = _image();
      expect(img.dataUrl, startsWith('data:image/png;base64,'));
      expect(img.base64Data, isNot(contains('data:')));
    });

    test('空字节返回 null', () {
      expect(PromptImage.fromBytes(Uint8List(0)), isNull);
    });
  });

  group('OpenAI 适配器多模态', () {
    test('没有图片时 content 仍是字符串', () {
      final body = const OpenAiAdapter().buildBody(_request(
        ApiBackend.openai,
        <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'user', content: '你好'),
        ],
      ));
      final messages = body['messages'] as List;
      expect(messages.first['content'], '你好');
    });

    test('有图片时 content 变成内容块数组', () {
      final body = const OpenAiAdapter().buildBody(_request(
        ApiBackend.openai,
        <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'user', content: '这是什么', images: <PromptImage>[_image()]),
        ],
      ));
      final content = (body['messages'] as List).first['content'] as List;
      expect(content.length, 2);
      expect(content[0]['type'], 'text');
      expect(content[1]['type'], 'image_url');
      expect(
        (content[1]['image_url'] as Map)['url'],
        startsWith('data:image/png;base64,'),
      );
    });

    test('只有图片、没有文字时不会塞空 text 块', () {
      final body = const OpenAiAdapter().buildBody(_request(
        ApiBackend.openai,
        <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'user', content: '', images: <PromptImage>[_image()]),
        ],
      ));
      final content = (body['messages'] as List).first['content'] as List;
      expect(content.length, 1);
      expect(content.first['type'], 'image_url');
    });
  });

  group('Claude 适配器多模态', () {
    test('图片走 base64 source 块', () {
      final body = const ClaudeAdapter().buildBody(_request(
        ApiBackend.claude,
        <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'user', content: '看图', images: <PromptImage>[_image()]),
        ],
      ));
      final content = (body['messages'] as List).first['content'] as List;
      expect(content.first['type'], 'image');
      final source = content.first['source'] as Map;
      expect(source['type'], 'base64');
      expect(source['media_type'], 'image/png');
      expect(source['data'], isNot(contains('data:')));
      expect(content.last['type'], 'text');
    });

    test('纯文本消息仍是字符串（兼容第三方网关）', () {
      final body = const ClaudeAdapter().buildBody(_request(
        ApiBackend.claude,
        <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'user', content: '你好'),
          BuiltPromptMessage(role: 'user', content: '还在吗'),
        ],
      ));
      final messages = body['messages'] as List;
      expect(messages.length, 1);
      expect(messages.first['content'], '你好\n\n还在吗');
    });

    test('相邻同角色消息里有图时合并成块数组，不会出现 [Instance of]', () {
      final body = const ClaudeAdapter().buildBody(_request(
        ApiBackend.claude,
        <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'user', content: '第一句'),
          BuiltPromptMessage(role: 'user', content: '', images: <PromptImage>[_image()]),
        ],
      ));
      final messages = body['messages'] as List;
      expect(messages.length, 1);
      final content = messages.first['content'] as List;
      expect(content.any((b) => b['type'] == 'image'), isTrue);
      expect(jsonEncode(content), isNot(contains('Instance of')));
    });
  });

  group('Gemini 适配器多模态', () {
    test('图片走 inline_data', () {
      final body = const GeminiAdapter().buildBody(_request(
        ApiBackend.gemini,
        <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'user', content: '看图', images: <PromptImage>[_image()]),
        ],
      ));
      final parts = ((body['contents'] as List).first['parts']) as List;
      expect(parts.first.containsKey('inline_data'), isTrue);
      final data = parts.first['inline_data'] as Map;
      expect(data['mime_type'], 'image/png');
      expect(parts.last['text'], '看图');
    });
  });

  group('Ollama 适配器多模态', () {
    test('images 是裸 base64 数组', () {
      final body = const OllamaAdapter().buildBody(_request(
        ApiBackend.ollama,
        <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'user', content: '看图', images: <PromptImage>[_image()]),
        ],
      ));
      final message = (body['messages'] as List).first;
      expect(message['content'], '看图');
      final images = message['images'] as List;
      expect(images.length, 1);
      expect(images.first, isNot(contains('data:')));
    });

    test('没有图片时不写 images 字段', () {
      final body = const OllamaAdapter().buildBody(_request(
        ApiBackend.ollama,
        <BuiltPromptMessage>[
          BuiltPromptMessage(role: 'user', content: '你好'),
        ],
      ));
      expect((body['messages'] as List).first.containsKey('images'), isFalse);
    });
  });

  group('PromptBuilder 图片挂载', () {
    final character = CharacterCard(id: 'c1', name: '亚瑟', description: '骑士');
    final preset = Preset(id: 'p1', name: '默认');

    BuiltPrompt build(ChatSession chat, Map<String, List<PromptImage>> images) {
      return PromptBuilder().build(
        character: character,
        preset: preset,
        chat: chat,
        persona: null,
        worldBooks: const <WorldInfoBook>[],
        userName: '我',
        visionImages: images,
      );
    }

    test('只有图片没有文字的消息不会被丢掉', () {      final chat = ChatSession(
        id: 'chat1',
        characterId: 'c1',
        characterName: '亚瑟',
        messages: <ChatMessage>[
          ChatMessage(id: 'm1', role: MessageRole.user, content: '', extra: <String, dynamic>{
            'attachments': <Map<String, dynamic>>[
              const ChatAttachment(
                kind: AttachmentKind.image,
                name: 'a.png',
                path: 'attachments/a.png',
              ).toJson(),
            ],
          }),
        ],
      );
      final built = build(chat, <String, List<PromptImage>>{
        'm1': <PromptImage>[_image()],
      });
      final msg = built.messages.firstWhere((m) => m.source == '用户消息');
      expect(msg.images.length, 1);
      // 给纯文本后端留一句人话，否则它收到一条空消息
      expect(msg.content, contains('发送了一张图片'));
    });

    test('图片按固定估值计入 token 预算', () {
      final chat = ChatSession(
        id: 'chat1',
        characterId: 'c1',
        characterName: '亚瑟',
        messages: <ChatMessage>[
          ChatMessage(id: 'm1', role: MessageRole.user, content: '看图'),
        ],
      );
      final without = build(chat, const <String, List<PromptImage>>{});
      final withImage = build(chat, <String, List<PromptImage>>{
        'm1': <PromptImage>[_image()],
      });
      expect(withImage.totalTokens, greaterThan(without.totalTokens));
      expect(withImage.totalTokens - without.totalTokens,
          greaterThanOrEqualTo(PromptImage.tokenEstimate));
    });

    test('纯表情消息在提示词里变成「发了一个表情」', () {
      final chat = ChatSession(
        id: 'chat1',
        characterId: 'c1',
        characterName: '亚瑟',
        messages: <ChatMessage>[
          ChatMessage(
            id: 'm1',
            role: MessageRole.user,
            content: '',
            extra: <String, dynamic>{
              'attachments': <Map<String, dynamic>>[
                const ChatAttachment(
                  kind: AttachmentKind.sticker,
                  name: '表情',
                  path: 'images/stickers/x.png',
                ).toJson(),
              ],
            },
          ),
        ],
      );
      final built = build(chat, const <String, List<PromptImage>>{});
      final msg = built.messages.firstWhere((m) => m.source == '用户消息');
      // 表情不参与视觉输入，但角色得知道「对方发了个表情」
      expect(msg.content, contains('发了一个表情'));
      expect(msg.images, isEmpty);
    });
  });

  group('ChatAttachment 序列化', () {
    test('往返不丢字段', () {
      const a = ChatAttachment(
        kind: AttachmentKind.document,
        name: '笔记.txt',
        size: 2048,
        text: '正文',
      );
      final back = ChatAttachment.fromJson(a.toJson());
      expect(back.kind, AttachmentKind.document);
      expect(back.name, '笔记.txt');
      expect(back.size, 2048);
      expect(back.text, '正文');
      expect(back.sizeLabel, '2.0 KB');
    });

    test('脏数据返回空列表而不是抛异常', () {
      expect(ChatAttachment.listFrom(null), isEmpty);
      expect(ChatAttachment.listFrom('nonsense'), isEmpty);
      expect(ChatAttachment.listFrom(<dynamic>[1, 'x']), isEmpty);
    });

    test('未知 kind 回落成 document', () {
      final a = ChatAttachment.fromJson(<String, dynamic>{'kind': '???', 'name': 'x'});
      expect(a.kind, AttachmentKind.document);
    });
  });

  group('DocumentExtractor', () {
    test('txt 直接解码', () async {
      final result = await DocumentExtractor.extract(
        'note.txt',
        Uint8List.fromList(utf8.encode('第一行\n第二行')),
      );
      expect(result.ok, isTrue);
      expect(result.text, contains('第二行'));
    });

    test('超长文档截断并标记', () async {
      final long = 'a' * (DocumentExtractor.maxChars + 500);
      final result = await DocumentExtractor.extract(
        'long.md',
        Uint8List.fromList(utf8.encode(long)),
      );
      expect(result.ok, isTrue);
      expect(result.truncated, isTrue);
      expect(result.text.length, lessThan(long.length));
    });

    test('docx 抽正文并保留段落换行', () async {
      final xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
<w:body>
<w:p><w:r><w:t>第一段</w:t></w:r></w:p>
<w:p><w:r><w:t>第二段</w:t></w:r></w:p>
</w:body>
</w:document>''';
      final xmlBytes = utf8.encode(xml);
      // 长度必须用字节数：中文一个字 3 字节，传字符数会让 archive
      // 以为数据超长而拒绝解压。
      final archive = Archive()
        ..addFile(ArchiveFile('word/document.xml', xmlBytes.length, xmlBytes));
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));

      final result = await DocumentExtractor.extract('doc.docx', bytes);
      expect(result.ok, isTrue);
      expect(result.text, contains('第一段'));
      expect(result.text, contains('\n'));
    });

    test('pdf 明确说不支持，而不是吐乱码', () async {
      final result = await DocumentExtractor.extract(
        'a.pdf',
        Uint8List.fromList(<int>[0x25, 0x50, 0x44, 0x46]),
      );
      expect(result.ok, isFalse);
      expect(result.error, contains('PDF'));
    });

    test('GBK 文本给出可操作的提示', () async {
      // 「中文」的 GBK 编码
      final gbk = Uint8List.fromList(<int>[0xD6, 0xD0, 0xCE, 0xC4]);
      final result = await DocumentExtractor.extract('gbk.txt', gbk);
      expect(result.ok, isFalse);
      expect(result.error, contains('UTF-8'));
    });

    test('空文件 / 不认识的扩展名', () async {
      expect((await DocumentExtractor.extract('a.txt', Uint8List(0))).ok, isFalse);
      final weird = await DocumentExtractor.extract(
        'a.bin',
        Uint8List.fromList(<int>[1, 2, 3]),
      );
      expect(weird.ok, isFalse);
      expect(DocumentExtractor.isSupported('a.docx'), isTrue);
      expect(DocumentExtractor.isSupported('a.exe'), isFalse);
    });
  });

  group('文档附件进提示词', () {    test('正文包在 [文档附件] 里，模型能分清是资料不是台词', () {
      final chat = ChatSession(
        id: 'chat1',
        characterId: 'c1',
        characterName: '亚瑟',
        messages: <ChatMessage>[
          ChatMessage(
            id: 'm1',
            role: MessageRole.user,
            content: '看看这个',
            extra: <String, dynamic>{
              'attachments': <Map<String, dynamic>>[
                const ChatAttachment(
                  kind: AttachmentKind.document,
                  name: '设定.txt',
                  text: '王国有七个骑士。',
                ).toJson(),
              ],
            },
          ),
        ],
      );
      final built = PromptBuilder().build(
        character: CharacterCard(id: 'c1', name: '亚瑟'),
        preset: Preset(id: 'p1', name: '默认'),
        chat: chat,
        persona: null,
        worldBooks: const <WorldInfoBook>[],
        userName: '我',
      );
      final msg = built.messages.firstWhere((m) => m.source == '用户消息');
      expect(msg.content, contains('[文档附件：设定.txt]'));
      expect(msg.content, contains('王国有七个骑士。'));
      expect(msg.content, contains('[文档结束]'));
    });
  });

  group('连接是否支持视觉', () {
    test('claude / gemini 默认开启，openai / ollama 默认关闭', () {
      expect(_connection(ApiBackend.claude).supportsVision, isTrue);
      expect(_connection(ApiBackend.gemini).supportsVision, isTrue);
      expect(_connection(ApiBackend.openai).supportsVision, isFalse);
      expect(_connection(ApiBackend.ollama).supportsVision, isFalse);
    });

    test('显式关掉时不会被默认值覆盖', () {
      final c = ConnectionProfile(
        id: 'x',
        name: 'x',
        backend: ApiBackend.claude,
        supportsVision: false,
      );
      expect(c.supportsVision, isFalse);
      expect(c.copyWith(supportsVision: true).supportsVision, isTrue);
    });

    test('JSON 往返保留开关', () {
      final c = ConnectionProfile(id: 'x', name: 'x', supportsVision: true);
      final back = ConnectionProfile.fromJson(c.toJson());
      expect(back.supportsVision, isTrue);
    });
  });

  group('ChatRuntime 附件落盘', () {
    test('图片写进 attachments 目录，extra 里只存路径', () async {
      final dir = await Directory.systemTemp.createTemp('soulforge_attach_rt_');
      try {
        final appState = await buildAppState(dir.path);
        await appState.addCharacter(CharacterCard(
          id: 'c1',
          name: '亚瑟',
          firstMessage: '你好',
        ));
        final chat = await appState.createChat(appState.characterList.first);
        final runtime = ChatRuntime(appState: appState, chat: chat);

        await runtime.sendMessage(
          '看图',
          triggerGeneration: false,
          attachments: <AttachmentDraft>[
            AttachmentDraft(
              kind: AttachmentKind.image,
              name: 'a.png',
              bytes: _pngBytes,
              mimeType: 'image/png',
              size: _pngBytes.length,
            ),
            const AttachmentDraft(
              kind: AttachmentKind.document,
              name: '设定.txt',
              text: '王国有七个骑士。',
              size: 64,
            ),
          ],
        );

        final msg = chat.messages.last;
        final atts = ChatAttachment.listFrom(msg.extra['attachments']);
        expect(atts.length, 2);

        final image = atts.firstWhere((a) => a.isImage);
        // 图片必须在盘上：生成时要读回来塞进提示词
        expect(await appState.paths.store.exists(image.path), isTrue);
        expect(image.path, contains('attachments/'));

        final doc = atts.firstWhere((a) => a.isDocument);
        // 文档只存正文，不落原始字节
        expect(doc.text, contains('七个骑士'));
        expect(doc.path, isEmpty);
      } finally {
        try {
          if (dir.existsSync()) await dir.delete(recursive: true);
        } catch (_) {}
      }
    });

    test('文档附件也会进提示词', () async {
      final dir = await Directory.systemTemp.createTemp('soulforge_attach_rt2_');
      try {
        final appState = await buildAppState(dir.path);
        await appState.addCharacter(CharacterCard(id: 'c1', name: '亚瑟'));
        final chat = await appState.createChat(appState.characterList.first);
        final runtime = ChatRuntime(appState: appState, chat: chat);
        await runtime.sendMessage(
          '看看这个',
          triggerGeneration: false,
          attachments: const <AttachmentDraft>[
            AttachmentDraft(
              kind: AttachmentKind.document,
              name: '设定.txt',
              text: '王国有七个骑士。',
            ),
          ],
        );
        final built = PromptBuilder().build(
          character: CharacterCard(id: 'c1', name: '亚瑟'),
          preset: Preset(id: 'p1', name: '默认'),
          chat: chat,
          persona: null,
          worldBooks: const <WorldInfoBook>[],
          userName: '我',
        );
        final last = built.messages.lastWhere((m) => m.role == 'user');
        expect(last.content, contains('七个骑士'));
      } finally {
        try {
          if (dir.existsSync()) await dir.delete(recursive: true);
        } catch (_) {}
      }
    });
  });

  group('StickerService', () {
    test('提示词带上角色名、表情，并要求不要写字', () {
      final prompt = StickerService.buildPrompt(
        characterName: '灰烬女王',
        emotion: '生气',
      );
      expect(prompt, contains('灰烬女王'));
      expect(prompt, contains('生气'));
      // 生图模型写中文必然是乱码，配文必须由本地画上去
      expect(prompt, contains('没有文字'));
      expect(prompt, contains('贴纸'));
    });

    test('有外貌描述时拼进提示词', () {
      final prompt = StickerService.buildPrompt(
        characterName: '亚瑟',
        emotion: '开心',
        appearance: '银色短发',
      );
      expect(prompt, contains('银色短发'));
    });

    test('没配生图引擎时给一句人话，而不是抛异常', () async {
      final result = await StickerService().generate(
        characterName: '亚瑟',
        emotion: '开心',
      );
      if (!result.ok) {
        expect(result.error, contains('生图'));
      }
    });
  });
}
