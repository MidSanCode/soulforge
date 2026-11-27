import 'file_store.dart';
import 'web_file_store.dart';

/// Web 实现：localStorage。
Future<FileStore> createAppStore() async {
  final store = WebFileStore('soulforge/');
  await store.ensureDir('');
  return store;
}

Future<FileStore> createAt(String rootPath) async {
  var prefix = rootPath.trim();
  if (prefix.startsWith('/')) prefix = prefix.substring(1);
  if (prefix.isNotEmpty && !prefix.endsWith('/')) prefix = '$prefix/';
  final store = WebFileStore(prefix.isEmpty ? 'soulforge/' : prefix);
  await store.ensureDir('');
  return store;
}

bool get supportsRealFileSystem => false;
