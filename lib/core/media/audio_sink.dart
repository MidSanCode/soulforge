export 'audio_sink_types.dart';

import 'audio_sink_io.dart' if (dart.library.js_interop) 'audio_sink_web.dart' as impl;
import 'audio_sink_types.dart';

/// 平台无关的播放通道工厂（条件导入门面）。
///
/// 与 `store_factory.dart` 同一套思路：`dart:io` 与 `package:web`
/// 不能同时进编译图，所以用条件导入在编译期二选一。
class AudioSinkFactory {
  AudioSinkFactory._();

  /// 创建当前平台的播放通道。
  static AudioSink create() => impl.createAudioSink();
}
