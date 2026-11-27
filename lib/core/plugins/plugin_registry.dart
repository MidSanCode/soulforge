import 'plugin_manager.dart';

/// 全局插件管理器引用。
///
/// 为什么需要它：`ChatScreen` 会从对话列表、角色页、群聊页等多个入口打开，
/// 每一处都只拿到 `AppState`。把 `PluginManager` 一路透传下去会污染
/// 整条调用链，所以这里放一个显式的全局引用（与 `SpeechServiceRegistry`
/// 同一套模式）。
///
/// `main.dart` 在启动时注册，测试里不注册即为 null——
/// `ChatRuntime` 拿到 null 时会完全跳过拦截链。
class PluginManagerRegistry {
  PluginManagerRegistry._();

  static final PluginManagerRegistry instance = PluginManagerRegistry._();

  PluginManager? _manager;

  PluginManager? get manager => _manager;

  bool get hasManager => _manager != null;

  void register(PluginManager manager) {
    _manager = manager;
  }

  void clear() {
    _manager = null;
  }
}
