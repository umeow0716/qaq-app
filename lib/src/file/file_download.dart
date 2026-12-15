import 'dart:convert';
import 'dart:io';
import 'ios_transfers.dart';
import 'webview_download_filename.dart';

import 'package:qaq_app/debug/log/log.dart';
import 'package:qaq_app/src/connector/network.dart';
import 'package:qaq_app/src/notifications/notifications.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/src/util/file_utils.dart';
import 'package:qaq_app/ui/other/msg_dialog.dart';

import 'file_store.dart';

class FileDownload {
  static Future<void> download(String url, String dirName, [String name = "", String? referer]) async {
    final path = await FileStore.getDownloadDir(dirName);
    if (Platform.isIOS && await IosTransfers.enqueue(url, dirName, name, referer)) return;
    final transfer = 'dio-${DateTime.now().microsecondsSinceEpoch}';
    String? realFileName;
    String? fileExtension = "";
    referer = referer ?? url;
    Log.d("file download \n url: $url \n referer: $referer");
    final value = ReceivedNotification(title: name, body: R.current.prepareDownload, payload: null); //通知窗訊息
    final cancelToken = CancelToken();
    if (Platform.isIOS) {
      await IosTransfers.begin(transfer, name);
    } else {
      await Notifications.instance.showIndeterminateProgressNotification(value);
    }
    value.title = name;

    int nowSize = 0;
    onReceiveProgress(int count, int total) {
      if (Platform.isIOS) {
        IosTransfers.update(transfer, realFileName ?? name, count, total);
        return;
      }
      value.body = FileUtils.formatBytes(count, 2);
      if ((nowSize + 1024 * 128) > count && nowSize != 0) {
        return;
      }
      nowSize = count;
      if (count < total) {
        Notifications.instance.showProgressNotification(value, 100, (count * 100 / total).round()); //顯示下載進度
      } else {
        Notifications.instance.showIndeterminateProgressNotification(value);
      }
    }

    // This flag is used to prevent the dialog from being displayed multiple times.
    bool hasError = false;
    try {
      await dio.download(
        url,
        (responseHeaders) {
          final Map<String, List<String>> headers = responseHeaders.map;
          if (headers.containsKey("content-disposition")) {
            final name = headers["content-disposition"];
            final exp = RegExp("['|\"](?<name>.+)['|\"]");
            final matches = name != null ? exp.firstMatch(name[0]) : null;
            realFileName = matches?.group(1);
          } else if (headers.containsKey("content-type")) {
            final name = headers["content-type"];
            if (name?[0].toLowerCase().contains("pdf") == true) {
              realFileName = '.pdf';
            }
          }
          if (!name.contains(".")) {
            if (realFileName != null) {
              fileExtension = realFileName?.split(".").reversed.toList()[0];
              realFileName = "$name.$fileExtension";
            } else {
              final maybeName = url.split("/").toList().last;
              if (maybeName.contains(".")) {
                fileExtension = maybeName.split(".").toList().last;
                realFileName = "$name.$fileExtension";
              }
            }
          } else {
            final List<String> s = name.split(".");
            s.removeLast();
            if (realFileName != null && realFileName?.contains(".") == true) {
              realFileName = '${s.join()}.${realFileName?.split(".").last ?? ""}';
            }
          }
          realFileName = realFileName ?? name;
          if (Platform.isIOS) {
            final file = IosTransfers.reserve(transfer, path, realFileName!);
            realFileName = file.split('/').last;
            return file;
          }
          realFileName = sanitizeWebViewDownloadFilename(realFileName!);
          return "$path/$realFileName";
        },
        onReceiveProgress: onReceiveProgress,
        cancelToken: cancelToken,
        options: Options(receiveTimeout: Duration.zero, headers: {"referer": referer}),
      );
    } catch (onError) {
      hasError = true;
      Log.d(onError.toString());
      await Future.delayed(const Duration(milliseconds: 100));
      Notifications.instance.cancelNotification(value.id);

      value.body = R.current.downloadError;
      value.id = Notifications.instance.notificationId;
      value.payload = json.encode({"type": "download_fail", "id": value.id});

      await Notifications.instance.showNotification(value);
      MsgDialog(
        MsgDialogParameter(
          desc: realFileName,
          title: R.current.downloadError,
          removeCancelButton: true,
          dialogType: DialogType.warning,
        ),
      ).show();
    } finally {
      if (Platform.isIOS) await IosTransfers.end(transfer);
    }

    if (!hasError) {
      await Notifications.instance.cancelNotification(value.id);
      value.body = R.current.downloadComplete;
      value.id = Notifications.instance.notificationId;
      value.payload = json.encode({"type": "download_complete", "path": '$path/$realFileName', "id": value.id});
      await Notifications.instance.showNotification(value);
      MsgDialog(
        MsgDialogParameter(
          desc: realFileName,
          title: R.current.downloadComplete,
          removeCancelButton: true,
          dialogType: DialogType.success,
        ),
      ).show();
    }
  }
}
