import 'dart:async';

import 'package:http/http.dart' as http;

import '../audio_sink.dart';
import '../speech_service.dart';
import 'custom_tts_engine.dart';
import 'openai_tts_engine.dart';
import 'tts_types.dart';

/// 真正会「调用 TTS 模型」的语音服务。
///
/// 组成：`TtsEngine`（文本 → 音频字节）+ `AudioSink`（音频字节 → 声音）。
/// 两者都可替换，所以：
/// - 换 TTS 服务商：只动 `TtsConfig`
/// - 换播放实现：只动 `AudioSink`
///
/// 配置通过 `TtsConfig Function()` 每次调用时重新读取，
/// 因此用户在设置页改完立刻生效，不需要重建服务。
class ApiSpeechService implements SpeechSynthesisService {
  ApiSpeechService({
    required this.configResolver,
    AudioSink? sink,
    http.Client? client,
  })  : _sink = sink ?? AudioSinkFactory.create(),
        _client = client ?? http.Client() {
    _sinkSubscription = _sink.events.listen(_onSinkEvent);
  }

  /// 每次调用时重新读取配置，用户在设置页改完立刻生效。
  final TtsConfig Function() configResolver;
  final AudioSink _sink;
  final http.Client _client;

  final StreamController<SpeechEvent> _events = StreamController<SpeechEvent>.broadcast();
  StreamSubscription<AudioPlaybackEvent>? _sinkSubscription;

  bool _speaking = false;
  String? _currentCharacterId;
  String? _lastError;

  /// 最近一次失败原因（供设置页「测试」按钮显示）。
  String? get lastError => _lastError;

  /// 底层播放通道标识（便于排查「为什么没声音」）。
  String get sinkId => _sink.sinkId;

  TtsConfig get config => configResolver();

  @override
  bool get isAvailable => config.isConfigured;

  @override
  String get providerId => config.provider.id;

  @override
  bool get isSpeaking => _speaking;

  @override
  Stream<SpeechEvent> get events => _events.stream;

  @override
  Future<SpeechResult> speak(
    String text, {
    String? voiceId,
    String? characterId,
    String? emotion,
    double rate = 0,
    double pitch = 1.0,
    double volume = 1.0,
  }) async {
    final cfg = config;
    if (!cfg.isConfigured) {
      return const SpeechResult(ok: false, reason: 'no_tts_configured');
    }

    final spoken = cleanForSpeech(text, maxChars: cfg.maxChars);
    if (spoken.isEmpty) {
      return const SpeechResult(ok: false, reason: 'empty_text');
    }

    final engine = _engineFor(cfg);
    if (engine == null || !engine.isConfigured) {
      _lastError = 'TTS 引擎未配置完整';
      return SpeechResult.failure(_lastError!);
    }

    _currentCharacterId = characterId;
    try {
      final audio = await engine.synthesize(TtsRequest(
        text: spoken,
        voice: voiceId ?? cfg.voice,
        model: cfg.model,
        rate: rate <= 0 ? cfg.speed : rate,
        format: cfg.format,
        characterId: characterId,
        emotion: emotion,
      ));

      final played = await _sink.play(
        audio.bytes,
        mimeType: audio.mimeType,
        extension: audio.extension,
      );
      if (!played.ok) {
        _lastError = '播放失败：${played.reason}';
        return SpeechResult.failure(_lastError!);
      }

      _speaking = true;
      _lastError = null;
      _events.add(SpeechEvent(
        type: SpeechEventType.start,
        characterId: characterId,
        text: spoken,
        totalMs: played.totalMs,
      ));
      return SpeechResult.success(durationMs: played.totalMs);
    } on TtsException catch (e) {
      _lastError = e.message;
      _events.add(SpeechEvent(
        type: SpeechEventType.error,
        characterId: characterId,
        message: e.message,
      ));
      return SpeechResult.failure(e.message);
    } catch (e) {
      _lastError = e.toString();
      _events.add(SpeechEvent(
        type: SpeechEventType.error,
        characterId: characterId,
        message: _lastError!,
      ));
      return SpeechResult.failure(_lastError!);
    }
  }

