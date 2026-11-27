import 'plugin_manifest.dart';

/// 权限拒绝异常：插件调用了未授权的 API。
class PluginPermissionException implements Exception {
  PluginPermissionException(this.pluginId, this.permission, [this.detail]);

  final String pluginId;
  final PluginPermission permission;
  final String? detail;

  @override
  String toString() {
    final d = detail == null ? '' : '（$detail）';
    return '插件「$pluginId」缺少权限：${permission.label} [${permission.id}]$d';
  }
}

/// 权限守卫：所有宿主 API 调用前都必须过这里。
///
/// 设计原则：
/// 1. **默认拒绝** —— 未声明 + 未授权的权限一律抛异常；
/// 2. **运行时二次校验** —— 即使清单声明了，也要检查用户是否真的批准；
/// 3. **可选权限降级** —— 可选权限未授权时返回 `false` 而不是抛错，
///    让插件能自己判断后降级运行。
class PluginPermissionGuard {
  PluginPermissionGuard({
    required this.pluginId,
    required this.granted,
    required this.declared,
    this.optional = const <PluginPermission>[],
  });

  /// 从清单构造。
  factory PluginPermissionGuard.fromManifest(PluginManifest manifest) {
    return PluginPermissionGuard(
      pluginId: manifest.id,
      granted: manifest.grantedPermissions,
      declared: manifest.permissions,
      optional: manifest.optionalPermissions,
    );
  }

  final String pluginId;

  /// 用户已批准的权限。
  final List<PluginPermission> granted;

  /// 清单里声明的必需权限。
  final List<PluginPermission> declared;

  /// 清单里声明的可选权限。
  final List<PluginPermission> optional;

  /// 是否有某权限。
  bool has(PluginPermission p) => granted.contains(p);

  /// 校验必需权限，缺失则抛异常。
  void require(PluginPermission p) {
    if (!granted.contains(p)) {
      throw PluginPermissionException(pluginId, p, '该权限未被批准');
    }
  }

  /// 校验多个必需权限。
  void requireAll(List<PluginPermission> perms) {
    for (final p in perms) {
      require(p);
    }
  }

  /// 检查可选权限：未授权返回 false，不抛异常。
  bool optionalAllowed(PluginPermission p) =>
      granted.contains(p) && optional.contains(p) || granted.contains(p);

  /// 用于日志与界面的权限摘要。
  String describe() {
    if (granted.isEmpty) return '无权限';
    return granted.map((p) => p.label).join('、');
  }

  /// 生成一份「调用被拒绝」的说明，用于界面提示。
  static String denialMessage(String pluginId, PluginPermission p) {
    return '插件「$pluginId」试图使用「${p.label}」，但你没有授予该权限。\n\n'
        '${p.description}\n\n'
        '如需使用该功能，请到 设置 → 插件 中重新授权。';
  }
}
