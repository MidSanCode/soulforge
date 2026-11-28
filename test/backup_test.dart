import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/io/png_card_codec.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/core/models/world_info.dart';
import 'package:soulforge/state/app_state.dart';

import 'helpers/repo_factory.dart';

/// 完整备份的导出/恢复往返测试。
///
/// 这里刻意用**两个独立的临时目录**模拟「换一台机器」：
/// 备份字符串从 A 导出，再喂给全新的 B，B 里必须出现同样的角色、
/// 头像、对话与世界书。
void main() {
  late Directory srcDir;
  late Directory dstDir;
  late AppState src;
  late AppState dst;

  setUp(() async {
    srcDir = await Directory.systemTemp.createTemp('sf_backup_src_');
    dstDir = await Directory.systemTemp.createTemp('sf_backup_dst_');
    src = await buildAppState(srcDir.path);
    dst = await buildAppState(dstDir.path);
  });

  tearDown(() async {
    for (final dir in <Directory>[srcDir, dstDir]) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  });

  /// 一张 1×1 的 PNG，用来验证头像真的跟着备份走了。
  final Uint8List tinyPng = Uint8List.fromList(<int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
    0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
    0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
    0x42, 0x60, 0x82,
  ]);

  test('角色（含头像与 id）能完整往返', () async {
    await src.addCharacter(
      CharacterCard(
        id: 'hero_1',
        name: '银月',
        description: '银白色长发的骑士',
        firstMessage: '你来了。',
      ),
      avatarBytes: tinyPng,
    );

    final backup = await src.exportBackup();
    final result = await dst.importBackup(backup);

    expect(result.ok, isTrue, reason: result.errors.join(' / '));
    expect(result.counts['角色'], 1);

    final restored = dst.characterList.single;
    expect(restored.id, 'hero_1', reason: 'id 必须保留，否则对话会找不到归属');
    expect(restored.name, '银月');
    expect(restored.description, '银白色长发的骑士');

    // 头像也一起恢复，而不是占位图。
    // 注意落盘时会重新编码（把角色卡塞进 tEXt），字节数会变，
    // 所以只能校验「是 PNG」且「解出来的还是这个角色」。
    final avatar = await dst.characters.readAvatar('hero_1');
    expect(avatar, isNotNull);
    expect(avatar!.sublist(0, 8), tinyPng.sublist(0, 8));
    final decoded = PngCardCodec.decode(avatar, id: 'hero_1');
    expect(decoded, isNotNull);
    expect(decoded!.name, '银月');
  });

  test('对话跟着角色一起恢复', () async {
    final card = CharacterCard(id: 'c_chat', name: '阿雨', firstMessage: '下雨了。');
    await src.addCharacter(card);
    final chat = await src.createChat(card);
    expect(src.chatList, hasLength(1));

    final backup = await src.exportBackup();
    await dst.importBackup(backup);

    expect(dst.chatList, hasLength(1));
    expect(dst.chatList.single.id, chat.id);
    expect(dst.chatList.single.characterId, 'c_chat');
    expect(dst.chatList.single.messages.first.content, '下雨了。');
  });

  test('世界书、预设、人格一并恢复', () async {
    await src.addCharacter(CharacterCard(id: 'c2', name: 'B'));
    await src.saveWorld(WorldInfoBook(id: 'w1', name: '王国设定'));
    expect(src.presetList, isNotEmpty);
    expect(src.personaList, isNotEmpty);

    final backup = await src.exportBackup();
    final result = await dst.importBackup(backup);

    expect(result.counts['世界书'], 1);
    expect(dst.worldList.any((w) => w.name == '王国设定'), isTrue);
    expect(dst.presetList, isNotEmpty);
    expect(dst.personaList, isNotEmpty);
  });

  test('按 id 合并：本地独有的角色不会被冲掉', () async {
    await src.addCharacter(CharacterCard(id: 'shared', name: '共享'));
    await dst.addCharacter(CharacterCard(id: 'local_only', name: '本机角色'));
    await dst.addCharacter(CharacterCard(id: 'shared', name: '旧名字'));

    final backup = await src.exportBackup();
    await dst.importBackup(backup);

    expect(dst.characterList.map((c) => c.id), containsAll(<String>['local_only', 'shared']));
    expect(dst.characterById('shared')!.name, '共享', reason: '同 id 应被备份覆盖');
    expect(dst.characterById('local_only')!.name, '本机角色');
  });

  test('坏 JSON 返回失败而不是抛异常', () async {
    final result = await dst.importBackup('{ 这不是 json');
    expect(result.ok, isFalse);
    expect(result.errors, isNotEmpty);
    expect(dst.characterList, isEmpty);
  });

  test('顶层不是对象也返回失败', () async {
    final result = await dst.importBackup('[1, 2, 3]');
    expect(result.ok, isFalse);
    expect(result.errors.first, contains('格式'));
  });

  test('空备份不会报错，只是没有可导入的数据', () async {
    final result = await dst.importBackup('{"version": 2}');
    expect(result.ok, isFalse);
    expect(result.summary, '没有可导入的数据');
  });

  test('备份里带中文不会被编码破坏', () async {
    await src.addCharacter(CharacterCard(id: 'cn', name: '中文名', description: '描述里有「引号」和 emoji 🌙'));
    final backup = await src.exportBackup();
    // 导出走 UTF-8 字节，含中文时长度必须大于字符数
    expect(backup.contains('中文名'), isTrue);

    await dst.importBackup(backup);
    expect(dst.characterList.single.description, '描述里有「引号」和 emoji 🌙');
  });
}
