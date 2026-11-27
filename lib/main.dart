import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/i18n/app_locale.dart';
import 'core/media/imagegen/image_gen_service.dart';
import 'core/media/media_config.dart';
import 'core/media/speech_service.dart';
import 'core/media/tts/api_speech_service.dart';
import 'core/plugins/plugin_manager.dart';
import 'core/plugins/plugin_registry.dart';
import 'core/search/search_service.dart';
import 'state/app_state.dart';
import 'ui/home_shell.dart';
import 'ui/theme.dart';

/// 全局 ScaffoldMessenger：让插件通知能在任何界面弹出。
final GlobalKey<ScaffoldMessengerState> rootMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final appState = await AppState.bootstrap();
  runApp(SoulForgeApp(appState: appState));
}

/// SoulForge 应用根。
class SoulForgeApp extends StatefulWidget {
  const SoulForgeApp({super.key, required this.appState});

  final AppState appState;

  @override
  State<SoulForgeApp> createState() => _SoulForgeAppState();
}

class _SoulForgeAppState extends State<SoulForgeApp> {
  late final PluginManager _pluginManager;
  late final ApiSpeechService _speech;
  late final ImageGenService _imageGen;
  late final SearchService _search;

  @override
  void initState() {
    super.initState();

    // 配置用 resolver 传进去而不是快照：用户在设置页改完立刻生效。
    _speech = ApiSpeechService(
      configResolver: () => ttsConfigFromSettings(widget.appState.settings),
    );
    _imageGen = ImageGenService(
      configResolver: () => imageGenConfigFromSettings(widget.appState.settings),
    );
    _search = SearchService(
      configResolver: () => searchConfigFromSettings(widget.appState.settings),
    );

    // 注册到全局表，界面与插件都能拿到同一个实例。
    SpeechServiceRegistry.instance.register(_speech);
    ImageGenRegistry.instance.register(_imageGen);
    SearchServiceRegistry.instance.register(_search);

    _pluginManager = PluginManager(
      appState: widget.appState,
      speech: _speech,
      imageGen: _imageGen,
      search: _search,
      onNotify: (title, message) async {
        final messenger = rootMessengerKey.currentState;
        if (messenger == null) return;
        messenger.showSnackBar(SnackBar(
          content: Text(message.isEmpty ? title : '$title：$message'),
          duration: const Duration(seconds: 3),
        ));
      },
      onClipboardWrite: (text) => Clipboard.setData(ClipboardData(text: text)),
      onClipboardRead: () async {
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        return data?.text ?? '';
      },
    );
    PluginManagerRegistry.instance.register(_pluginManager);
  }

  @override
  void dispose() {
    _pluginManager.dispose();
    _speech.dispose();
    _imageGen.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return EasyLocalization(
      supportedLocales: AppLocale.supported,
      path: AppLocale.assetPath,
      fallbackLocale: AppLocale.zhCN,
      // 启动时直接用设置里存的语言，避免先闪一下英文再切回来。
      startLocale: AppLocale.forCode(widget.appState.settings.language),
      child: Builder(
        builder: (context) => MaterialApp(
          title: 'SoulForge',
          debugShowCheckedModeBanner: false,
          scaffoldMessengerKey: rootMessengerKey,
          theme: SoulForgeTheme.dark(),
          locale: context.locale,
          supportedLocales: context.supportedLocales,
          localizationsDelegates: context.localizationDelegates,
          home: AnimatedBuilder(
            animation: widget.appState,
            builder: (context, _) {
              if (widget.appState.loading) {
                return const _SplashScreen();
              }
              return HomeShell(appState: widget.appState, pluginManager: _pluginManager);
            },
          ),
        ),
      ),
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: SoulForgeTheme.coal,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _SplashLogo(),
            SizedBox(height: 22),
            Text(
              'SoulForge',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: 3,
                color: SoulForgeTheme.ember,
              ),
            ),
            SizedBox(height: 6),
            Text(
              '锻造属于你的灵魂',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash, letterSpacing: 2),
            ),
            SizedBox(height: 32),
            SizedBox(
              width: 120,
              child: LinearProgressIndicator(
                minHeight: 2,
                backgroundColor: SoulForgeTheme.coalLighter,
                color: SoulForgeTheme.ember,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SplashLogo extends StatelessWidget {
  const _SplashLogo();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 76,
      height: 76,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: <Color>[SoulForgeTheme.ember, SoulForgeTheme.soul],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: SoulForgeTheme.ember.withValues(alpha: 0.35),
            blurRadius: 32,
            spreadRadius: 4,
          ),
        ],
      ),
      child: const Icon(Icons.auto_awesome, color: Color(0xFF15171D), size: 38),
    );
  }
}
