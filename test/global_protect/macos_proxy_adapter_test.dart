import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qaq_app/src/config/app_config.dart';
import 'package:qaq_app/src/connector/global_protect/macos_proxy_adapter.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(AppConfig.methodChannelName);

  test('native VPN responses retain redirect headers and release the temporary body', () async {
    final directory = await Directory.systemTemp.createTemp('qaq_vpn_response');
    addTearDown(() => directory.delete(recursive: true));
    final file = await File('${directory.path}/response').writeAsString('redirect body');
    final messenger = binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'vpn_http_request');
      expect(call.arguments['port'], 12345);
      expect(call.arguments['method'], 'POST');
      expect(utf8.decode(call.arguments['body'] as List<int>), 'code=test');
      return {
        'path': file.path,
        'status': 307,
        'headers': {'Location': 'https://istudy.ntut.edu.tw/next'},
      };
    });
    final adapter = MacOSProxyAdapter(12345);
    addTearDown(adapter.close);
    final response = await adapter.fetch(
      RequestOptions(path: 'https://istudy.ntut.edu.tw/', method: 'POST'),
      Stream.value(utf8.encode('code=test')),
      null,
    );

    expect(response.statusCode, 307);
    expect(response.headers['location'], ['https://istudy.ntut.edu.tw/next']);
    expect(await utf8.decoder.bind(response.stream).join(), 'redirect body');
    expect(await file.exists(), isFalse);
  });
}
