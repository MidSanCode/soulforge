import 'package:soulforge/core/io/app_paths.dart';
import 'package:soulforge/core/io/chat_store_json.dart';
import 'package:soulforge/core/io/repositories.dart';
import 'package:soulforge/core/iteration/iteration_store.dart';
import 'package:soulforge/core/plugins/plugin_store.dart';
import 'package:soulforge/core/usage/usage_store.dart';
import 'package:soulforge/core/usage/usage_store_json.dart';
import 'package:soulforge/state/app_state.dart';

/// 测试辅助：从 AppPaths 构造各仓库，避免测试里重复写构造参数。
class CharacterRepositoryFactory {
  static CharacterRepository characters(AppPaths p) => CharacterRepository(p);
  /// 测试默认用 JSON 存储：不产生 sqlite 文件句柄，
  /// 临时目录才能被正常删除。SQLite 的行为由 chat_store_test 专门覆盖。
  static ChatRepository chats(AppPaths p) =>
      ChatRepository(p, storeOverride: JsonChatStore(p));
  static WorldRepository worlds(AppPaths p) => WorldRepository(p);
  static PresetRepository presets(AppPaths p) => PresetRepository(p);
  static PersonaRepository personas(AppPaths p) => PersonaRepository(p);
  static RegexRepository regex(AppPaths p) => RegexRepository(p);
  static QuickReplyRepository quickReplies(AppPaths p) => QuickReplyRepository(p);
  static ExtensionRepository extensions(AppPaths p) => ExtensionRepository(p);
  static GroupRepository groups(AppPaths p) => GroupRepository(p);
  static IterationStore iterations(AppPaths p) => IterationStore(p);
  static PluginStore plugins(AppPaths p) => PluginStore(p);

  /// 测试里用 JSON 版用量存储：不依赖 sqlite 动态库，也不需要异步打开。
  static UsageStore usage(AppPaths p) => JsonUsageStore(p);
}

/// 构造一个使用指定目录的 AppState。
///
/// 会完成首次启动的初始化（默认人格、默认连接、默认预设）。
Future<AppState> buildAppState(String root) async {
  final paths = await AppPaths.override(root);
  final state = AppState(
    paths: paths,
    characters: CharacterRepositoryFactory.characters(paths),
    chats: CharacterRepositoryFactory.chats(paths),
    worlds: CharacterRepositoryFactory.worlds(paths),
    presets: CharacterRepositoryFactory.presets(paths),
    personas: CharacterRepositoryFactory.personas(paths),
    regexScripts: CharacterRepositoryFactory.regex(paths),
    quickReplies: CharacterRepositoryFactory.quickReplies(paths),
    extensions: CharacterRepositoryFactory.extensions(paths),
    groups: CharacterRepositoryFactory.groups(paths),
    iterations: CharacterRepositoryFactory.iterations(paths),
    plugins: CharacterRepositoryFactory.plugins(paths),
    usage: CharacterRepositoryFactory.usage(paths),
  );
  await state.loadAll();
  return state;
}
