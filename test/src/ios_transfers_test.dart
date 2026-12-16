import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:qaq_app/src/file/file_store.dart';
import 'package:qaq_app/src/file/ios_transfers.dart';
import 'package:qaq_app/src/util/feedback_form_util.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  setUp(() {
    messenger.setMockMethodCallHandler(IosTransfers.channel, (call) async {
      if (call.method == 'get_feedback_device_info') {
        return {'model': 'iPad16,3', 'system': 'iPadOS', 'release': '17.5'};
      }
      return true;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(IosTransfers.channel, null));

  test('feedback uses the native system name', () async {
    final uri = await FeedbackFormUtil.buildUrl();
    expect(uri.queryParameters['entry.931545544'], 'iPad16,3 / iPadOS 17.5');
  });

  test('study, portal, blob and insecure URLs keep the original transport', () {
    for (final url in [
      'https://istudy.ntut.edu.tw/a',
      'https://istudycloud.ntut.edu.tw/a',
      'https://postman.ntut.edu.tw/a',
      'https://nportal.ntut.edu.tw/a',
      'https://app.ntut.edu.tw/a',
      'blob:https://example.org/1',
      'http://example.org/file',
    ]) {
      expect(IosTransfers.canUseBackgroundSession(Uri.parse(url)), isFalse, reason: url);
    }
    expect(IosTransfers.canUseBackgroundSession(Uri.parse('https://example.org/file.pdf')), isTrue);
  });

  test('folder paths preserve course subfolders and stay inside the download root', () {
    expect(FileStore.folderName('Physics/video'), path.join('Physics', 'video'));
    expect(path.isAbsolute(FileStore.folderName('/tmp')), isFalse);
    expect(path.split(FileStore.folderName('../../notes')), isNot(contains('..')));
    expect(FileStore.folderName(''), isNotEmpty);
  });

  test('concurrent downloads reserve different names and release progress on completion', () async {
    final dir = await Directory.systemTemp.createTemp('qaq-files-');
    addTearDown(() => dir.delete(recursive: true));
    await File(path.join(dir.path, 'notes.pdf')).writeAsString('original');
    await IosTransfers.begin('a', 'notes.pdf');
    IosTransfers.update('a', 'notes.pdf', 100, 100);
    expect(IosTransfers.active.value['a']?.received, 100);
    expect(path.basename(IosTransfers.reserve('a', dir.path, 'notes.pdf')), 'notes (1).pdf');
    expect(path.basename(IosTransfers.reserve('b', dir.path, 'notes.pdf')), 'notes (2).pdf');
    await IosTransfers.end('a');
    expect(IosTransfers.active.value, isEmpty);
    expect(path.basename(IosTransfers.reserve('c', dir.path, 'notes.pdf')), 'notes (1).pdf');
    await IosTransfers.end('b');
    await IosTransfers.end('c');
  });
}
