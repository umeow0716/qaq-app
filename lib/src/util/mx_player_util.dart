import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/ui/other/my_toast.dart';
import 'package:qaq_app/ui/other/route_utils.dart';
import 'package:url_launcher/url_launcher.dart';

class MXPlayerUtil {
  static String mxPlayerFreePackageName = "com.mxtech.videoplayer.ad";
  static String mxPlayerProPackageName = "com.mxtech.videoplayer.pro";

  static Future<bool> _androidLaunch(String url, [String? name]) async {
    AndroidIntent intent;
    intent = AndroidIntent(
      action: 'action_view',
      data: url,
      type: "application/mpegurl",
      arguments: {"title": name ?? "video"},
    );
    try {
      await intent.launch();
    } catch (e) {
      return false;
    }
    return true;
  }

  static Future<bool> _iosLaunch(String url) async {
    try {
      if (Platform.isIOS) {
        final source = Uri.parse(url);
        if (source.scheme != 'https' || source.host != 'istream.ntut.edu.tw') return false;
        final player = Uri(
          scheme: 'vlc-x-callback',
          host: 'x-callback-url',
          path: '/stream',
          queryParameters: {'url': source.toString()},
        );
        return await launchUrl(player, mode: LaunchMode.externalApplication);
      }
      RouteUtils.toWebViewPage(initialUrl: Uri.parse(url));
    } catch (e) {
      return false;
    }
    return true;
  }

  static Future<bool> launch({required String url, String? name}) async {
    bool open = true;
    if (Platform.isAndroid) {
      open = await _androidLaunch(url, name);
    } else {
      open = await _iosLaunch(url);
    }
    if (!open) {
      MyToast.show(R.current.noSupportExternalVideoPlayer);
    }
    return open;
  }
}
