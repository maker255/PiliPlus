import 'dart:io';

import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/app_bar_ani.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory directory;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('player-safe-area-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.video = await Hive.openBox('video');
    GStorage.localCache = await Hive.openBox('localCache');
    await GStorage.setting.put(SettingBoxKey.horizontalScreen, false);
    await GStorage.localCache.put(LocalCacheKey.buvid, 'player-safe-area-test');
  });

  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final previousSetting in [false, true]) {
    testWidgets('安全边距随竖屏全屏状态恢复，旧设置为 $previousSetting', (tester) async {
      await tester.runAsync(
        () => GStorage.setting.put('removeSafeArea', previousSetting),
      );
      final player = PlPlayerController.getInstance()
        ..screenRatio = 16 / 9
        ..isVertical = false;
      final animation = AnimationController(vsync: tester, value: 1);
      addTearDown(() {
        animation.dispose();
        player.playerStatus.value = .paused;
        player.dispose();
      });

      Future<void> pumpControls() => tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 800),
              viewPadding: EdgeInsets.only(left: 24, right: 16),
            ),
            child: Obx(
              () => AppBarAni(
                controller: animation,
                isTop: true,
                isFullScreen: player.isFullScreen.value,
                removeSafeArea: player.removeSafeArea,
                child: const SizedBox(height: 48),
              ),
            ),
          ),
        ),
      );

      await pumpControls();
      expect(find.byType(ViewSafeArea), findsOneWidget);

      await player.triggerFullScreen(inAppFullScreen: true);
      await tester.pump();
      expect(find.byType(ViewSafeArea), findsNothing);

      player
        ..screenRatio = 9 / 16
        ..isVertical = true;
      await pumpControls();
      expect(find.byType(ViewSafeArea), findsOneWidget);

      player.screenRatio = 16 / 9;
      await pumpControls();
      expect(find.byType(ViewSafeArea), findsNothing);

      player.isDesktopPip = true;
      await pumpControls();
      expect(find.byType(ViewSafeArea), findsOneWidget);
      player.isDesktopPip = false;

      await player.triggerFullScreen(status: false);
      await tester.pump();
      expect(find.byType(ViewSafeArea), findsOneWidget);
      expect(GStorage.setting.get('removeSafeArea'), previousSetting);
    });
  }
}
