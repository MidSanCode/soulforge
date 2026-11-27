import 'dart:typed_data';

/// 跨平台文件存储抽象。
///
/// 为什么需要它：`dart:io` 在 Web 上不可用，而本应用大量使用文件系统。
/// 所有仓库改为只依赖这个接口，具体实现由条件导入决定：
/// - 桌面/移动：`IoFileStore`（真实文件系统）
/// - Web：`WebFileStore`（localStorage，二进制以 base64 保存）
///
/// 路径约定：统一使用 `/` 作为分隔符。Windows 的 dart:io 同样接受 `/`，
/// 这样上层代码不必关心平台分隔符。
abstract class FileStore {
  /// 面向用户展示的存储位置描述。
  String get label;

  /// 该存储是否为真实文件系统（影响部分 UI 文案与能力）。
  bool get isRealFileSystem;

  /// 拼接路径。
  String join(String a, String b) {
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    if (a.endsWith('/')) return '$a$b';
    return '$a/$b';
  }

  /// 取路径最后一段（同时兼容 `\` 与 `/`）。
  String fileName(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.isEmpty ? path : parts.last;
  }

  /// 取父目录。
  String dirName(String path) {
    final idx = path.lastIndexOf('/');
    final alt = path.lastIndexOf('\\');
    final cut = idx > alt ? idx : alt;
    return cut <= 0 ? path : path.substring(0, cut);
  }

  Future<void> ensureDir(String dirPath);

  Future<bool> exists(String path);

  Future<String?> readString(String path);

  Future<Uint8List?> readBytes(String path);

  /// 写文本。[atomic] 为 true 时先写临时文件再替换，避免崩溃损坏数据。
  Future<void> writeString(String path, String content, {bool atomic = true});

  Future<void> writeBytes(String path, List<int> bytes);

  Future<void> delete(String path);

  /// 列出目录下的文件名（不含子目录）。
  Future<List<String>> listFileNames(String dirPath);

  /// 列出目录下的子目录名。
  Future<List<String>> listDirNames(String dirPath);
}
