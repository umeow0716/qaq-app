import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:qaq_app/src/file/webview_download_filename.dart';

class FileStore {
  static Future<String>? _iosRoot;

  static Future<String> findLocalPath() async {
    if (Platform.isIOS) return _iosRoot ??= _prepareIosRoot();
    final external = Platform.isAndroid ? await getExternalStorageDirectory() : null;
    final base = external ?? await getApplicationSupportDirectory();
    return (await Directory(path.join(base.path, 'QAQ')).create(recursive: true)).path;
  }

  static Future<String> _prepareIosRoot() async {
    final documents = await getApplicationDocumentsDirectory();
    final support = await getApplicationSupportDirectory();
    final old = Directory(path.join(support.path, 'QAQ'));
    final root = Directory(path.join(documents.path, 'QAQ'));
    if (await old.exists() && !await root.exists()) await old.rename(root.path);
    return (await root.create(recursive: true)).path;
  }

  static String folderName(String name) {
    final parts = name.split('/').where((part) => part.isNotEmpty).map(sanitizeWebViewDownloadFilename);
    return parts.isEmpty ? 'Downloads' : path.joinAll(parts);
  }

  static Future<String> getDownloadDir(String name) async {
    final root = await findLocalPath();
    final directory = Directory(path.join(root, folderName(name)));
    await directory.create(recursive: true);
    return directory.path;
  }
}
