import 'dart:async';

/// 角色动态立绘（Live2D 式）渲染接口。
///
/// 这是**预留接口**：当前只定义契约与一个空实现，界面会渲染静态头像；
/// 未来接入真实渲染器（Live2D Cubism / 序列帧 / Spine / Rive）时，
/// 只需实现本接口并注册到 [SpriteRendererRegistry]，上层与插件代码不变。
///
/// 设计要点：
/// - 状态是「声明式」的：调用方表达「我要她做这个表情」，
///   而不是「播放第 3 帧」，这样不同渲染后端都能实现。
/// - 事件是流式的：渲染器把「口型开合」「动作结束」等事件推回来，
///   便于和语音输出做口型同步。
/// - 插件通过 `sprite:control` 权限驱动，且只能操作被授权的角色。
abstract class CharacterSpriteRenderer {
  /// 渲染器标识（`none` / `live2d` / `sprite_sheet` / `rive`）。
  String get rendererId;

  /// 是否真的能渲染（false 时界面回退到静态头像）。
  bool get isAvailable;

  /// 该角色是否有可用的模型资源。
  Future<bool> hasModel(String characterId);

  /// 加载角色模型。
  Future<bool> loadModel(String characterId, {String? modelPath});

  /// 卸载。
  Future<void> unloadModel(String characterId);

  /// 设置表情（按名字，例如 `smile` / `angry` / `blush`）。
  Future<bool> setExpression(String characterId, String expression, {double weight = 1.0});

  /// 播放动作（例如 `idle` / `wave` / `nod`）。
  Future<bool> playMotion(String characterId, String motion, {bool loop = false});

  /// 设置变换（位置用相对坐标 0-1，缩放 1.0 为原始大小）。
  Future<void> setTransform(
    String characterId, {
    double? x,
    double? y,
    double? scale,
    double? opacity,
    double? rotation,
  });

  /// 口型同步：0 表示闭口，1 表示最大张口。
  ///
  /// 语音输出时由 [SpeechEvent] 驱动，也可以由插件直接调用。
  Future<void> setLipSync(String characterId, double value);

  /// 渲染事件流（动作结束、点击命中部位等）。
  Stream<SpriteEvent> get events;
}

/// 立绘事件。
class SpriteEvent {
  const SpriteEvent({
    required this.type,
    required this.characterId,
    this.detail = '',
    this.data = const <String, dynamic>{},
  });

  final SpriteEventType type;
  final String characterId;
  final String detail;
  final Map<String, dynamic> data;
}

enum SpriteEventType {
  /// 模型加载完成。
  loaded,

  /// 动作播放完毕。
  motionEnd,

  /// 表情切换完成。
  expressionChanged,

  /// 用户点击了某个部位（可用于互动反馈）。
  hitArea,

  /// 出错。
  error,
}

/// 空实现：不支持动态立绘时使用。
///
/// 所有方法都安全返回 false / 空操作，界面据此回退到静态头像。
class NullSpriteRenderer implements CharacterSpriteRenderer {
  const NullSpriteRenderer();

  @override
  String get rendererId => 'none';

  @override
  bool get isAvailable => false;

  @override
  Future<bool> hasModel(String characterId) async => false;

  @override
  Future<bool> loadModel(String characterId, {String? modelPath}) async => false;

  @override
  Future<void> unloadModel(String characterId) async {}

  @override
  Future<bool> setExpression(String characterId, String expression, {double weight = 1.0}) async =>
      false;

  @override
  Future<bool> playMotion(String characterId, String motion, {bool loop = false}) async => false;

  @override
  Future<void> setTransform(
    String characterId, {
    double? x,
    double? y,
    double? scale,
    double? opacity,
    double? rotation,
  }) async {}

  @override
  Future<void> setLipSync(String characterId, double value) async {}

  @override
  Stream<SpriteEvent> get events => const Stream<SpriteEvent>.empty();
}

/// 渲染器注册表：允许在运行时替换实现（例如插件提供渲染器）。
class SpriteRendererRegistry {
  SpriteRendererRegistry._();

  static final SpriteRendererRegistry instance = SpriteRendererRegistry._();

  CharacterSpriteRenderer _renderer = const NullSpriteRenderer();

  CharacterSpriteRenderer get renderer => _renderer;

  /// 当前是否有可用渲染器。
  bool get hasRenderer => _renderer.isAvailable;

  void register(CharacterSpriteRenderer renderer) {
    _renderer = renderer;
  }

  void reset() {
    _renderer = const NullSpriteRenderer();
  }
}
