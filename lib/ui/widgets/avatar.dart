import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme.dart';

/// 角色头像：优先使用 PNG 字节，失败时回退到首字母渐变。
class CharacterAvatar extends StatefulWidget {
  const CharacterAvatar({
    super.key,
    required this.loader,
    required this.name,
    this.size = 48,
    this.borderRadius,
  });

  final Future<Uint8List?> Function() loader;
  final String name;
  final double size;
  final BorderRadius? borderRadius;

  @override
  State<CharacterAvatar> createState() => _CharacterAvatarState();
}

class _CharacterAvatarState extends State<CharacterAvatar> {
  Uint8List? _bytes;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CharacterAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name) {
      _loaded = false;
      _bytes = null;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final bytes = await widget.loader();
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loaded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = widget.borderRadius ?? BorderRadius.circular(widget.size * 0.22);

    if (_bytes != null) {
      return ClipRRect(
        borderRadius: radius,
        child: Image.memory(
          _bytes!,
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
              child: const CircularProgressIndicator(strokeWidth: 2, color: Colors.white24),
            ),
    );
  }
}

/// 带名字的圆形头像（用户人格用）。
class PersonaAvatar extends StatelessWidget {
  const PersonaAvatar({super.key, required this.name, this.size = 36, this.color});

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
        name.isEmpty ? 'U' : String.fromCharCode(name.runes.first).toUpperCase(),
        style: TextStyle(
          fontSize: size * 0.42,
          fontWeight: FontWeight.w700,
          color: base,
        ),
      ),
    );
  }
}
