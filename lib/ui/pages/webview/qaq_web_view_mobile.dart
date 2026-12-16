import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:qaq_app/src/file/file_store.dart';
import 'package:qaq_app/src/file/ios_transfers.dart';
import 'package:qaq_app/src/util/file_action_util.dart';
import 'package:webview_all/webview_all.dart' as wk;
import 'package:qaq_app/src/connector/global_protect/global_protect_debug.dart';
import 'package:qaq_app/src/connector/global_protect/global_protect_download_relay.dart';
import 'package:qaq_app/src/connector/global_protect/global_protect_proxy.dart';
import 'package:qaq_app/src/connector/global_protect/global_protect_webview_runtime.dart';
import 'package:qaq_app/src/connector/ischool_plus_access_guard.dart';
import 'package:qaq_app/src/connector/network.dart';
import 'package:qaq_app/src/connector/ntut_connector.dart';
import 'package:qaq_app/src/connector/web_view_cookie_store.dart';
import 'package:qaq_app/src/connector/web_view_file_transfer.dart';
import 'package:qaq_app/src/file/webview_blob_download.dart';
import 'package:qaq_app/src/file/webview_download_filename.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/ui/other/my_toast.dart';
import 'package:qaq_app/ui/pages/webview/istudy_mooc_layout_fix.dart';
import 'package:qaq_app/ui/pages/webview/qaq_android_navigation_delegate.dart';
import 'package:qaq_app/ui/pages/webview/web_view_button_bar.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

class QAQWebViewMobile extends StatefulWidget {
  const QAQWebViewMobile({super.key, required this.initialUrl, this.title});

  final Uri initialUrl;
  final String? title;

  @override
  State<QAQWebViewMobile> createState() => _QAQWebViewMobileState();
}

class _QAQWebViewMobileState extends State<QAQWebViewMobile> {
  // Android needs its DownloadListener. Apple platforms use WKDownload.
  late final WebViewController _android;
  wk.WebViewController? _webkit;

  Future<void> _loadRequest(Uri url) => _webkit?.loadRequest(url) ?? _android.loadRequest(url);
  Future<void> _loadHtml(String html) => _webkit?.loadHtmlString(html) ?? _android.loadHtmlString(html);
  late final Future<void> _initialLoadFuture;
  bool _vpnProxyEnabled = false;
  final Map<String, _AndroidBlobDownloadSession> _blobDownloads = <String, _AndroidBlobDownloadSession>{};
  Future<void> _blobDownloadMessageQueue = Future<void>.value();
  var _blobDownloadSequence = 0;

  final progress = ValueNotifier(0.0);
  final _iosTransfers = <String, String>{};

  @override
  void initState() {
    super.initState();
    _initialLoadFuture = _prepareAndLoadInitialContent();
  }

  @override
  void dispose() {
    if (_vpnProxyEnabled) {
      unawaited(_clearWebViewProxy());
    }
    for (final session in _blobDownloads.values) {
      final token = session.nativeToken;
      if (token != null) unawaited(WebViewFileTransfer.abortBlobDownload(token));
    }
    _blobDownloads.clear();
    if (_webkit case final controller?) unawaited(controller.setDownloadDelegate(null));
    for (final id in _iosTransfers.keys) {
      unawaited(IosTransfers.end(id));
    }
    _iosTransfers.clear();
    progress.dispose();
    super.dispose();
  }

  Future<void> _prepareAndLoadInitialContent() async {
    if (Platform.isIOS) {
      final controller = _webkit = wk.WebViewController();
      await controller.setJavaScriptMode(wk.JavaScriptMode.unrestricted);
      await controller.setNavigationDelegate(
        wk.NavigationDelegate(
          onProgress: _onProgressChanged,
          onNavigationRequest: (request) async {
            final decision = await _onNavigationRequest(
              NavigationRequest(url: request.url, isMainFrame: request.isMainFrame),
            );
            return decision == NavigationDecision.navigate
                ? wk.NavigationDecision.navigate
                : wk.NavigationDecision.prevent;
          },
          onPageStarted: _onPageStarted,
          onPageFinished: (url) => unawaited(_onPageFinished(url)),
        ),
      );
      if (!mounted) return;
      await controller.setDownloadDelegate(_iosDownloads());
    } else {
      _android = WebViewController();
      await _android.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _android.setNavigationDelegate(_createNavigationDelegate());
      await _configurePlatformFilePicker();
      await _configureBlobDownloadChannel();
    }
    if (!mounted) return;
    final content = await _prepareInitialContent();
    if (!mounted) return;
    final initialUrl = content.initialUrl;
    if (initialUrl != null) {
      await _loadRequest(initialUrl);
      return;
    }

    await _loadHtml(content.initialData ?? '');
  }

