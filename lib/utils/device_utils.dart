import 'dart:io' show Platform, exit;

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/utils/android/bindings.g.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, Size;

abstract final class DeviceUtils {
  static final int sdkInt = AndroidHelper.sdkInt();
  /// 真实设备型号（仅移动端采集，桌面端留空，避免传字面量 'android' 触发推荐降级）
  static String deviceModel = '';
  /// 设备基带/系统构建标识，用于本地按官方算法派生 fp_local
  static String deviceBand = '';
  /// 单次启动内稳定的 8 位十六进制 session_id
  static final String sessionId = IdUtils.genSessionId();
  static String get appUserAgent => deviceModel.isEmpty
      ? Constants.userAgentApp
      : Constants.buildUserAgentApp(deviceModel);

  static Future<void> initDeviceInfo() async {
    try {
      if (Platform.isAndroid) {
        final info = await DeviceInfoPlugin().androidInfo;
        final model = info.model.trim();
        if (model.isNotEmpty && model.toLowerCase() != 'android') {
          deviceModel = model;
        }
        deviceBand = info.id;
      } else if (Platform.isIOS) {
        final info = await DeviceInfoPlugin().iosInfo;
        final machine = info.utsname.machine.trim();
        if (machine.isNotEmpty) {
          deviceModel = machine;
        }
        deviceBand = info.systemVersion;
      }
    } catch (_) {}
  }
  static bool get isTablet {
    return size.shortestSide >= 600;
  }

  static Size get size {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    return view.physicalSize / view.devicePixelRatio;
  }

  static String get platformName => PlatformUtils.isDesktop
      ? 'desktop'
      : isTablet
      ? 'pad'
      : 'phone';
}
