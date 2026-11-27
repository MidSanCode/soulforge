import 'file_store.dart';
import 'store_factory_io.dart' if (dart.library.js_interop) 'store_factory_web.dart' as impl;

/// 平台无关的存储工厂。
///
/// 通过条件导入选择实现：
/// - 有 `dart:io`：真实文件系统
/// - Web：localStorage
class StoreFactory {
  StoreFactory._();

  /// 创建应用主存储。桌面/移动端会创建真实目录。
  static Future<FileStore> createAppStore() => impl.createAppStore();

  /// 用指定根路径创建存储（测试或自定义位置）。
  static Future<FileStore> createAt(String rootPath) => impl.createAt(rootPath);

  /// 当前平台是否支持真实文件系统。
  static bool get supportsRealFileSystem => impl.supportsRealFileSystem;
}