  void _onSinkEvent(AudioPlaybackEvent event) {
    switch (event.type) {
      case AudioPlaybackEventType.start:
        _speaking = true;
        _events.add(SpeechEvent(
          type: SpeechEventType.start,
          characterId: _currentCharacterId,
          totalMs: event.totalMs,
        ));
        break;
      case AudioPlaybackEventType.progress:
        _events.add(SpeechEvent(
          type: SpeechEventType.progress,
          characterId: _currentCharacterId,
          positionMs: event.positionMs,
          totalMs: event.totalMs,
        ));
        break;
      case AudioPlaybackEventType.end:
        _speaking = false;
        _events.add(SpeechEvent(
          type: SpeechEventType.end,
          characterId: _currentCharacterId,
        ));
        break;
      case AudioPlaybackEventType.error:
        _speaking = false;
        _lastError = event.message;
        _events.add(SpeechEvent(
          type: SpeechEventType.error,
          characterId: _currentCharacterId,
          message: event.message,
        ));
        break;
    }
  }

  TtsEngine? _engineFor(TtsConfig cfg) {
    switch (cfg.provider) {
      case TtsProvider.openai:
        return OpenAiTtsEngine(cfg, client: _client);
      case TtsProvider.custom:
        return CustomTtsEngine(cfg, client: _client);
      case TtsProvider.none:
        return null;
    }
  }

  @override
  Future<void> stop() async {
    await _sink.stop();
    if (_speaking) {
      _speaking = false;
      _events.add(SpeechEvent(
        type: SpeechEventType.end,
        characterId: _currentCharacterId,
      ));
    }
  }

  /// 桌面端播放器不支持暂停，这里退化为停止。
  @override
  Future<void> pause() => stop();

  @override
  Future<void> resume() async {
    // 没有保存上次的音频，无法续播；由上层重新调用 speak。
  }

  @override
  Future<List<SpeechVoice>> listVoices() async {
    final cfg = config;
    if (cfg.provider == TtsProvider.openai) {
      return TtsConfig.openAiVoices
          .map((v) => SpeechVoice(id: v, name: v, language: 'multi'))
          .toList();
    }
    if (cfg.voice.trim().isNotEmpty) {
      return <SpeechVoice>[
        SpeechVoice(id: cfg.voice.trim(), name: cfg.voice.trim(), language: ''),
      ];
    }
    return const <SpeechVoice>[];
  }

  Future<void> dispose() async {
    await _sinkSubscription?.cancel();
    await _sink.dispose();
    await _events.close();
    _client.close();
  }
}

/// 把角色扮演文本清理成适合朗读的形式。
///
/// 处理顺序是有讲究的：
/// 1. 先去 `**粗体**`（保留里面的字），否则第 3 步会把粗体当动作描写整段删掉；
/// 2. 去代码块；
/// 3. 去 `*动作描写*`（念出来很怪）；
/// 4. 去掉残留的 markdown 记号；
/// 5. 折叠空白；
/// 6. 超长截断（一次性合成几万字既慢又容易超时）。
String cleanForSpeech(String raw, {int maxChars = 1200}) {
  var text = raw;
  // 注意：String.replaceAll 不解析 $1，必须用 replaceAllMapped
  text = text.replaceAllMapped(RegExp(r'\*\*([^*]+)\*\*'), (m) => m.group(1) ?? '');
  text = text.replaceAllMapped(RegExp(r'__([^_]+)__'), (m) => m.group(1) ?? '');
  text = text.replaceAll(RegExp(r'```[\s\S]*?```'), ' ');
  text = text.replaceAll(RegExp(r'\*[^*\n]{1,80}\*'), ' ');
  text = text.replaceAll(RegExp(r'[_~`>#*]'), '');
  text = text.replaceAll(RegExp(r'\s+'), ' ');
  text = text.trim();
  final limit = maxChars <= 0 ? 1200 : maxChars;
  if (text.length > limit) {
    // 尽量在句子边界截断，听起来不会断在半句话
    final window = text.substring(0, limit);
    final cut = <int>[
      window.lastIndexOf('。'),
      window.lastIndexOf('！'),
      window.lastIndexOf('？'),
      window.lastIndexOf('. '),
      window.lastIndexOf('! '),
      window.lastIndexOf('? '),
    ].reduce((a, b) => a > b ? a : b);
    text = cut > limit ~/ 2 ? window.substring(0, cut + 1) : '$window…';
  }
  return text;
}
