import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'audio_sink_types.dart';

/// 桌面端播放通道。
///
/// 现实约束：Flutter 桌面端没有内置的音频播放 API，而引入
/// `just_audio` 之类的包需要额外的原生实现（Windows 端还需要一个
/// 单独维护的平台实现）。为了不把「加个 TTS」变成「加一条原生编译链」，
/// 这里用系统自带能力播放：
///
/// - Windows：起一个隐藏的 PowerShell，用 WPF `MediaPlayer` 播（支持 mp3）。
///   比 `Start-Process` 打开外部播放器干净——没有窗口，播完自己退出。
/// - macOS：`afplay`（系统自带，支持 mp3/aac/wav）。
/// - Linux：依次尝试 `ffplay` / `mpg123` / `paplay`。
///
/// 代价：进度事件只有 start/end（拿不到逐帧位置），暂停/续播只能靠
/// 杀掉进程重来。要真·精细控制，后续换成 `just_audio` 再实现一个
/// [AudioSink] 即可，上层不用改。
class IoAudioSink implements AudioSink {
  IoAudioSink({Directory? cacheDir}) : _cacheDirOverride = cacheDir;

  final Directory? _cacheDirOverride;
  final StreamController<AudioPlaybackEvent> _events =
      StreamController<AudioPlaybackEvent>.broadcast();

  Process? _process;
  File? _currentFile;
  Timer? _estimateTimer;

  @override
  bool get supportsPlayback => Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  @override
  String get sinkId {
    if (Platform.isWindows) return 'windows-mediaplayer';
    if (Platform.isMacOS) return 'afplay';
    return 'linux-cli';
  }

  @override
  Stream<AudioPlaybackEvent> get events => _events.stream;

  Future<Directory> _cacheDir() async {
    final base = _cacheDirOverride ??
        Directory('${Directory.systemTemp.path}${Platform.pathSeparator}soulforge_tts');
    if (!await base.exists()) {
      await base.create(recursive: true);
    }
    return base;
  }

  @override
  Future<AudioPlaybackResult> play(
    Uint8List bytes, {
    required String mimeType,
    String extension = 'mp3',
  }) async {
    await stop();
    if (bytes.isEmpty) return AudioPlaybackResult.failure('empty_audio');
    if (!supportsPlayback) return AudioPlaybackResult.failure('unsupported_platform');

    try {
      final dir = await _cacheDir();
      final ext = extension.trim().isEmpty ? 'mp3' : extension.trim();
      final file = File(
        '${dir.path}${Platform.pathSeparator}tts_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      await file.writeAsBytes(bytes, flush: true);
      _currentFile = file;

      if (Platform.isWindows) {
        return await _playWindows(file);
      }
      if (Platform.isMacOS) {
        return await _playWithCommand('afplay', <String>[file.path], file);
      }
      return await _playLinux(file);
    } catch (e) {
      _emit(AudioPlaybackEvent(type: AudioPlaybackEventType.error, message: e.toString()));
      return AudioPlaybackResult.failure(e.toString());
    }
  }

  Future<AudioPlaybackResult> _playWindows(File file) async {
    final path = file.path.replaceAll("'", "''");
    // 先 Open 拿到时长，再把时长打到 stdout，最后 Play 并等到播完。
    // 用 MediaPlayer 而不是 SoundPlayer：后者只吃 WAV。
    final script = '''
\$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName presentationCore
\$player = New-Object System.Windows.Media.MediaPlayer
\$player.Open([uri]'$path')
\$player.Play()
\$i = 0
while (-not \$player.NaturalDuration.HasTimeSpan -and \$i -lt 60) {
  Start-Sleep -Milliseconds 100
  \$i++
}
if (\$player.NaturalDuration.HasTimeSpan) {
  \$ms = [int]\$player.NaturalDuration.TimeSpan.TotalMilliseconds
} else {
  \$ms = 15000
}
Write-Output \$ms
Start-Sleep -Milliseconds (\$ms + 400)
\$player.Close()
''';

    final process = await Process.start(
      'powershell',
      <String>['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', script],
      runInShell: false,
    );
    _process = process;

    var totalMs = 0;
    final ready = Completer<int>();
    process.stdout.transform(const SystemEncoding().decoder).listen((chunk) {
      final match = RegExp(r'\d+').firstMatch(chunk);
      if (match != null && !ready.isCompleted) {
        ready.complete(int.tryParse(match.group(0)!) ?? 0);
      }
    });
    process.stderr.drain<void>();

    // 等 PowerShell 报出时长；超时也继续（音频已经在播了）。
    totalMs = await ready.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => 0,
    );

    if (totalMs == 0) {
      // 没拿到时长：可能 WPF 被组策略/杀软拦住了。
      // 等一小会儿看进程是否已经异常退出，退出码非 0 就退化为系统默认播放器，
      // 宁可弹一个播放器窗口，也不要「点了朗读却完全没声音」。
      final code = await process.exitCode.timeout(
        const Duration(milliseconds: 600),
        onTimeout: () => -1,
      );
      if (code != -1 && code != 0) {
        _process = null;
        return _openWithDefaultPlayer(file);
      }
    }

    _emit(AudioPlaybackEvent(
      type: AudioPlaybackEventType.start,
      totalMs: totalMs,
    ));
    _startEstimateTimer(totalMs);

    unawaited(process.exitCode.then((_) {
      if (identical(_process, process)) {
        _process = null;
        _estimateTimer?.cancel();
        _emit(AudioPlaybackEvent(type: AudioPlaybackEventType.end, totalMs: totalMs));
      }
    }));

    return AudioPlaybackResult.success(totalMs: totalMs);
  }

