import 'quickjs_types.dart';

export 'quickjs_types.dart';

/// Web 端的空实现。
///
/// 浏览器里没有可用的 QuickJS 原生库（flutter_js 依赖 dart:ffi），
/// 因此插件运行时在 Web 上不可用。这里提供同名 API 的桩，
/// 让上层代码不需要任何条件分支，只是所有操作都返回「不可用」。
class QuickJsSandbox {
  QuickJsSandbox({
    required this.pluginId,
    this.timeoutMs = 2000,
    this.memoryLimitMb = 64,
  });

  final String pluginId;
  final int timeoutMs;
  final int memoryLimitMb;

  dynamic Function(String method, Map<String, dynamic> args)? syncHandler;

  static bool get platformSupported => false;

  static bool get isSupported => false;

  static Future<bool> probeAvailability() async => false;

  static void resetAvailabilityCache() {}

  bool get isReady => false;

  List<String> get logs => const <String>[];

  Future<void> init() async {
    throw UnsupportedError('Web 端不支持 QuickJS 插件运行时');
  }

  Future<ScriptResult> evaluate(String code, {String? sourceName}) async =>
      ScriptResult.failure('Web 端不支持 QuickJS 插件运行时');

  Future<ScriptResult> callFunction(
    String functionName, [
    Object? args = const <String, dynamic>{},
  ]) async =>
      ScriptResult.failure('Web 端不支持 QuickJS 插件运行时');

  Future<List<PendingHostCall>> drain() async => const <PendingHostCall>[];

  Future<void> resolve(int id, dynamic value) async {}

  Future<dynamic> takeSlot(String key) async => null;

  void dispose() {}
}

/// 用于探测可用性的临时运行时包装（Web 端无实际用途）。
class QuickJsRuntimeHandle {
  QuickJsRuntimeHandle(dynamic _);
  void dispose() {}
}
