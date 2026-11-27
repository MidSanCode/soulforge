import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../io/app_paths.dart';
import 'custom_image_engine.dart';
import 'image_gen_types.dart';
import 'openai_image_engine.dart';

/// 生图编排结果。
class ImageGenOutcome {
  ImageGenOutcome({
    required this.ok,
    this.image,
    this.savedPath = '',
    this.prompt = '',
    this.error = '',
  });

  final bool ok;
  final GeneratedImage? image;

  /// 落盘后的路径（Web 端是存储键）。空串表示没有落盘。
  final String savedPath;
  final String prompt;
  final String error;

  factory ImageGenOutcome.failure(String error) =>
      ImageGenOutcome(ok: false, error: error);
}

/// 生图服务：调用引擎 → 落盘 → 返回结果。
///
/// 为什么要把「落盘」放在服务里而不是界面里：
/// 插件、斜杠命令、聊天界面都会生图，落盘逻辑必须只有一份，
/// 否则迟早出现「界面存的图插件读不到」。
class ImageGenService {
  ImageGenService({
    required this.configResolver,
    http.Client? client,
  }) : _client = client ?? http.Client();

  /// 每次调用时重新读取配置。
  final ImageGenConfig Function() configResolver;
  final http.Client _client;

  ImageGenConfig get config => configResolver();

  bool get isAvailable => config.isConfigured;

  /// 生成图片并（按配置）保存到数据目录。
  Future<ImageGenOutcome> generate({
    required String prompt,
    String negativePrompt = '',
    String size = '',
    int count = 1,
    int? seed,
    String? characterId,
    bool forceSave = false,
  }) async {
    final cfg = config;
    if (!cfg.isConfigured) {
      return ImageGenOutcome.failure('未配置生图引擎（设置 → 图像生成）');
    }
    final trimmed = prompt.trim();
    if (trimmed.isEmpty) {
      return ImageGenOutcome.failure('提示词为空');
    }

    final engine = _engineFor(cfg);
    if (engine == null || !engine.isConfigured) {
      return ImageGenOutcome.failure('生图引擎配置不完整');
    }

    try {
      final image = await engine.generate(ImageGenRequest(
        prompt: trimmed,
        negativePrompt: negativePrompt,
        size: size,
        count: count,
        seed: seed,
        characterId: characterId,
      ));

      var savedPath = '';
      if (cfg.saveToDisk || forceSave) {
        savedPath = await _save(image);
      }
      return ImageGenOutcome(
        ok: true,
        image: image,
        savedPath: savedPath,
        prompt: trimmed,
      );
    } on ImageGenException catch (e) {
      return ImageGenOutcome.failure(e.message);
    } catch (e) {
      return ImageGenOutcome.failure(e.toString());
    }
  }

  Future<String> _save(GeneratedImage image) async {
    final paths = AppPaths.current;
    if (paths == null) return '';
    final id = 'img_${DateTime.now().millisecondsSinceEpoch}';
    final path = paths.generatedImagePath(id, image.extension);
    await JsonStore.writeBytes(path, image.bytes);
    return path;
  }

  /// 读取已保存的图片（界面渲染用）。
  Future<Uint8List?> readImage(String path) => JsonStore.readBytes(path);

  ImageGenEngine? _engineFor(ImageGenConfig cfg) {
    switch (cfg.provider) {
      case ImageGenProvider.openai:
        return OpenAiImageEngine(cfg, client: _client);
      case ImageGenProvider.custom:
        return CustomImageEngine(cfg, client: _client);
      case ImageGenProvider.none:
        return null;
    }
  }

  void dispose() {
    _client.close();
  }
}

/// 全局生图服务注册表。
///
/// 与 `SpeechServiceRegistry` 对称：`main.dart` 启动时注册，
/// 聊天界面、插件、斜杠命令共用同一个实例（共享 http 连接池与配置）。
class ImageGenRegistry {
  ImageGenRegistry._();

  static final ImageGenRegistry instance = ImageGenRegistry._();

  ImageGenService? _service;

  ImageGenService? get service => _service;

  bool get isAvailable => _service?.isAvailable ?? false;

  void register(ImageGenService service) {
    _service = service;
  }
}
