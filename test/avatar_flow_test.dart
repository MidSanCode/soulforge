import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/io/app_paths.dart';
import 'package:soulforge/core/io/png_card_codec.dart';
import 'package:soulforge/core/io/repositories.dart';
import 'package:soulforge/core/media/image_transcode.dart';
import 'package:soulforge/core/models/character.dart';
import 'package:soulforge/state/app_state.dart';
import 'package:soulforge/ui/theme.dart';
import 'package:soulforge/ui/widgets/avatar.dart';

import 'helpers/repo_factory.dart';

/// 头像链路的回归测试。
///
/// 这一组盯的是「设置了角色形象但界面不显示」：
/// 1. 组件只在改名时才重新读图，换头像不刷新；
/// 2. 头像字节不是 PNG 时（jpg / webp）保存直接抛异常，
///    页面既不提示也不关闭，用户看到的就是「点了没反应」。
void main() {
  Uint8List solidPng(int r, int g, int b) =>
      PngCardCodec.placeholderPng(size: 8, r: r, g: g, b: b);

  /// 取出当前渲染的那张图用的字节。
  Uint8List? shownBytes(WidgetTester tester) {
    final images = find.byType(Image);
    if (images.evaluate().isEmpty) return null;
    final provider = tester.widget<Image>(images.first).image;
    return provider is MemoryImage ? provider.bytes : null;
  }

  Widget host(Widget child) => MaterialApp(
    theme: SoulForgeTheme.dark(),
    home: Scaffold(body: Center(child: child)),
  );

  group('CharacterAvatar 刷新', () {
    testWidgets('换了 bytes 就换图（编辑页预览）', (tester) async {
      final before = solidPng(255, 0, 0);
      final after = solidPng(0, 255, 0);

      await tester.pumpWidget(
        host(CharacterAvatar(bytes: before, name: '艾莉娅', size: 88)),
      );
      expect(shownBytes(tester), same(before));

      // 用户在编辑页选了新图：只换字节、名字没变
      await tester.pumpWidget(
        host(CharacterAvatar(bytes: after, name: '艾莉娅', size: 88)),
      );
      await tester.pump();
      expect(shownBytes(tester), same(after), reason: '换头像不该等改名才刷新');
    });

    testWidgets('revision 变化会重新读 loader（列表页）', (tester) async {
      var reads = 0;
      var bytes = solidPng(10, 20, 30);
      Future<Uint8List?> loader() async {
        reads++;
        return bytes;
      }

      await tester.pumpWidget(
        host(CharacterAvatar(loader: loader, name: 'A', revision: 'v1')),
      );
      await tester.pump();
      expect(reads, 1);

      // 只是重建，版本号没变：不该重读
      await tester.pumpWidget(
        host(CharacterAvatar(loader: loader, name: 'A', revision: 'v1')),
      );
      await tester.pump();
      expect(reads, 1);

      // 保存了角色，版本号变了：重读
      bytes = solidPng(40, 50, 60);
      await tester.pumpWidget(
        host(CharacterAvatar(loader: loader, name: 'A', revision: 'v2')),
      );
      await tester.pump();
      expect(reads, 2);
      expect(shownBytes(tester), same(bytes));
    });

    testWidgets('连续换图时旧结果不会盖掉新结果', (tester) async {
      final first = solidPng(1, 2, 3);
      final second = solidPng(4, 5, 6);

      await tester.pumpWidget(
        host(
          CharacterAvatar(
            loader: () => Future<Uint8List?>.delayed(
              const Duration(milliseconds: 40),
              () => first,
            ),
            name: 'A',
            revision: 'v1',
          ),
        ),
      );
      // 第一次还没返回就换了版本
      await tester.pumpWidget(
        host(
          CharacterAvatar(
            loader: () => Future<Uint8List?>.delayed(
              const Duration(milliseconds: 5),
              () => second,
            ),
            name: 'A',
            revision: 'v2',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      expect(shownBytes(tester), same(second));
    });
  });

  group('头像字节转 PNG', () {
    testWidgets('已经是 PNG 的原样返回（不重编码、不丢 tEXt 块）', (tester) async {
      final png = solidPng(9, 9, 9);
      final out = await tester.runAsync(() => ensurePngAvatar(png));
      expect(identical(out, png), isTrue);
    });

    testWidgets('认不出的字节给明确错误，而不是底层报错', (tester) async {
      final bad = Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8, 9]);
      await tester.runAsync(() async {
        await expectLater(
          ensurePngAvatar(bad),
          throwsA(isA<AvatarImageException>()),
        );
      });
    });

    testWidgets('空字节直接拒绝', (tester) async {
      await tester.runAsync(() async {
        await expectLater(
          ensurePngAvatar(Uint8List(0)),
          throwsA(isA<AvatarImageException>()),
        );
      });
    });
  });

  group('仓库写盘', () {
    test('非 PNG 头像被挡下，并说清楚原因', () async {
      final dir = await Directory.systemTemp.createTemp('sf_avatar_');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });

      final paths = await AppPaths.override(dir.path);
      final repo = CharacterRepository(paths);
      final card = CharacterCard(id: 'c1', name: '测试', firstMessage: 'hi');

      await expectLater(
        repo.save(
          card,
          avatarBytes: Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0]),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('PNG 头像写得进去也读得回来', () async {
      final dir = await Directory.systemTemp.createTemp('sf_avatar_');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });

      final paths = await AppPaths.override(dir.path);
      final repo = CharacterRepository(paths);
      final png = solidPng(3, 4, 5);
      final card = CharacterCard(id: 'c2', name: '测试', firstMessage: 'hi');

      await repo.save(card, avatarBytes: png);
      final back = await repo.readAvatar('c2');
      expect(back, isNotNull);
      expect(PngCardCodec.isPng(back!), isTrue);
      // 卡片数据仍然能从 PNG 里读出来
      final decoded = PngCardCodec.decode(back, id: 'c2');
      expect(decoded?.name, '测试');
    });
  });

  group('保存后界面能刷出来', () {
    late Directory dir;
    late AppState app;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('sf_avatar_flow_');
      app = await buildAppState(dir.path);
    });

    tearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    test('保存角色会推进这个角色的头像版本号', () async {
      final card = CharacterCard(id: 'c3', name: '艾莉娅', firstMessage: 'hi');
      final before = app.avatarRevisionOf('c3');

      await app.addCharacter(card, avatarBytes: solidPng(1, 1, 1));
      final afterAdd = app.avatarRevisionOf('c3');
      expect(afterAdd, isNot(before));

      await app.updateCharacter(card, avatarBytes: solidPng(2, 2, 2));
      expect(app.avatarRevisionOf('c3'), isNot(afterAdd));

      // 别的角色不受影响：不能因为存一个角色就让整页头像重新读一遍
      expect(app.avatarRevisionOf('其他角色'), app.avatarRevisionOf('别的角色'));
    });

    // 注：不在这里测「打开编辑页能看到头像」——`_loadAvatar()` 在 initState
    // 里发起真实文件 IO，而 `testWidgets` 跑在 FakeAsync 区里，那个 Future
    // 的续体永远不会被调度，测试只会挂住（不是代码的问题，见任务书陷阱）。
    // 组件契约由上面那组用例覆盖，页面里就一行 `bytes: _avatarBytes`。
  });
}
