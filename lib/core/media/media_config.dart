import '../models/settings.dart';
import '../search/search_service.dart';
import 'imagegen/image_gen_types.dart';
import 'tts/tts_types.dart';

/// 媒体能力配置在 [AppSettings.extensionSettings] 里的键。
///
/// 为什么用 `extensionSettings` 而不是给 AppSettings 加十几个字段：
/// TTS / 生图的配置项多且会继续长（每个服务商都有自己的参数），
/// 塞进全局设置会让那个类变成杂物间。放进字典后，
/// 新增字段不需要改 AppSettings 的序列化代码。
const String kTtsConfigKey = 'ttsConfig';
const String kImageGenConfigKey = 'imageGenConfig';
const String kSearchConfigKey = 'searchConfig';

/// 从设置里读出 TTS 配置（没有则返回默认值）。
TtsConfig ttsConfigFromSettings(AppSettings settings) {
  final raw = settings.extensionSettings[kTtsConfigKey];
  if (raw is Map) {
    try {
      final config = TtsConfig.fromJson(Map<String, dynamic>.from(raw));
      // `ttsEnabled` 是总开关，与配置里的 autoSpeak 分开：
      // 关了总开关但保留配置，用户下次打开时不用重填。
      return config;
    } catch (_) {
      return TtsConfig();
    }
  }
  // 兼容旧版本：只有 provider 字符串，没有完整配置。
  final legacyProvider = settings.ttsProvider;
  if (legacyProvider == 'openai') {
    return TtsConfig(provider: TtsProvider.openai, voice: settings.ttsVoiceId);
  }
  return TtsConfig(voice: settings.ttsVoiceId.isEmpty ? 'alloy' : settings.ttsVoiceId);
}

/// 写回 TTS 配置。
void setTtsConfig(AppSettings settings, TtsConfig config) {
  settings.extensionSettings[kTtsConfigKey] = config.toJson();
  // 同步旧的扁平字段，避免老代码读到不一致的值
  settings.ttsProvider = config.provider.id;
  if (config.voice.isNotEmpty) settings.ttsVoiceId = config.voice;
}

/// 从设置里读出图像生成配置。
ImageGenConfig imageGenConfigFromSettings(AppSettings settings) {
  final raw = settings.extensionSettings[kImageGenConfigKey];
  if (raw is Map) {
    try {
      return ImageGenConfig.fromJson(Map<String, dynamic>.from(raw));
    } catch (_) {
      return ImageGenConfig();
    }
  }
  return ImageGenConfig();
}

/// 写回图像生成配置。
void setImageGenConfig(AppSettings settings, ImageGenConfig config) {
  settings.extensionSettings[kImageGenConfigKey] = config.toJson();
  settings.imageGenProvider = config.provider.id;
}

/// 从设置里读出联网搜索配置。
SearchConfig searchConfigFromSettings(AppSettings settings) {
  final raw = settings.extensionSettings[kSearchConfigKey];
  if (raw is Map) {
    try {
      return SearchConfig.fromJson(Map<String, dynamic>.from(raw));
    } catch (_) {
      return SearchConfig();
    }
  }
  return SearchConfig();
}

/// 写回联网搜索配置。
void setSearchConfig(AppSettings settings, SearchConfig config) {
  settings.extensionSettings[kSearchConfigKey] = config.toJson();
}
