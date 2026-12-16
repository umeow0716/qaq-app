import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qaq_app/src/config/app_config.dart';
import 'package:qaq_app/src/util/desktop_download_actions.dart';
import 'package:qaq_app/src/util/feedback_form_util.dart';
import 'package:qaq_app/src/util/file_action_util.dart';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel(AppConfig.methodChannelName);
  final calls = <MethodCall>[];
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('qaq-actions-');
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'get_feedback_device_info') {
        return {'model': 'Mac16,1', 'system': 'macOS', 'release': '15.2.0'};
      }
      return true;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });

  test('feedback includes the Mac model and macOS version', () async {
    final uri = await FeedbackFormUtil.buildUrl();
    expect(uri.queryParameters['entry.931545544'], 'Mac16,1 / macOS 15.2.0');
  });

  test('preview and share reject missing files and directories before calling AppKit', () async {
    for (final action in [DesktopDownloadAction.preview, DesktopDownloadAction.share]) {
      expect(await performDesktopDownloadAction(directory.path, action), isFalse);
      expect(await performDesktopDownloadAction('${directory.path}/missing', action), isFalse);
    }
    expect(calls, isEmpty);
  });

  test('Mac downloads and schedule exports use the expected AppKit methods', () async {
    final file = await File('${directory.path}/課表 1.qaqschedule').writeAsString('fixture');
    expect(await performDesktopDownloadAction(file.path, DesktopDownloadAction.preview), isTrue);
    expect(await performDesktopDownloadAction(file.path, DesktopDownloadAction.share), isTrue);
    await FileActionUtil.shareFile(file.path, mimeType: 'application/vnd.qaq.schedule');
    expect(calls.map((call) => call.method), ['preview_file', 'share_file', 'share_file']);
    expect(calls.first.arguments, file.path);
    expect(calls[1].arguments['path'], file.path);
    expect(calls.last.arguments['path'], file.path);
  }, skip: !Platform.isMacOS);
}