  Future<_InitialWebViewContent> _prepareInitialContent() async {
    await setInitialCookies();

    // Direct iStudy URLs still need a routing preflight before their first load.
    // SSO/portal redirects are handled by _onNavigationRequest.
    if (!IStudyAccessGuard.isIStudyUri(widget.initialUrl)) {
      return _InitialWebViewContent.url(widget.initialUrl);
    }

    final route = await IStudyAccessGuard.route();
    GlobalProtectDebug.log('direct iStudy initial URL route=${route.name}');
    switch (route) {
      case IStudyAccessRoute.direct:
        return _InitialWebViewContent.url(widget.initialUrl);
      case IStudyAccessRoute.blocked:
        return _InitialWebViewContent.html(IStudyAccessGuard.blockedHtml);
      case IStudyAccessRoute.vpn:
        try {
          await _enableWebViewProxy();
          return _InitialWebViewContent.url(widget.initialUrl);
        } catch (error, stackTrace) {
          GlobalProtectDebug.error('initial WebView GP setup', error, stackTrace);
          return _InitialWebViewContent.html(IStudyAccessGuard.vpnFailedHtml(error));
        }
    }
  }

  Future<void> setInitialCookies() async {
    await WebViewCookieStore.clearAll();

    final portalUrl = Uri.parse(NTUTConnector.host);

    await _setCookiesForUri(portalUrl);

    if (widget.initialUrl.host != portalUrl.host) {
      await _setCookiesForUri(widget.initialUrl);
    }
  }

  Future<void> _setCookiesForUri(Uri uri) async {
    final cookies = await cookieJar.loadForRequest(uri);
    for (final cookie in cookies) {
      await WebViewCookieStore.setCookie(url: uri, cookie: cookie);
    }
  }

  void _onProgressChanged(int webViewProgress) {
    if (!mounted) return;
    progress.value = webViewProgress / 100.0;
  }

  NavigationDelegate _createNavigationDelegate() {
    return NavigationDelegate.fromPlatform(
      QAQAndroidNavigationDelegate(
        onDownloadStart: (url, userAgent, contentDisposition, mimeType, contentLength) {
          unawaited(
            _handleDownload(
              url: url,
              userAgent: userAgent,
              contentDisposition: contentDisposition,
              mimeType: mimeType,
              contentLength: contentLength,
            ),
          );
        },
      ),
      onProgress: _onProgressChanged,
      onNavigationRequest: _onNavigationRequest,
      onPageStarted: _onPageStarted,
      onPageFinished: (url) => unawaited(_onPageFinished(url)),
    );
  }

