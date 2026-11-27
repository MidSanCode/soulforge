import '../models/chat.dart';
import 'app_paths.dart';
import 'chat_store_factory_io.dart'
    if (dart.library.js_interop) 'chat_store_factory_web.dart' as impl;

/// 聊天记录的持久化接口。
///
/// 为什么单独抽一层：角色卡/世界书这类「少而大」的对象继续用 JSON 文件最省事，
/// 但聊天记录是「多而频繁追加」——每次追加都重写整个 JSON 在长对话下会明显卡顿，
/// 而且 Web 端 localStorage 只有 5MB。所以聊天单独走数据库：
///
/// - 桌面：SQLite（按消息行存，只写变化的那几行）
/// - Web：IndexedDB（容量按磁盘配额，通常几十 MB 起）
/// - 两者都不可用时：退回 JSON 文件，保证数据不丢
abstract class ChatStore {
  /// 给人看的一句话描述（设置页/诊断用）。
  String get label;

  /// 打开存储并完成一次性迁移。重复调用是安全的。
  Future<void> init();

  Future<List<ChatSession>> listAll();

  Future<List<ChatSession>> listForCharacter(String characterId);

  Future<ChatSession?> load(String characterId, String chatId);

  /// 保存整段对话。实现方应尽量只写变化的消息。
  ///
  /// [touch] 为 false 时保留原有 `updatedAt`（迁移历史数据时用，
  /// 否则所有对话的排序时间都会变成「刚刚」）。
  Future<void> save(ChatSession chat, {bool touch = true});

  Future<void> delete(String characterId, String chatId);

  Future<void> close();
}

/// 当前平台的聊天存储。
///
/// 内部会优先用数据库，失败时自动降级到 JSON（并记下原因）。
class ChatStoreFactory {
  ChatStoreFactory._();

  static Future<ChatStore> open(AppPaths paths) => impl.openChatStore(paths);

  /// 上一次打开时的降级原因（null 表示用的是数据库）。
  static String? get lastFallbackReason => impl.lastFallbackReason;
}
