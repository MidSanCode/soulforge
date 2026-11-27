import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'file_store.dart';
import 'io_file_store.dart';

/// 桌面 / 移动端实现：真实文件系统。
Future<FileStore> createAppStore() async {
  String base;
  try {
    final dir = await getApplicationSupportDirectory();
    base = dir.path;
  } catch (_) {
    base = 'SoulForge';
  }
  final root = base.endsWith('/') || base.endsWith(r'\')
      ? '${base}SoulForge'
      : '$base/SoulForge';
  await migrateLegacyDataRoot(root);
  final store = IoFileStore(root);
  await store.ensureDir(root);
  return store;
}

Future<FileStore> createAt(String rootPath) async {
  final store = IoFileStore(rootPath);
  await store.ensureDir(rootPath);
  return store;
}

bool get supportsRealFileSystem => true;

// ---------- 旧包名数据搬迁 ----------

/// 旧包名对应的数据根目录（相对 APPDATA）。
///
/// 包名从 `com.soulforge` 改成 `com.midsancode.soulforge` 后，
/// Windows 上 `getApplicationSupportDirectory()` 返回的路径跟着变了
/// （`%APPDATA%\<CompanyName>\<ProductName>`，取自 exe 的版本信息），
/// 用户原有的角色卡、聊天记录、插件会突然「全部消失」。
const List<String> _legacySegments = <String>['com.soulforge', 'soulforge', 'SoulForge'];

/// 把旧包名目录整棵搬到新位置。
///
/// 只在**新目录还不存在**时执行，所以最多跑一次：
/// - 先复制到 `<root>.migrating`，成功后再整体 rename 成正式目录，
///   中途失败不会留下半套数据；
/// - **只复制不删除**旧目录，万一哪里出错原数据还在，用户可以手工搬。
///
/// 只处理 Windows：其它平台 path_provider 的目录结构不同，
/// 而且 Android 端从未发布过旧包名版本，没有历史数据。
Future<void> migrateLegacyDataRoot(String newRoot) async {
  if (!Platform.isWindows) return;
  try {
    if (Directory(newRoot).existsSync()) return;

    final legacy = computeLegacyDataRoot(newRoot);
    if (legacy == null) return;
    final legacyDir = Directory(legacy);
    if (!legacyDir.existsSync()) return;

    final staging = Directory('$newRoot.migrating');
    if (staging.existsSync()) {
      await staging.delete(recursive: true);
    }
    await _copyTree(legacyDir, staging);
    await staging.rename(newRoot);
  } catch (_) {
    // 搬迁失败不影响启动：新目录照常创建，用户还能手工把旧目录拷过来。
  }
}

/// 由新的数据根目录推出旧包名下的根目录（纯函数，可单测）。
///
/// 例：`C:\Users\u\AppData\Roaming\com.midsancode\soulforge\SoulForge`
/// → `C:\Users\u\AppData\Roaming\com.soulforge\soulforge\SoulForge`
///
/// 路径层数不够（推不出 APPDATA）时返回 null，避免把根目录当成 APPDATA。
String? computeLegacyDataRoot(String newRoot) {
  final roaming = _grandParentOfAppSupport(newRoot);
  if (roaming == null) return null;
  var legacy = roaming;
  for (final seg in _legacySegments) {
    legacy = _join(legacy, seg);
  }
  return legacy;
}

/// `<APPDATA>\<Company>\<Product>\SoulForge` → `<APPDATA>`。
///
/// 退不上去（路径层数不够）时返回 null，避免把根目录当成 APPDATA。
String? _grandParentOfAppSupport(String newRoot) {
  final appSupport = _parentOf(newRoot); // …\<Company>\<Product>
  final company = _parentOf(appSupport); // …\<Company>
  final roaming = _parentOf(company); // %APPDATA%
  if (roaming == company) return null;
  return roaming;
}

String _parentOf(String path) {
  final normalized = path.replaceAll('/', r'\');
  final index = normalized.lastIndexOf(r'\');
  if (index <= 0) return normalized;
  // 保留盘符：`C:\a` 的父目录是 `C:\` 而不是 `C:`
  if (index == 2 && normalized.length > 2 && normalized[1] == ':') {
    return normalized.substring(0, 3);
  }
  return normalized.substring(0, index);
}

String _join(String a, String b) {
  if (a.endsWith(r'\') || a.endsWith('/')) return '$a$b';
  return '$a\\$b';
}

Future<void> _copyTree(Directory source, Directory target) async {
  await target.create(recursive: true);
  await for (final entity in source.list(followLinks: false)) {
    final name = entity.path.replaceAll('/', r'\').split(r'\').last;
    final dest = _join(target.path, name);
    if (entity is Directory) {
      await _copyTree(entity, Directory(dest));
    } else if (entity is File) {
      await entity.copy(dest);
    }
    // 链接与其它类型跳过：插件/角色卡里不会出现，跟着复制反而有风险
  }
}
