import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'audio_sink_types.dart';

/// Web 端播放通道：用 `HTMLAudioElement` 播 blob。
///
/// 这是三个平台里唯一能拿到**真实播放进度**的实现
/// （`timeupdate` 事件 → 口型同步可以做到逐帧跟随）。
///
/// 已知限制：
/// - 浏览器的自动播放策略可能拦截无用户手势的播放。因为朗读通常是
///   「用户发完消息后」触发，一般不会被拦；被拦时会在事件流里报错。
/// - 大段音频以 blob 驻留内存，不做缓存。
class WebAudioSink implements AudioSink {
  web.HTMLAudioElement? _audio;
  String? _objectUrl;
  final StreamController<AudioPlaybackEvent> _events =
      StreamController<AudioPlaybackEvent>.broadcast();

  @override
  bool get supportsPlayback => true;

  @override
  String get sinkId => 'web-htmlaudio';

  @override
  Stream<AudioPlaybackEvent> get events => _events.stream;

  void _emit(AudioPlaybackEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  @override
  Future<AudioPlaybackResult> play(
    Uint8List bytes, {
    required String mimeType,
    String extension = 'mp3',
  }) async {
    await stop();
    if (bytes.isEmpty) return AudioPlaybackResult.failure('empty_audio');
    try {
      final blob = web.Blob(
        <JSAny>[bytes.toJS].toJS,
        web.BlobPropertyBag(type: mimeType.isEmpty ? 'audio/mpeg' : mimeType),
      );
      final url = web.URL.createObjectURL(blob);
      _objectUrl = url;

      final audio = web.document.createElement('audio') as web.HTMLAudioElement;
      audio.src = url;
      _audio = audio;

      audio.onended = ((web.Event _) {
        _emit(const AudioPlaybackEvent(type: AudioPlaybackEventType.end));
      }).toJS;

      audio.ontimeupdate = ((web.Event _) {
        final total = audio.duration;
        _emit(AudioPlaybackEvent(
          type: AudioPlaybackEventType.progress,
          positionMs: (audio.currentTime * 1000).round(),
          totalMs: total.isFinite ? (total * 1000).round() : 0,
        ));
      }).toJS;

      audio.onerror = ((web.Event _) {
        _emit(const AudioPlaybackEvent(
          type: AudioPlaybackEventType.error,
          message: '音频解码或播放失败',
        ));
      }).toJS;

      audio.play().toDart.then(
        (_) {},
        onError: (Object e) {
          _emit(AudioPlaybackEvent(
            type: AudioPlaybackEventType.error,
            message: '浏览器阻止了播放：$e',
          ));
        },
      );

      _emit(const AudioPlaybackEvent(type: AudioPlaybackEventType.start));
      return AudioPlaybackResult.success();
    } catch (e) {
      _emit(AudioPlaybackEvent(type: AudioPlaybackEventType.error, message: e.toString()));
      return AudioPlaybackResult.failure(e.toString());
    }
  }

  @override
  Future<void> stop() async {
    final audio = _audio;
    _audio = null;
    if (audio != null) {
      try {
        audio.pause();
        audio.src = '';
      } catch (_) {}
    }
    final url = _objectUrl;
    _objectUrl = null;
    if (url != null) {
      try {
        web.URL.revokeObjectURL(url);
      } catch (_) {}
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _events.close();
  }
}

/// 工厂（条件导入时由门面调用）。
AudioSink createAudioSink() => WebAudioSink();