  /// 兜底：交给系统默认程序打开音频文件。
  ///
  /// 只有在内置播放通道不可用（WPF 被策略禁用等）时才会走到这里。
  /// 代价是外部播放器窗口，但没有它就只能「静默失败」。
  Future<AudioPlaybackResult> _openWithDefaultPlayer(File file) async {
    try {
      if (Platform.isWindows) {
        await Process.start('cmd', <String>['/c', 'start', '', file.path]);
      } else if (Platform.isMacOS) {
        await Process.start('open', <String>[file.path]);
      } else {
        await Process.start('xdg-open', <String>[file.path]);
      }
      _emit(const AudioPlaybackEvent(type: AudioPlaybackEventType.start));
      return AudioPlaybackResult.success();
    } catch (e) {
      return AudioPlaybackResult.failure('无法播放音频：$e');
    }
  }

  Future<AudioPlaybackResult> _playLinux(File file) async {    const candidates = <List<String>>[
      <String>['ffplay', '-nodisp', '-autoexit', '-loglevel', 'quiet'],
      <String>['mpg123', '-q'],
      <String>['paplay'],
    ];
    for (final candidate in candidates) {
      final exe = candidate.first;
      if (!await _commandExists(exe)) continue;
      return _playWithCommand(exe, <String>[...candidate.skip(1), file.path], file);
    }
    return AudioPlaybackResult.failure('没有可用的播放器（ffplay / mpg123 / paplay 都未安装）');
  }

  Future<bool> _commandExists(String name) async {
    try {
      final result = await Process.run(
        Platform.isWindows ? 'where' : 'which',
        <String>[name],
      ).timeout(const Duration(seconds: 5));
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<AudioPlaybackResult> _playWithCommand(
    String exe,
    List<String> args,
    File file,
  ) async {
    final process = await Process.start(exe, args);
    _process = process;
    process.stdout.drain<void>();
    process.stderr.drain<void>();
    _emit(const AudioPlaybackEvent(type: AudioPlaybackEventType.start));
    unawaited(process.exitCode.then((_) {
      if (identical(_process, process)) {
        _process = null;
        _emit(const AudioPlaybackEvent(type: AudioPlaybackEventType.end));
      }
    }));
    return AudioPlaybackResult.success();
  }

  /// 桌面端拿不到真实进度，用总时长做线性估算，供口型同步用。
  void _startEstimateTimer(int totalMs) {
    _estimateTimer?.cancel();
    if (totalMs <= 0) return;
    final started = DateTime.now();
    _estimateTimer = Timer.periodic(const Duration(milliseconds: 120), (timer) {
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      if (elapsed >= totalMs) {
        timer.cancel();
        return;
      }
      _emit(AudioPlaybackEvent(
        type: AudioPlaybackEventType.progress,
        positionMs: elapsed,
        totalMs: totalMs,
      ));
    });
  }

  void _emit(AudioPlaybackEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  @override
  Future<void> stop() async {
    _estimateTimer?.cancel();
    _estimateTimer = null;
    final process = _process;
    _process = null;
    if (process != null) {
      try {
        process.kill();
      } catch (_) {}
    }
    final file = _currentFile;
    _currentFile = null;
    if (file != null) {
      try {
        if (await file.exists()) await file.delete();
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
AudioSink createAudioSink() => IoAudioSink();