  wk.WebViewDownloadDelegate _iosDownloads() => wk.WebViewDownloadDelegate(
    onDownloadRequest: (request) async {
      if (!mounted) return const wk.WebViewDownloadDecision.cancel();
      final name = sanitizeWebViewDownloadFilename(request.suggestedFilename ?? 'download');
      final directory = await FileStore.getDownloadDir('Web');
      if (!mounted) return const wk.WebViewDownloadDecision.cancel();
      await IosTransfers.begin(request.id, name);
      if (!mounted) {
        await IosTransfers.end(request.id);
        return const wk.WebViewDownloadDecision.cancel();
      }
      _iosTransfers[request.id] = name;
      return wk.WebViewDownloadDecision.saveToFile(IosTransfers.reserve(request.id, directory, name));
    },
    onDownloadProgress: (event) {
      final name = _iosTransfers[event.id];
      if (name != null) IosTransfers.update(event.id, name, event.bytesReceived, event.totalBytes ?? -1);
    },
    onDownloadResult: (result) {
      _iosTransfers.remove(result.id);
      unawaited(IosTransfers.end(result.id));
      if (!mounted) return;
      final file = result.path;
      if (result.status == wk.WebViewDownloadStatus.completed && file != null) {
        unawaited(IosTransfers.notify(file));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${path.basename(file)} ${R.current.downloadComplete}'),
            action: SnackBarAction(
              label: R.current.share,
              onPressed: () async {
                try {
                  await FileActionUtil.shareFile(file);
                } catch (_) {
                  MyToast.show(R.current.downloadActionFailed);
                }
              },
            ),
          ),
        );
      } else if (result.status == wk.WebViewDownloadStatus.failed) {
        MyToast.show(R.current.downloadError);
      }
    },
  );

  Future<void> _configurePlatformFilePicker() async {
    if (!Platform.isAndroid) return;
    final platformController = _android.platform;
    if (platformController is! AndroidWebViewController) return;

    await platformController.setOnShowFileSelector(
      (params) => WebViewFileTransfer.pickSystemFiles(
        acceptTypes: params.acceptTypes,
        mode: params.mode.name,
        capture: params.isCaptureEnabled,
        filenameHint: params.filenameHint,
      ),
    );
  }

  Future<void> _configureBlobDownloadChannel() async {
    if (!Platform.isAndroid) return;
    await _android.addJavaScriptChannel(
      webViewBlobDownloadJavaScriptChannel,
      onMessageReceived: (message) {
        _blobDownloadMessageQueue = _blobDownloadMessageQueue.then((_) async {
          try {
            await _handleBlobDownloadMessage(message.message);
          } catch (error, stackTrace) {
            GlobalProtectDebug.error('Android WebView blob download message', error, stackTrace);
          }
        });
      },
    );
  }

  Future<void> _startAndroidBlobDownload({
    required String url,
    required String contentDisposition,
    required String mimeType,
    required int contentLength,
    String? filenameHint,
  }) async {
    final requestId = 'android-blob-${DateTime.now().microsecondsSinceEpoch}-${++_blobDownloadSequence}';
    _blobDownloads[requestId] = _AndroidBlobDownloadSession(
      sourceUrl: url,
      contentDisposition: contentDisposition,
      mimeType: mimeType,
      contentLength: contentLength,
      filenameHint: filenameHint,
    );

    try {
      await _android.runJavaScript(buildWebViewBlobDownloadScript(requestId: requestId, blobUrl: url));
      GlobalProtectDebug.log('Android WebView blob download requested id=$requestId');
    } catch (error, stackTrace) {
      _blobDownloads.remove(requestId);
      GlobalProtectDebug.error('Android WebView blob extraction', error, stackTrace);
    }
  }

  Future<void> _handleBlobDownloadMessage(String rawMessage) async {
    final message = decodeWebViewBlobDownloadMessage(rawMessage);
    if (message == null) return;

    final requestId = message['requestId'] as String?;
    final type = message['type'] as String?;
    if (requestId == null || type == null) return;

    final session = _blobDownloads[requestId];
    if (session == null) return;

    try {
      switch (type) {
        case 'start':
          final reportedMimeType = message['mimeType'] as String?;
          final reportedFilenameHint = message['filenameHint'] as String?;
          final total = (message['total'] as num?)?.toInt() ?? session.contentLength;
          final selectedFilenameHint = reportedFilenameHint?.trim().isNotEmpty == true
              ? sanitizeWebViewDownloadFilename(reportedFilenameHint!)
              : session.filenameHint;
          session.nativeToken = await WebViewFileTransfer.beginBlobDownload(
            sourceUrl: session.sourceUrl,
            contentDisposition: session.contentDisposition,
            mimeType: reportedMimeType?.isNotEmpty == true ? reportedMimeType! : session.mimeType,
            totalBytes: total,
            filenameHint: selectedFilenameHint,
          );
          GlobalProtectDebug.log(
            'Android WebView blob download started bytes=$total '
            'filename=${selectedFilenameHint ?? '<fallback>'}',
          );
          break;
        case 'chunk':
          final token = session.nativeToken;
          final encoded = message['data'] as String?;
          if (token == null || encoded == null) {
            throw StateError('Blob chunk arrived before Android destination creation.');
          }
          final bytes = base64Decode(encoded);
          await WebViewFileTransfer.appendBlobDownloadChunk(token: token, bytes: bytes);
          session.receivedBytes += bytes.length;
          break;
        case 'done':
          final token = session.nativeToken;
          if (token == null) {
            throw StateError('Blob download completed before Android destination creation.');
          }
          final completed = await WebViewFileTransfer.finishBlobDownload(
            token,
            completionTitle: R.current.downloadComplete,
          );
          _blobDownloads.remove(requestId);
          MyToast.show('${completed.filename} ${R.current.downloadComplete}');
          GlobalProtectDebug.log(
            'Android WebView blob download completed bytes=${completed.bytes} uri=${completed.uri}',
          );
          break;
        case 'error':
          final token = session.nativeToken;
          if (token != null) await WebViewFileTransfer.abortBlobDownload(token);
          _blobDownloads.remove(requestId);
          GlobalProtectDebug.log('Android WebView blob download failed: ${message['message']}');
          break;
      }
    } catch (error, stackTrace) {
      MyToast.show(R.current.downloadError);
      GlobalProtectDebug.error('Android WebView blob download finalize', error, stackTrace);
      final token = session.nativeToken;
      if (token != null) await WebViewFileTransfer.abortBlobDownload(token);
      _blobDownloads.remove(requestId);
      rethrow;
    }
  }

  Future<void> _handleDownload({
    required String url,
    required String userAgent,
    required String contentDisposition,
    required String mimeType,
    required int contentLength,
  }) async {
    if (!Platform.isAndroid) return;
    final sourceUri = Uri.tryParse(url);
    final filenameHint = await _downloadFilenameHint(url);
    if (sourceUri?.scheme == 'blob') {
      await _startAndroidBlobDownload(
        url: url,
        contentDisposition: contentDisposition,
        mimeType: mimeType,
        contentLength: contentLength,
        filenameHint: filenameHint,
      );
      return;
    }
    if (sourceUri == null || (sourceUri.scheme != 'http' && sourceUri.scheme != 'https')) {
      GlobalProtectDebug.log('ignoring unsupported WebView download URL: $url');
      return;
    }

    try {
      final cookieHeader = await WebViewCookieStore.cookieHeaderFor(sourceUri);
      final referer = await _android.currentUrl();
      var requestUri = sourceUri;
      var keepAlive = false;

      if (IStudyAccessGuard.isIStudyUri(sourceUri)) {
        final route = await IStudyAccessGuard.route();
        GlobalProtectDebug.log('iStudy download route=${route.name}');
        switch (route) {
          case IStudyAccessRoute.direct:
            break;
          case IStudyAccessRoute.blocked:
            GlobalProtectDebug.log('iStudy download blocked by access settings');
            return;
          case IStudyAccessRoute.vpn:
            requestUri = await GlobalProtectDownloadRelay.instance.createDownloadUri(
              target: sourceUri,
              allowedHost: sourceUri.host,
              cookieHeader: cookieHeader,
              userAgent: userAgent,
              referer: referer,
            );
            keepAlive = true;
        }
      }

      final downloadId = await WebViewFileTransfer.enqueueSystemDownload(
        requestUrl: requestUri,
        sourceUrl: sourceUri,
        contentDisposition: contentDisposition,
        mimeType: mimeType,
        userAgent: userAgent,
        cookie: keepAlive ? null : cookieHeader,
        referer: referer,
        keepAlive: keepAlive,
        filenameHint: filenameHint,
      );
      GlobalProtectDebug.log(
        'WebView download enqueued id=$downloadId bytes=$contentLength '
        'relay=$keepAlive source=${sourceUri.host}',
      );
    } catch (error, stackTrace) {
      GlobalProtectDebug.error('WebView download', error, stackTrace);
    }
  }

  Future<NavigationDecision> _onNavigationRequest(NavigationRequest request) async {
    if (!request.isMainFrame) return NavigationDecision.navigate;

    final uri = Uri.tryParse(request.url);
    if (uri == null || !IStudyAccessGuard.isIStudyUri(uri)) {
      return NavigationDecision.navigate;
    }

    final route = await IStudyAccessGuard.route();
    GlobalProtectDebug.log('WebView redirect reached iStudy; route=${route.name}');
    switch (route) {
      case IStudyAccessRoute.direct:
        return NavigationDecision.navigate;
      case IStudyAccessRoute.blocked:
        await _loadHtml(IStudyAccessGuard.blockedHtml);
        return NavigationDecision.prevent;
      case IStudyAccessRoute.vpn:
        if (_vpnProxyEnabled) return NavigationDecision.navigate;
        try {
          GlobalProtectDebug.log('enabling GP proxy before retrying iStudy redirect');
          await _enableWebViewProxy();
          if (!mounted) return NavigationDecision.prevent;
          // The navigation delegate exposes the redirect URL but not the complete native
          // request object. iStudy SSO redirects are expected to be GET requests,
          // so retry the same URL after ProxyOverride is active.
          GlobalProtectDebug.log('GP proxy active; retrying iStudy navigation');
          await _loadRequest(uri);
        } catch (error, stackTrace) {
          GlobalProtectDebug.error('redirect WebView GP setup', error, stackTrace);
          await _loadHtml(IStudyAccessGuard.vpnFailedHtml(error));
        }
        return NavigationDecision.prevent;
    }
  }

  Future<void> _enableWebViewProxy() async {
    if (_vpnProxyEnabled && GlobalProtectProxyBridge.instance.isRunning) return;
    await GlobalProtectWebViewRuntime.enable();
    if (!mounted) {
      await _clearWebViewProxy();
      return;
    }
    _vpnProxyEnabled = true;
  }

  Future<void> _clearWebViewProxy() async {
    _vpnProxyEnabled = false;
    await GlobalProtectWebViewRuntime.reset();
  }

  void _onPageStarted(String url) {
    if (kDebugMode) {
      debugPrint('[WebView] onPageStarted: $url');
    }
  }

  Future<void> _installDownloadFilenameCapture() async {
    try {
      await _android.runJavaScript(buildWebViewDownloadFilenameCaptureScript());
    } catch (error, stackTrace) {
      GlobalProtectDebug.error('WebView download filename capture install', error, stackTrace);
    }
  }

  Future<String?> _downloadFilenameHint(String url) async {
    try {
      final result = await _android.runJavaScriptReturningResult(buildWebViewDownloadFilenameLookupScript(url));
      final hint = parseWebViewDownloadFilenameLookupResult(result);
      return hint == null ? null : sanitizeWebViewDownloadFilename(hint);
    } catch (error, stackTrace) {
      GlobalProtectDebug.error('WebView download filename lookup', error, stackTrace);
      return null;
    }
  }

  Future<void> _installIStudyMoocLayoutFix(String url) async {
    if (!isIStudyMoocPhpUrl(url)) return;

    try {
      await (_webkit?.runJavaScript(iStudyMoocLayoutFixScript) ?? _android.runJavaScript(iStudyMoocLayoutFixScript));
    } catch (error, stackTrace) {
      GlobalProtectDebug.error('iStudy MOOC layout fix install', error, stackTrace);
    }
  }

  Future<void> _onPageFinished(String url) async {
    if (Platform.isAndroid) await _installDownloadFilenameCapture();
    await _installIStudyMoocLayoutFix(url);
    if (!kDebugMode) return;

    debugPrint('[WebView] onPageFinished: $url');

    final uri = Uri.tryParse(url);
    final cookieLabels = uri == null ? const <String>[] : await WebViewCookieStore.debugLabels(uri);
    debugPrint('[WebView] cookies: $cookieLabels');
  }

  Widget _buildButtonBar() => WebViewButtonBar(
    onBackPressed: () => _webkit?.goBack() ?? _android.goBack(),
    onForwardPressed: () => _webkit?.goForward() ?? _android.goForward(),
    onRefreshPressed: () => _webkit?.reload() ?? _android.reload(),
  );

  Widget _buildProgressBar() => ValueListenableBuilder<double>(
    valueListenable: progress,
    builder: (_, progress, _) => SizedBox(
      child: progress < 1.0
          ? LinearProgressIndicator(value: progress, color: Colors.greenAccent)
          : const SizedBox.shrink(),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title ?? '')),
    body: SafeArea(
      child: Column(
        children: [
          _buildProgressBar(),
          Expanded(
            child: FutureBuilder<void>(
              future: _initialLoadFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) return Center(child: Text(R.current.alertError));
                if (_webkit case final controller?) return wk.WebViewWidget(controller: controller);
                return WebViewWidget(controller: _android);
              },
            ),
          ),
          _buildButtonBar(),
        ],
      ),
    ),
  );
}

class _AndroidBlobDownloadSession {
  _AndroidBlobDownloadSession({
    required this.sourceUrl,
    required this.contentDisposition,
    required this.mimeType,
    required this.contentLength,
    required this.filenameHint,
  });

  final String sourceUrl;
  final String contentDisposition;
  final String mimeType;
  final int contentLength;
  final String? filenameHint;
  String? nativeToken;
  int receivedBytes = 0;
}

class _InitialWebViewContent {
  const _InitialWebViewContent._({this.initialUrl, this.initialData});

  factory _InitialWebViewContent.url(Uri url) => _InitialWebViewContent._(initialUrl: url);
  factory _InitialWebViewContent.html(String html) => _InitialWebViewContent._(initialData: html);

  final Uri? initialUrl;
  final String? initialData;
}
