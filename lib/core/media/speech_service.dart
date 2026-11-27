import 'dart:async';

/// 语音输出（TTS）抽象。
///
/// 设计目标：现在先把接口定下来，未来接任何引擎都不影响上层调用。
///
/// 计划中的实现（见 docs/TASKBOOK.md 的 TODO）：
/// - `system`：各平台系统 TTS（Windows SAPI / Android TTS / Web SpeechSynthesis）
/// - `openai`：OpenAI /v1/audio/speech（返回音频字节）
/// - `elevenlabs`：ElevenLabs API
/// - `edge`：Edge TTS（免密钥，质量较好）
/// - `plugin`：由插件通过 `tts` 权限提供
///
/// 与角色绑定的约定：
/// - 每个角色可以有自己的 `voiceId`（音色）
/// - 可以按情绪标签切换音色/语速（`emotion` 参数）
abstract class SpeechSynthesisService {
  /// 当前是否可用。
  bool get isAvailable;

  /// 引擎标识。
  String get providerId;

  /// 是否正在朗读。
  bool get isSpeaking;

  /// 朗读一段文本。
  ///
  /// [voiceId] 为空时用默认音色；[emotion] 用于情绪化朗读（可能被忽略）。
  /// [rate] 为 0 表示「用配置里的语速」，非 0 时覆盖它。
  Future<SpeechResult> speak(
    String text, {
    String? voiceId,
    String? characterId,
    String? emotion,
    double rate = 0,
    double pitch = 1.0,
    double volume = 1.0,
  });

  /// 停止朗读。
  Future<void> stop();

  /// 暂停。
  Future<void> pause();

  /// 继续。
  Future<void> resume();

  /// 列出可用音色。
  Future<List<SpeechVoice>> listVoices();

  /// 朗读状态流（开始 / 结束 / 错误），供界面显示口型同步用。
  Stream<SpeechEvent> get events;
}

/// 一个音色。
class SpeechVoice {
  const SpeechVoice({
    required this.id,
    required this.name,
    this.language = '',
    this.gender = '',
  });

  final String id;
  final String name;
  final String language;
  final String gender;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'language': language,
        'gender': gender,
      };
}

/// 朗读结果。
class SpeechResult {
  const SpeechResult({required this.ok, this.reason = '', this.durationMs = 0});

  final bool ok;
  final String reason;
  final int durationMs;

  static const SpeechResult unsupported = SpeechResult(ok: false, reason: 'unsupported');

  factory SpeechResult.failure(String reason) => SpeechResult(ok: false, reason: reason);

  factory SpeechResult.success({int durationMs = 0}) =>
      SpeechResult(ok: true, durationMs: durationMs);
}

/// 朗读事件类型。
enum SpeechEventType {
  /// 开始朗读（可用于启动口型动画）。
  start,

  /// 朗读进度（用于口型同步，携带当前时间点）。
  progress,

  /// 一段结束。
  end,

  /// 出错。
  error,
}

/// 朗读事件。
class SpeechEvent {
  const SpeechEvent({
    required this.type,
    this.characterId,
    this.text = '',
    this.positionMs = 0,
    this.totalMs = 0,
    this.message = '',
  });

  final SpeechEventType type;
  final String? characterId;
  final String text;
  final int positionMs;
  final int totalMs;
  final String message;
}

/// 一个不做事也不报错的空实现，用于未配置 TTS 时占位。
///
/// 好处：上层代码永远不需要判空，只是 `speak` 返回 `ok: false`。
class NullSpeechService implements SpeechSynthesisService {
  const NullSpeechService();

  @override
  bool get isAvailable => false;

  @override
  String get providerId => 'none';

  @override
  bool get isSpeaking => false;

  @override
  Future<SpeechResult> speak(
    String text, {
    String? voiceId,
    String? characterId,
    String? emotion,
    double rate = 0,
    double pitch = 1.0,
    double volume = 1.0,
  }) async =>
      const SpeechResult(ok: false, reason: 'no_tts_configured');

  @override
  Future<void> stop() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<List<SpeechVoice>> listVoices() async => const <SpeechVoice>[];

  @override
  Stream<SpeechEvent> get events => const Stream<SpeechEvent>.empty();
}

/// 全局语音服务注册表。
///
/// 与 `SpriteRendererRegistry` 同一套模式：`main.dart` 在启动时注册真实实现，
/// 界面与插件只读 [service]，不需要层层传参。
///
/// 默认是 [NullSpeechService]，所以任何调用方都不必判空——
/// 未配置时 `speak()` 返回 `ok: false, reason: 'no_tts_configured'`。
class SpeechServiceRegistry {
  SpeechServiceRegistry._();

  static final SpeechServiceRegistry instance = SpeechServiceRegistry._();

  SpeechSynthesisService _service = const NullSpeechService();

  SpeechSynthesisService get service => _service;

  bool get isAvailable => _service.isAvailable;

  /// 注册真实实现（`main.dart` 调用）。
  void register(SpeechSynthesisService service) {
    _service = service;
  }
}

/// 语音输入（STT）抽象，与 [SpeechSynthesisService] 对称。
///
/// 当前未实现，只留接口，避免以后改动面扩大。
abstract class SpeechRecognitionService {
  bool get isAvailable;
  Future<SpeechTranscript> listen({String? language, Duration? timeout});
  Future<void> stop();
}

/// 识别结果。
class SpeechTranscript {
  const SpeechTranscript({required this.text, this.confidence = 0, this.isFinal = true});

  final String text;
  final double confidence;
  final bool isFinal;
}
