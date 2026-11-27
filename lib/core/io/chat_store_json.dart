import '../models/chat.dart';
import 'app_paths.dart';
import 'chat_store.dart';

/// 基于 JSON 文件的聊天存储（兜底实现）。
///
/// 这是最早期的实现：一段对话 = 一个 `chats/<characterId>/<chatId>.json`。
/// 现在只在「数据库打不开」时使用（老 Windows 缺 winsqlite3.dll、
/// 浏览器禁用了 IndexedDB 等），保证用户数据始终可读。
///
/// 也用于单元测试：不依赖 sqlite 动态库，纯内存/临时目录即可跑。
class JsonChatStore extends ChatStore {
  JsonChatStore(this.paths);

  final AppPaths paths;

  @override
  String get label => 'JSON 文件（兼容模式）';

  @override
  Future<void> init() async {
    // 目录结构由 AppPaths 负责，这里无事可做。
  }

  @override
  Future<List<ChatSession>> listForCharacter(String characterId) async {
    final dir = paths.chatDirFor(characterId);
    final names = await JsonStore.listFiles(dir);
    final result = <ChatSession>[];
    for (final name in names) {
      if (!name.toLowerCase().endsWith('.json')) continue;
      final json = await JsonStore.readMap(AppPaths.joinPath(dir, name));
      if (json == null) continue;
      try {
        result.add(ChatSession.fromJson(json));
      } catch (_) {
        // 单个文件损坏不影响其他对话
      }
    }
    result.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return result;
  }

  @override
  Future<List<ChatSession>> listAll() async {
    final result = <ChatSession>[];
    final dirs = await JsonStore.listDirs(paths.chatsDir);
    for (final d in dirs) {
      result.addAll(await listForCharacter(d));
    }
    result.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return result;
  }

  @override
  Future<ChatSession?> load(String characterId, String chatId) async {
    final json = await JsonStore.readMap(paths.chatFile(characterId, chatId));
    if (json == null) return null;
    return ChatSession.fromJson(json);
  }

  @override
  Future<void> save(ChatSession chat, {bool touch = true}) async {
    if (touch) chat.touch();
    await JsonStore.writeAtomic(
      paths.chatFile(chat.characterId, chat.id),
      chat.toJsonString(),
    );
  }

  @override
  Future<void> delete(String characterId, String chatId) async {
    await JsonStore.delete(paths.chatFile(characterId, chatId));
  }

  @override
  Future<void> close() async {}
}
