import 'dart:typed_data';

/// 播放事件类型。
enum AudioPlaybackEventType { start, progress, end, error }

/// 播放事件。
///
/// [positionMs] / [totalMs] 用于口型同步：Web 端靠 `timeupdate` 能拿到
/// 真实进度；桌面端只能拿到总时长，进度按时间线性估算。
class AudioPlaybackEvent {
  const AudioPlaybackEvent({
    required this.type,
    this.positionMs = 0,
    this.totalMs = 0,
    this.message = '',
  });

  final AudioPlaybackEventType type;
  final int positionMs;
  final int totalMs;
  final String message;
}

/// 播放结果。
class AudioPlaybackResult {
  const AudioPlaybackResult({required this.ok, this.reason = '', this.totalMs = 0});

  final bool ok;
  final String reason;
  final int totalMs;

  factory AudioPlaybackResult.success({int totalMs = 0}) =>
      AudioPlaybackResult(ok: true, totalMs: totalMs);

  factory AudioPlaybackResult.failure(String reason) =>
      AudioPlaybackResult(ok: false, reason: reason);
}

/// 音频播放通道。
///
/// 为什么单独抽一层：TTS 引擎产出的是字节，怎么发声在三个平台完全不同
/// （Web 有 HTMLAudioElement，Windows 没有内置播放器）。
/// 把播放隔离出来后，换引擎/换播放器互不影响。
abstract class AudioSink {
  /// 当前平台是否真的能播放。
  bool get supportsPlayback;

  /// 通道标识（写进日志与错误信息）。
  String get sinkId;

  /// 播放一段音频。会先停掉上一段。
  Future<AudioPlaybackResult> play(
    Uint8List bytes, {
    required String mimeType,
    String extension = 'mp3',
  });

  /// 停止播放。
  Future<void> stop();

  /// 播放状态流。
  Stream<AudioPlaybackEvent> get events;

  /// 释放资源。
  Future<void> dispose();
}

/// 什么都不做的播放通道（未配置 / 平台不支持时占位）。
class NullAudioSink implements AudioSink {
  const NullAudioSink();

  @override
  bool get supportsPlayback => false;

  @override
  String get sinkId => 'none';

  @override
  Future<AudioPlaybackResult> play(
    Uint8List bytes, {
    required String mimeType,
    String extension = 'mp3',
  }) async =>
      AudioPlaybackResult.failure('no_audio_sink');

  @override
  Future<void> stop() async {}

  @override
  Stream<AudioPlaybackEvent> get events => const Stream<AudioPlaybackEvent>.empty();

  @override
  Future<void> dispose() async {}
}
