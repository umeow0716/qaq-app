import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qaq_app/src/config/app_config.dart';
import 'package:qaq_app/src/connector/global_protect/apple_proxy_adapter.dart';
import 'package:qaq_app/src/connector/global_protect/global_protect_app_session.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(AppConfig.methodChannelName);

  test('iOS and macOS use the same native VPN transport while Android keeps its direct client', () {
    for (final platform in ['ios', 'macos']) {
      final adapter = vpnProxyAdapterFactory(platform)!(12345);
      addTearDown(adapter.close);
      expect(adapter, isA<AppleProxyAdapter>().having((a) => a.port, 'port', 12345));
    }
    expect(vpnProxyAdapterFactory('android'), isNull);
  });

  test('cancelling an iOS request cancels its native URLSession task', () async {
    final messenger = binding.defaultBinaryMessenger;
    final started = Completer<int>();
    final response = Completer<Object?>();
    final cancelled = Completer<void>();
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'vpn_http_request') {
        started.complete(call.arguments['id'] as int);
        return response.future;
      }
      expect(call.method, 'cancel_vpn_http_request');
      expect(call.arguments, await started.future);
      response.completeError(PlatformException(code: 'VPN_HTTP_FAILED'));
      return null;
    });
    final adapter = vpnProxyAdapterFactory('ios')!(12345);
    addTearDown(adapter.close);
    final request = adapter.fetch(RequestOptions(path: 'https://localhost/'), null, cancelled.future);
    await started.future;
    cancelled.complete();
    await expectLater(request, throwsA(isA<DioException>().having((e) => e.type, 'type', DioExceptionType.cancel)));
  });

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
    final adapter = AppleProxyAdapter(12345);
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
