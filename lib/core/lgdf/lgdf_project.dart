import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'lgdf.dart';
import 'lgdf_models.dart';

/// 一个内存中的 LGDF 工程（目录模式的抽象）。
///
/// 不直接操作磁盘，方便：
/// - 从 ZIP 解到内存后先校验再落盘；
/// - 单元测试无需真实文件系统；
/// - 导出时整体计算哈希。
class LgdfProject {
  LgdfProject();

  /// 路径 → 字节。路径一律 `/` 分隔、无前导斜杠。
  final Map<String, Uint8List> files = <String, Uint8List>{};

  LgdfInfo? info;
  LgdfRegistry? registry;

  /// 资源路径 → 元数据。
  final Map<String, AssetMetadata> metadata = <String, AssetMetadata>{};

  bool get isEmpty => files.isEmpty;

  /// 写入一个文件。
  void put(String path, List<int> bytes) {
    final normalized = Lgdf.normalizePath(path);
    files[normalized] = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  }

  void putString(String path, String content) {
    put(path, utf8.encode(content));
  }

  /// 读取文件字节，不存在返回 null。
  Uint8List? get(String path) => files[Lgdf.normalizePath(path)];

  /// 读取文件为 UTF-8 字符串，不存在或解码失败返回 null。
  String? getString(String path) {
    final bytes = get(path);
    if (bytes == null) return null;
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return null;
    }
  }

  /// 读取文件为 JSON 对象，失败返回 null。
  Map<String, dynamic>? getJson(String path) {
    final text = getString(path);
    if (text == null) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  bool has(String path) => files.containsKey(Lgdf.normalizePath(path));

  /// 列出某前缀下的所有文件。
  List<String> listUnder(String prefix) {
    final p = Lgdf.normalizePath(prefix);
    final withSlash = p.endsWith('/') ? p : '$p/';
    return files.keys.where((k) => k.startsWith(withSlash)).toList()..sort();
  }

  /// 列出 `assets/` 下的全部资源路径。
  List<String> get assetPaths => listUnder(Lgdf.assetsDir);

  /// 列出 `metadata/` 下的全部元数据路径。
  List<String> get metadataPaths => listUnder(Lgdf.metadataDir);

  /// 由 `assets/<rel>` 得到 `metadata/<rel>.json`。
  static String metadataPathFor(String assetPath) {
    final normalized = Lgdf.normalizePath(assetPath);
    final rel = normalized.startsWith('assets/') ? normalized.substring(7) : normalized;
    return '${Lgdf.metadataDir}/$rel.json';
  }

  /// 由 `metadata/<rel>.json` 得到 `assets/<rel>`。
  static String? assetPathForMetadata(String metadataPath) {
    final normalized = Lgdf.normalizePath(metadataPath);
    if (!normalized.startsWith('metadata/')) return null;
    if (!normalized.endsWith('.json')) return null;
    final rel = normalized.substring(9, normalized.length - 5);
    return '${Lgdf.assetsDir}/$rel';
  }

  /// 计算字节的 SHA-256（小写十六进制）。
  static String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  /// 为一个资源生成元数据。
  AssetMetadata buildMetadata(
    String assetPath, {
    required int createdTime,
    int? lastUpdateTime,
  }) {
    final normalized = Lgdf.normalizePath(assetPath);
    final bytes = get(normalized);
    if (bytes == null) {
      throw StateError('资源不存在: $normalized');
    }
    final ext = Lgdf.extensionOf(normalized);
    final type = Lgdf.typeForExtension(ext);
    final meta = AssetMetadata(
      path: normalized,
      type: type,
      mime: Lgdf.mimeForExtension(ext),
      format: ext.isEmpty ? null : ext,
      size: bytes.length,
      sha256: sha256Hex(bytes),
      createdTime: createdTime,
      lastUpdateTime: lastUpdateTime ?? createdTime,
    );

    if (type == 'image') {
      final dims = pngDimensions(bytes);
      if (dims != null) {
        meta.width = dims.$1;
        meta.height = dims.$2;
      }
    } else if (type == 'text') {
      meta.encoding = 'utf-8';
    }
    return meta;
  }

  /// 从 PNG 的 IHDR 块读取宽高。
  ///
  /// PNG 布局：8 字节签名 + 4 字节长度 + 4 字节 "IHDR" + 4 字节宽 + 4 字节高。
  /// 宽高在偏移 16 和 20，大端 4 字节。
  static (int, int)? pngDimensions(Uint8List bytes) {
    if (bytes.length < 24) return null;
    const signature = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    for (var i = 0; i < 8; i++) {
      if (bytes[i] != signature[i]) return null;
    }
    // 确认是 IHDR
    if (bytes[12] != 0x49 || bytes[13] != 0x48 || bytes[14] != 0x44 || bytes[15] != 0x52) {
      return null;
    }
    int readUint32(int offset) =>
        (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
    final width = readUint32(16);
    final height = readUint32(20);
    if (width <= 0 || height <= 0 || width > 100000 || height > 100000) return null;
    return (width, height);
  }

  /// 重新生成 `registry.json` 与全部元数据。
  void rebuildRegistry({required int createdTime, int? lastUpdateTime}) {
    final now = lastUpdateTime ?? createdTime;
    final assets = assetPaths;

    metadata.clear();
    // 清掉旧元数据文件
    for (final path in metadataPaths) {
      files.remove(path);
    }

    for (final assetPath in assets) {
      final meta = buildMetadata(
        assetPath,
        createdTime: createdTime,
        lastUpdateTime: now,
      );
      metadata[assetPath] = meta;
      putString(
        metadataPathFor(assetPath),
        const JsonEncoder.withIndent('\t').convert(meta.toJson()),
      );
    }

    registry = LgdfRegistry(
      registeredFiles: List<String>.from(assets)..sort(),
      assetCount: assets.length,
    );
    putString(
      Lgdf.registryFile,
      const JsonEncoder.withIndent('\t').convert(registry!.toJson()),
    );
  }

  /// 写入 `info.json`。
  void writeInfo(LgdfInfo info) {
    this.info = info;
    putString(
      Lgdf.infoFile,
      const JsonEncoder.withIndent('\t').convert(info.toJson()),
    );
  }

  /// 计算整包摘要（用于 `.sha256` 伴生文件）。
  String contentDigest() {
    final paths = files.keys.toList()..sort();
    final buffer = StringBuffer();
    for (final p in paths) {
      buffer.write(p);
      buffer.write(':');
      buffer.write(sha256Hex(files[p]!));
      buffer.write('\n');
    }
    return sha256Hex(utf8.encode(buffer.toString()));
  }

  /// 打包为 ZIP 字节。
  ///
  /// 条目路径一律 `/` 分隔，Deflate 压缩。
  Uint8List toZipBytes({int level = 6}) {
    final archive = Archive();
    final paths = files.keys.toList()..sort();
    for (final path in paths) {
      final data = files[path]!;
      archive.addFile(ArchiveFile(path, data.length, data));
    }
    final encoded = ZipEncoder().encode(archive, level: level);
    return Uint8List.fromList(encoded);
  }

  /// 从 ZIP 字节解包到内存。
  ///
  /// 会拒绝不安全路径（zip-slip），并跳过目录条目。
  static LgdfProject fromZipBytes(Uint8List bytes) {
    if (bytes.length < 4) {
      throw const LgdfFormatException('文件太小，不是有效的 ZIP');
    }
    for (var i = 0; i < 4; i++) {
      if (bytes[i] != Lgdf.zipMagic[i]) {
        throw const LgdfFormatException('文件不是 ZIP 格式（魔数不匹配）');
      }
    }

    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      throw LgdfFormatException('ZIP 解析失败: $e');
    }

    final project = LgdfProject();
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final rawName = entry.name;
      final name = Lgdf.normalizePath(rawName);

      if (!Lgdf.isSafeEntryPath(name)) {
        throw LgdfFormatException('包含不安全的条目路径（疑似 zip-slip）: $rawName');
      }
      if (name.isEmpty) continue;

      try {
        project.files[name] = Uint8List.fromList(entry.content as List<int>);
      } catch (e) {
        throw LgdfFormatException('条目解压失败 ($name): $e');
      }
    }

    project.info = project.getJson(Lgdf.infoFile) != null
        ? LgdfInfo.fromJson(project.getJson(Lgdf.infoFile)!)
        : null;
    project.registry = project.getJson(Lgdf.registryFile) != null
        ? LgdfRegistry.fromJson(project.getJson(Lgdf.registryFile)!)
        : null;

    return project;
  }

  /// 深拷贝。
  LgdfProject copy() {
    final p = LgdfProject();
    files.forEach((k, v) => p.files[k] = Uint8List.fromList(v));
    p.info = info;
    p.registry = registry;
    p.metadata.addAll(metadata);
    return p;
  }
}

/// LGDF 格式异常。
class LgdfFormatException implements Exception {
  const LgdfFormatException(this.message);

  final String message;

  @override
  String toString() => 'LGDF 格式错误: $message';
}
