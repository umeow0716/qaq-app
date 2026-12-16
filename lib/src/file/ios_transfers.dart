import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:qaq_app/src/config/app_config.dart';
import 'package:qaq_app/src/connector/global_protect/global_protect_routing.dart';
import 'package:qaq_app/src/connector/network.dart';
import 'package:qaq_app/src/file/file_store.dart';
import 'package:qaq_app/src/file/webview_download_filename.dart';
import 'package:qaq_app/src/notifications/notifications.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/src/util/file_utils.dart';

class IosTransfers {
  static const channel = MethodChannel(AppConfig.methodChannelName);
  static final active = ValueNotifier(<String, ({String name, int received, int total})>{});
  static final _reserved = <String, String>{};

  static bool canUseBackgroundSession(Uri url) =>
      url.scheme == 'https' &&
      url.host.isNotEmpty &&
      url.userInfo.isEmpty &&
      !GlobalProtectRouting.requiresStudyRoute(url) &&
      !{GlobalProtectRouting.portalHost, 'app.ntut.edu.tw'}.contains(GlobalProtectRouting.normalizeHost(url.host));

  static Future<bool> enqueue(String url, String folder, String name, String? referer) async {
    final uri = Uri.parse(url);
    if (!canUseBackgroundSession(uri) || (await cookieJar.loadForRequest(uri)).isNotEmpty) return false;
    return await channel.invokeMethod<bool>('download', {
          'url': url,
          'folder': FileStore.folderName(folder),
          'name': sanitizeWebViewDownloadFilename(name.isEmpty ? (uri.pathSegments.lastOrNull ?? '') : name),
          'referer': ?referer,
          'success': R.current.downloadComplete,
          'failure': R.current.downloadError,
        }) ??
        false;
  }

  static void update(String id, String name, int received, int total) {
    final current = active.value[id];
    if (current != null && received > 0 && received < current.received + 131072 && received != total) return;
    active.value = {...active.value, id: (name: name, received: received, total: total)};
  }

  static void remove(String id) {
    active.value = {...active.value}..remove(id);
  }

  static Future<void> begin(String id, String name) async {
    await channel.invokeMethod<bool>('begin_transfer', id);
    update(id, name, 0, -1);
  }

  static Future<void> end(String id) async {
    _reserved.remove(id);
    remove(id);
    await channel.invokeMethod<bool>('end_transfer', id);
  }

  static String reserve(String id, String directory, String name) {
    final safe = sanitizeWebViewDownloadFilename(name);
    var candidate = path.join(directory, safe);
    for (
      var n = 1;
      _reserved.containsValue(candidate) ||
          FileSystemEntity.typeSync(candidate, followLinks: false) != FileSystemEntityType.notFound;
      n++
    ) {
      candidate = path.join(directory, '${path.basenameWithoutExtension(safe)} ($n)${path.extension(safe)}');
    }
    _reserved[id] = candidate;
    return candidate;
  }

  static Future<void> notify(String file) async {
    final message = ReceivedNotification(title: path.basename(file), body: R.current.downloadComplete, payload: null);
    message.payload = jsonEncode({'type': 'download_complete', 'path': file, 'id': message.id});
    await Notifications.instance.showNotification(message);
  }
}

class TransferProgress extends StatelessWidget {
  const TransferProgress({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!Platform.isIOS) return child;
    return Stack(
      children: [
        child,
        Positioned(
          left: 16,
          right: 16,
          top: 4,
          child: SafeArea(
            bottom: false,
            child: IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: IosTransfers.active,
                builder: (context, tasks, _) {
                  if (tasks.isEmpty) return const SizedBox.shrink();
                  final item = tasks.values.last;
                  final fraction = item.total > 0 ? (item.received / item.total).clamp(0.0, 1.0) : null;
                  final amount = fraction == null
                      ? FileUtils.formatBytes(item.received, 1)
                      : '${(fraction * 100).round()}%';
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Material(
                        elevation: 4,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.downloading, size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                  Text(tasks.length > 1 ? '$amount · ×${tasks.length}' : amount),
                                ],
                              ),
                              const SizedBox(height: 6),
                              LinearProgressIndicator(value: fraction),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
