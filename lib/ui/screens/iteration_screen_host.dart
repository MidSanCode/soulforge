import 'package:flutter/material.dart';

import '../../core/models/character.dart';
import '../../state/app_state.dart';
import 'iteration_screen.dart';

/// 按角色 id 打开迭代界面（供设置页等处使用）。
class IterationScreenHost extends StatelessWidget {
  const IterationScreenHost({
    super.key,
    required this.appState,
    required this.characterId,
  });

  final AppState appState;
  final String characterId;

  @override
  Widget build(BuildContext context) {
    final character = appState.characterById(characterId);
    if (character == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('AI 迭代')),
        body: const Center(child: Text('角色不存在或已被删除')),
      );
    }
    return IterationScreen(appState: appState, character: character);
  }
}

/// 便捷入口：直接从角色卡打开迭代界面。
Future<void> openIterationFor(
  BuildContext context,
  AppState appState,
  CharacterCard character,
) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => IterationScreen(appState: appState, character: character),
    ),
  );
}
