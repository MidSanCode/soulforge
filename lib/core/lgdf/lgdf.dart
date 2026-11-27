import 'dart:convert';

/// LGDF（Layered Generic Data Format）常量与工具。
///
/// 规范见 `temp/lgdf-standard.md`，SoulForge 角色包 profile 见
/// `docs/SFPACK_SPEC.md`。
class Lgdf {
  Lgdf._();

  /// 格式标识，写入 `info.json.format`。
  static const String format = 'lgdf';

  /// 当前读取器实现的 LGDF SDK 版本。
  static const int sdkVersion = 1;

  /// ZIP 魔数 `PK\x03\x04`。
  static const List<int> zipMagic = <int>[0x50, 0x4B, 0x03, 0x04];

  // ---------- 固定文件名 ----------

  static const String infoFile = 'info.json';
  static const String registryFile = 'registry.json';
  static const String assetsDir = 'assets';
  static const String metadataDir = 'metadata';
  static const String specDir = 'spec';
  static const String workDir = 'work';
  static const String distDir = 'dist';
  static const String ignoreFile = '.lgdfignore';

  // ---------- SoulForge profile ----------

  static const String profileName = 'character-pack';
  static const int profileVersion = 1;
  static const String packExtension = '.sfpack';

  /// `extra.soulforge` 在 `info.json` 中的键名。
  static const String extraKey = 'soulforge';

  // ---------- spec/ 内的固定路径 ----------

  static const String entryCharacter = 'spec/character.json';
  static const String entryOverview = 'spec/overview.md';
  static const String entryPreset = 'spec/preset.json';
  static const String entryRegex = 'spec/regex.json';
  static const String entryQuickReplies = 'spec/quickreplies.json';
  static const String worldsDir = 'spec/worlds';

  static const String avatarPath = 'assets/images/avatar.png';
  static const String backgroundPath = 'assets/images/background.png';

  /// 资源分类子目录。
  static const Map<String, String> assetSubdirs = <String, String>{
    'image': 'images',
    'audio': 'audios',
    'video': 'videos',
    'model': 'models',
    'text': 'texts',
    'binary': 'binaries',
    'other': 'other',
  };

  /// 由扩展名推断资源类型。
  static String typeForExtension(String ext) {
    final e = ext.toLowerCase().replaceFirst('.', '');
    const image = <String>{'png', 'jpg', 'jpeg', 'webp', 'svg', 'gif', 'bmp'};
    const audio = <String>{'mp3', 'wav', 'ogg', 'flac', 'm4a', 'aac'};
    const video = <String>{'mp4', 'webm', 'mov', 'mkv'};
    const model = <String>{'gltf', 'glb', 'obj', 'stl', 'fbx'};
    const text = <String>{'txt', 'md', 'json', 'yaml', 'yml', 'toml', 'csv', 'jsonl'};

    if (image.contains(e)) return 'image';
    if (audio.contains(e)) return 'audio';
    if (video.contains(e)) return 'video';
    if (model.contains(e)) return 'model';
    if (text.contains(e)) return 'text';
    return 'binary';
  }

  /// 由扩展名推断 MIME。
  static String mimeForExtension(String ext) {
    final e = ext.toLowerCase().replaceFirst('.', '');
    const map = <String, String>{
      'png': 'image/png',
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'webp': 'image/webp',
      'svg': 'image/svg+xml',
      'gif': 'image/gif',
      'bmp': 'image/bmp',
      'mp3': 'audio/mpeg',
      'wav': 'audio/wav',
      'ogg': 'audio/ogg',
      'flac': 'audio/flac',
      'mp4': 'video/mp4',
      'webm': 'video/webm',
      'gltf': 'model/gltf+json',
      'glb': 'model/gltf-binary',
      'obj': 'text/plain',
      'stl': 'model/stl',
      'txt': 'text/plain',
      'md': 'text/markdown',
      'json': 'application/json',
      'yaml': 'text/yaml',
      'yml': 'text/yaml',
      'toml': 'application/toml',
      'csv': 'text/csv',
      'jsonl': 'application/x-ndjson',
      'ttf': 'font/ttf',
      'otf': 'font/otf',
      'woff2': 'font/woff2',
    };
    return map[e] ?? 'application/octet-stream';
  }

  /// 取路径扩展名（不含点，小写）。
  static String extensionOf(String path) {
    final slash = path.lastIndexOf('/');
    final dot = path.lastIndexOf('.');
    if (dot <= slash || dot < 0) return '';
    return path.substring(dot + 1).toLowerCase();
  }

  /// 取不含扩展名的文件名。
  static String basenameWithoutExtension(String path) {
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    return dot <= 0 ? name : name.substring(0, dot);
  }

