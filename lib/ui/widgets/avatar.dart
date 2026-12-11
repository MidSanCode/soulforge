import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme.dart';

/// 角色头像：优先使用 PNG 字节，失败时回退到首字母渐变。
///
/// 两种用法：
/// - [bytes]：字节已经在手里（编辑页刚选的、刚生成的图），直接渲染；
/// - [loader]：字节在磁盘上（角色列表、聊天列表），按需异步读取。
///
/// **换图必须让组件知道**。以前这里只在 `name` 变化时重新加载，
/// 于是「改名字」会刷新、「换头像」不刷新——用户点了「从文件选」或者
/// 刚生成一张图，预览还是原来那张（甚至是首字母），看起来就是「设置无效」。
/// 现在 [bytes] / [revision] / [name] 任一变化都会重新加载。
class CharacterAvatar extends StatefulWidget {
  const CharacterAvatar({
    super.key,
    this.loader,
    this.bytes,
    required this.name,
    this.size = 48,
    this.borderRadius,
    this.revision,
  });

  /// 异步读取头像字节（列表页用）。
  final Future<Uint8List?> Function()? loader;

  /// 已经拿到的字节（编辑页预览用）。给了它就不会走 [loader]；
  /// 两者都没有就是「这个角色还没有头像」，直接显示首字母。
  final Uint8List? bytes;

  final String name;
  final double size;
  final BorderRadius? borderRadius;

  /// 外部版本号。
  ///
  /// 磁盘上的头像文件被改写过时，把它换掉就能强制重读。
  /// 列表页传 `appState.avatarRevisionOf(id)`：只重读真正变过的那几张，
  /// 不会因为保存了一个角色就把整页头像都重新读一遍。
  final Object? revision;

  @override
  State<CharacterAvatar> createState() => _CharacterAvatarState();
}

class _CharacterAvatarState extends State<CharacterAvatar> {
  Uint8List? _bytes;
  bool _loaded = false;

  /// 异步加载的令牌：连续换图时，只有最后一次的结果能落地，
  /// 否则慢的那次（旧图）后返回会把新图盖掉。
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void didUpdateWidget(covariant CharacterAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed =
        oldWidget.name != widget.name ||
        oldWidget.revision != widget.revision ||
        oldWidget.bytes != widget.bytes;
    if (!changed) return;
    _reset();
  }

  /// 清掉旧图并重新取。
  void _reset() {
    _bytes = null;
    final hasLoader = widget.bytes == null && widget.loader != null;
    // 没有图源（也没有 loader）时直接落到首字母，别一直转圈
    _loaded = !hasLoader;
    if (hasLoader) {
      _load();
    } else {
      // 手里有字节（或压根没图），让异步那一路的迟到结果失效
      _token++;
    }
  }

  Future<void> _load() async {
    final loader = widget.loader;
    if (loader == null) return;
    final token = ++_token;
    try {
      final bytes = await loader();
      if (!mounted || token != _token) return;
      setState(() {
        _bytes = bytes;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted || token != _token) return;
      setState(() => _loaded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius =
        widget.borderRadius ?? BorderRadius.circular(widget.size * 0.22);
    final bytes = widget.bytes ?? _bytes;

    if (bytes != null && bytes.isNotEmpty) {
      return ClipRRect(
        borderRadius: radius,
        child: Image.memory(
          bytes,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _fallback(radius),
        ),
      );
    }
    return _fallback(radius);
  }

  Widget _fallback(BorderRadius radius) {
    final initial = widget.name.trim().isEmpty
        ? '?'
        : String.fromCharCode(widget.name.trim().runes.first).toUpperCase();
    final hue = (widget.name.hashCode % 360).abs().toDouble();
    final color = HSLColor.fromAHSL(1, hue, 0.45, 0.42).toColor();
    final color2 = HSLColor.fromAHSL(1, (hue + 40) % 360, 0.5, 0.32).toColor();

    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          colors: <Color>[color, color2],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: _loaded
          ? Text(
              initial,
              style: TextStyle(
                fontSize: widget.size * 0.4,
                fontWeight: FontWeight.w700,
                color: Colors.white.withValues(alpha: 0.9),
              ),
            )
          : SizedBox(
              width: widget.size * 0.3,
              height: widget.size * 0.3,
              child: const CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white24,
              ),
            ),
    );
  }
}

/// 带名字的圆形头像（用户人格用）。
class PersonaAvatar extends StatelessWidget {
  const PersonaAvatar({
    super.key,
    required this.name,
    this.size = 36,
    this.color,
  });

  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final base = color ?? SoulForgeTheme.soul;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: base.withValues(alpha: 0.22),
        border: Border.all(color: base.withValues(alpha: 0.5), width: 1.2),
      ),
      alignment: Alignment.center,
      child: Text(
        name.isEmpty
            ? 'U'
            : String.fromCharCode(name.runes.first).toUpperCase(),
        style: TextStyle(
          fontSize: size * 0.42,
          fontWeight: FontWeight.w700,
          color: base,
        ),
      ),
    );
  }
}
