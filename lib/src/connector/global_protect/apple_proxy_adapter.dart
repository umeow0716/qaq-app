import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:qaq_app/src/config/app_config.dart';

/// Uses URLSession over the GlobalProtect CONNECT listener on iOS and macOS.
class AppleProxyAdapter implements HttpClientAdapter {
  AppleProxyAdapter(this.port);

  static const _channel = MethodChannel(AppConfig.methodChannelName);
  static int _nextRequest = 0;

  final int port;
  final Set<int> _pending = {};
  bool _closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final id = _nextRequest++;
    var cancelled = false;
    if (cancelFuture != null) {
      unawaited(
        cancelFuture.then((_) {
          cancelled = true;
          if (_pending.contains(id)) _cancel(id);
        }),
      );
    }

    void checkCancellation() {
      if (_closed || cancelled) {
        throw DioException.requestCancelled(requestOptions: options, reason: 'Apple proxy request cancelled');
      }
    }

    checkCancellation();
    Uint8List? body;
    if (requestStream != null) {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in requestStream) {
        checkCancellation();
        builder.add(chunk);
      }
      body = builder.takeBytes();
    }
    checkCancellation();

    _pending.add(id);
    try {
      final response = (await _channel.invokeMapMethod<String, dynamic>('vpn_http_request', {
        'id': id,
        'port': port,
        'url': options.uri.toString(),
        'method': options.method,
        'headers': options.headers.map(
          (name, value) => MapEntry(name, value is Iterable ? value.join(', ') : '$value'),
        ),
        'body': body,
        'timeoutMs': options.receiveTimeout?.inMilliseconds,
      }))!;
      final file = File(response['path'] as String);
      final headers = (response['headers'] as Map).map(
        (key, value) => MapEntry((key as String).toLowerCase(), [value as String]),
      );

      Future<void>? deleting;
      Future<void> deleteResponse() => deleting ??= file.delete().then<void>((_) {}, onError: (Object _) {});
      if (_closed || cancelled) {
        await deleteResponse();
        checkCancellation();
      }

      Stream<Uint8List> readResponse() async* {
        try {
          yield* file.openRead().map((chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
        } finally {
          await deleteResponse();
        }
      }

      // URLSession decodes compressed responses before writing them to disk.
      if (headers.remove(Headers.contentEncodingHeader) != null && options.method != 'HEAD') {
        headers.remove(Headers.contentLengthHeader);
      }
      return ResponseBody(
        readResponse(),
        response['status'] as int,
        headers: headers,
        onClose: () => unawaited(deleteResponse()),
      );
    } on PlatformException catch (error) {
      checkCancellation();
      final timeout = options.receiveTimeout;
      if (error.code == 'VPN_HTTP_TIMEOUT' && timeout != null) {
        throw DioException.receiveTimeout(timeout: timeout, requestOptions: options, error: error);
      }
      throw DioException.connectionError(requestOptions: options, reason: error.message ?? error.code, error: error);
    } finally {
      _pending.remove(id);
    }
  }

  void _cancel(int id) {
    unawaited(_channel.invokeMethod<void>('cancel_vpn_http_request', id).catchError((Object _) {}));
  }

  @override
  void close({bool force = false}) {
    _closed = true;
    if (force) {
      for (final id in _pending) {
        _cancel(id);
      }
    }
  }
}