  /// 规范化路径：统一 `/` 分隔、去掉前导 `/` 与 `./`。
  static String normalizePath(String path) {
    var p = path.replaceAll('\\', '/').trim();
    while (p.startsWith('./')) {
      p = p.substring(2);
    }
    while (p.startsWith('/')) {
      p = p.substring(1);
    }
    // 折叠重复斜杠
    p = p.replaceAll(RegExp(r'/{2,}'), '/');
    return p;
  }

  /// 判断路径是否安全（防 zip-slip）。
  ///
  /// 拒绝：空路径、绝对路径、`..` 段、盘符、反斜杠、控制字符。
  static bool isSafeEntryPath(String path) {
    if (path.isEmpty) return false;
    if (path.startsWith('/') || path.startsWith('\\')) return false;
    if (path.contains('\\')) return false;
    if (RegExp(r'^[a-zA-Z]:').hasMatch(path)) return false;
    if (RegExp(r'[\x00-\x1F]').hasMatch(path)) return false;
    for (final segment in path.split('/')) {
      if (segment == '..') return false;
      if (segment == '.') return false;
    }
    return true;
  }

  /// 规范化 JSON 序列化：键按字母序、无空白、UTF-8。
  ///
  /// 这是签名与摘要的输入，必须字节级确定。
  static String canonicalJson(Object? value) {
    final buffer = StringBuffer();
    _writeCanonical(value, buffer);
    return buffer.toString();
  }

  static void _writeCanonical(Object? value, StringBuffer out) {
    if (value == null) {
      out.write('null');
      return;
    }
    if (value is String) {
      out.write(jsonEncode(value));
      return;
    }
    if (value is bool) {
      out.write(value ? 'true' : 'false');
      return;
    }
    if (value is num) {
      if (value is double && value == value.roundToDouble() && value.abs() < 1e15) {
        out.write(value.toInt().toString());
      } else {
        out.write(value.toString());
      }
      return;
    }
    if (value is List) {
      out.write('[');
      for (var i = 0; i < value.length; i++) {
        if (i > 0) out.write(',');
        _writeCanonical(value[i], out);
      }
      out.write(']');
      return;
    }
    if (value is Map) {
      final keys = value.keys.map((e) => e.toString()).toList()..sort();
      out.write('{');
      for (var i = 0; i < keys.length; i++) {
        if (i > 0) out.write(',');
        out.write(jsonEncode(keys[i]));
        out.write(':');
        _writeCanonical(value[keys[i]], out);
      }
      out.write('}');
      return;
    }
    out.write(jsonEncode(value.toString()));
  }

  /// 语义化版本比较：返回 -1 / 0 / 1。
  static int compareVersions(String a, String b) {
    List<int> parse(String v) {
      final cleaned = v.trim().split('+').first.split('-').first;
      return cleaned
          .split('.')
          .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
          .toList();
    }

    final pa = parse(a);
    final pb = parse(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va < vb ? -1 : 1;
    }
    return 0;
  }

  /// 把任意字符串转成合法的工程名 `^[a-z0-9_-]+$`。
  ///
  /// 策略：
  /// 1. ASCII 字母数字直接保留；
  /// 2. 中文等无法音译的字符，退化为 `char-<稳定哈希>`；
  /// 3. 混合内容时保留 ASCII 部分，丢弃其余。
  ///
  /// 结果保证非空且稳定（同一输入总是得到同一输出）。
  static String slugify(String input, {String fallbackPrefix = 'char'}) {
    final trimmedInput = input.trim();
    if (trimmedInput.isEmpty) {
      return '$fallbackPrefix-00000000';
    }

    final lower = trimmedInput.toLowerCase();
    // 保留 a-z0-9 与下划线（规范允许 ^[a-z0-9_-]+$），其余视作分隔符
    final ascii = lower.replaceAll(RegExp(r'[^a-z0-9_]+'), '-');
    final collapsed = ascii
        .replaceAll(RegExp(r'-{2,}'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');

    // 纯 ASCII 且够长，直接用
    if (collapsed.length >= 2) return collapsed;

    // 退化：用稳定哈希保证同名输入得到同名 slug
    var hash = 0;
    for (final rune in trimmedInput.runes) {
      hash = (hash * 31 + rune) & 0x7FFFFFFF;
    }
    final suffix = hash.toRadixString(16).padLeft(8, '0');
    if (collapsed.isNotEmpty) return '$fallbackPrefix-$collapsed-$suffix';
    return '$fallbackPrefix-$suffix';
  }

  /// 由角色名生成更友好的文件名基。
  ///
  /// 与 [slugify] 的区别：优先保留可读性，中文时用 `char-<哈希>` 但
  /// 同时把原始名（截断后）作为人类可读的提示放在 info.json 的 display_name。
  static String fileNameBase(String name, {String fallbackPrefix = 'char'}) {
    return slugify(name, fallbackPrefix: fallbackPrefix);
  }
}
