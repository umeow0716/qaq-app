import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:qaq_app/src/config/app_config.dart';
import 'package:url_launcher/url_launcher.dart';

enum DesktopDownloadAction { reveal, open, preview, share }

Future<bool> performDesktopDownloadAction(String filePath, DesktopDownloadAction action) async {
  if (!path.isAbsolute(filePath) ||
      await FileSystemEntity.type(filePath, followLinks: false) != FileSystemEntityType.file) {
    return false;
  }

  if (action == DesktopDownloadAction.preview || action == DesktopDownloadAction.share) {
    if (!Platform.isMacOS) return false;
    const channel = MethodChannel(AppConfig.methodChannelName);
    return await (action == DesktopDownloadAction.preview
            ? channel.invokeMethod<bool>('preview_file', filePath)
            : channel.invokeMethod<bool>('share_file', {'path': filePath})) ??
        false;
  }

  final uri = Uri.file(filePath, windows: Platform.isWindows);
  if (action == DesktopDownloadAction.open) {
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  if (Platform.isMacOS) {
    const channel = MethodChannel(AppConfig.methodChannelName);
    await channel.invokeMethod<void>('reveal_download', filePath);
    return true;
  }

  if (Platform.isWindows) {
    final result = await Process.run('explorer.exe', ['/select,', filePath]);
    // Explorer can return 1 after delegating the request to the shell.
    return result.exitCode == 0 || result.exitCode == 1;
  }

  if (Platform.isLinux) {
    try {
      final result = await Process.run('gdbus', [
        'call',
        '--session',
        '--dest',
        'org.freedesktop.FileManager1',
        '--object-path',
        '/org/freedesktop/FileManager1',
        '--method',
        'org.freedesktop.FileManager1.ShowItems',
        jsonEncode([uri.toString()]),
        '',
      ]);
      if (result.exitCode == 0) return true;
    } on ProcessException {
      // Minimal desktop installations can lack gdbus.
    }
    return launchUrl(Uri.directory(path.dirname(filePath)), mode: LaunchMode.externalApplication);
  }

  return false;
}
