import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart';

import 'package:hai_schedule/utils/portal_origin_policy.dart';

typedef LoginWebviewMessageHandler = void Function(String message);
typedef LoginWebviewUrlHandler = void Function(String url);
typedef LoginWebviewUrlNormalizer = String? Function(String url);

abstract class LoginWebviewAdapter {
  bool get isReady;

  Future<void> start({
    required String targetUrl,
    required bool clearSessionOnStart,
    required LoginWebviewMessageHandler onMessage,
    required LoginWebviewUrlHandler onUrlChanged,
    LoginWebviewUrlNormalizer? normalizeNavigationUrl,
    void Function(String message)? onLoadError,
  });

  Future<void> executeScript(String script);

  Future<void> clearSession();

  Future<void> loadTargetUrl(String targetUrl);

  Future<void> stopLoading();

  Future<String?> currentUrl();

  Widget buildView();

  void dispose();
}

class WindowsLoginWebviewAdapter implements LoginWebviewAdapter {
  WindowsLoginWebviewAdapter() : _controller = WebviewController();

  @visibleForTesting
  WindowsLoginWebviewAdapter.withController(this._controller);

  final WebviewController _controller;
  final List<StreamSubscription> _subscriptions = [];

  String? _latestUrl;
  String? _lastReportedUrl;
  bool _isLoading = false;
  bool _isReady = false;
  bool _loadFailed = false;
  LoginWebviewUrlNormalizer? _normalizeUrl;
  void Function(String message)? _onLoadError;

  @override
  bool get isReady => _isReady;

  @override
  Future<void> start({
    required String targetUrl,
    required bool clearSessionOnStart,
    required LoginWebviewMessageHandler onMessage,
    required LoginWebviewUrlHandler onUrlChanged,
    LoginWebviewUrlNormalizer? normalizeNavigationUrl,
    void Function(String message)? onLoadError,
  }) async {
    _normalizeUrl = normalizeNavigationUrl;
    _onLoadError = onLoadError;
    await _controller.initialize();
    // This is enforced before navigation commits, including page redirects.
    await _controller.setPortalNavigationPolicy();

    _subscriptions.add(
      _controller.onLoadError.listen((error) {
        if (error == WebErrorStatus.WebErrorStatusOperationCanceled) return;
        _loadFailed = true;
        _onLoadError?.call('登录页面加载失败（${error.name}），请重试。');
      }),
    );

    _subscriptions.add(
      _controller.webMessage.listen((message) {
        if (_latestUrl != null && !_loadFailed) onMessage(message.toString());
      }),
    );

    void forwardCurrentUrl() {
      final url = _latestUrl;
      if (!_isLoading &&
          !_loadFailed &&
          url != null &&
          url != _lastReportedUrl) {
        _lastReportedUrl = url;
        onUrlChanged(url);
      }
    }

    _subscriptions.add(
      _controller.url.listen((url) {
        final parsed = Uri.tryParse(url);
        _latestUrl =
            parsed != null && PortalOriginPolicy.permits(parsed) ? url : null;
        // SourceChanged also fires for hash changes and history.pushState,
        // which do not have a NavigationCompleted event.
        forwardCurrentUrl();
      }),
    );

    _subscriptions.add(
      _controller.loadingState.listen((state) {
        if (state == LoadingState.loading) {
          _isLoading = true;
          _loadFailed = false;
          _lastReportedUrl = null;
        } else if (state == LoadingState.navigationCompleted) {
          _isLoading = false;
          forwardCurrentUrl();
        }
      }),
    );

    if (clearSessionOnStart) {
      // Never navigate with stale cookies if a required cleanup failed.
      await clearSession();
    }

    await loadTargetUrl(targetUrl);
    _isReady = true;
  }

  @override
  Future<void> executeScript(String script) {
    return _controller.executeScript(
      '(() => { ${PortalOriginPolicy.javaScriptGuard}\n$script\n})();',
    );
  }

  @override
  Future<void> clearSession() async {
    await _controller.clearCookies();
    await _controller.clearCache();
  }

  @override
  Future<void> loadTargetUrl(String targetUrl) async {
    final normalized = (_normalizeUrl ??
        PortalOriginPolicy.normalizeNavigation)(targetUrl);
    final parsed = normalized == null ? null : Uri.tryParse(normalized);
    if (parsed == null || !PortalOriginPolicy.permits(parsed)) {
      _onLoadError?.call('已阻止非校园 HTTPS 登录地址。');
      throw StateError('非允许的教务登录地址');
    }
    _loadFailed = false;
    if (_latestUrl != normalized) _latestUrl = null;
    try {
      await _controller.loadUrl(normalized!);
    } catch (_) {
      _isLoading = false;
      _loadFailed = true;
      _onLoadError?.call('无法打开登录页面，请重试。');
      rethrow;
    }
  }

  @override
  Future<void> stopLoading() async {
    await _controller.stop();
    _isLoading = false;
  }

  @override
  Future<String?> currentUrl() async {
    try {
      final value = await _controller.executeScript('window.location.href');
      if (value is String && value.isNotEmpty) {
        final parsed = Uri.tryParse(value);
        if (parsed == null || !PortalOriginPolicy.permits(parsed)) return null;
        return value;
      }
    } catch (_) {
      // Fall back to the latest navigation event.
    }
    return _latestUrl;
  }

  @override
  Widget buildView() {
    return Webview(_controller);
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _controller.dispose();
  }
}

@visibleForTesting
NavigationDecision decideMobileLoginNavigation(
  NavigationRequest request, {
  required LoginWebviewUrlNormalizer? normalizeUrl,
  required void Function(String url) reload,
}) {
  if (!request.isMainFrame) return NavigationDecision.navigate;
  final normalizedUrl = normalizeUrl?.call(request.url);
  if (normalizedUrl == null) return NavigationDecision.prevent;
  if (normalizedUrl == request.url) return NavigationDecision.navigate;
  reload(normalizedUrl);
  return NavigationDecision.prevent;
}

class MobileLoginWebviewAdapter implements LoginWebviewAdapter {
  MobileLoginWebviewAdapter()
    : _controller =
          WebViewController()..setJavaScriptMode(JavaScriptMode.unrestricted);

  final WebViewController _controller;
  final WebViewCookieManager _cookieManager = WebViewCookieManager();

  bool _isReady = false;

  @override
  bool get isReady => _isReady;

  @override
  Future<void> start({
    required String targetUrl,
    required bool clearSessionOnStart,
    required LoginWebviewMessageHandler onMessage,
    required LoginWebviewUrlHandler onUrlChanged,
    LoginWebviewUrlNormalizer? normalizeNavigationUrl,
    void Function(String message)? onLoadError,
  }) async {
    await _controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest:
            (request) => decideMobileLoginNavigation(
              request,
              normalizeUrl: normalizeNavigationUrl,
              reload: (url) {
                unawaited(
                  loadTargetUrl(url).catchError((Object _) {
                    onLoadError?.call('登录页面无法重新加载，请重试。');
                  }),
                );
              },
            ),
        onWebResourceError: (error) {
          if (error.isForMainFrame == true) {
            onLoadError?.call('登录页面加载失败（错误码 ${error.errorCode}），请重试。');
          }
        },
        onPageFinished: onUrlChanged,
      ),
    );
    await _controller.addJavaScriptChannel(
      'FlutterBridge',
      onMessageReceived: (message) {
        onMessage(message.message);
      },
    );

    if (clearSessionOnStart) {
      // Never navigate with stale cookies if a required cleanup failed.
      await clearSession();
    }

    await loadTargetUrl(targetUrl);
    _isReady = true;
  }

  @override
  Future<void> executeScript(String script) {
    return _controller.runJavaScript(script);
  }

  @override
  Future<void> clearSession() async {
    await _cookieManager.clearCookies();
    await _controller.clearCache();
    await _controller.clearLocalStorage();
  }

  @override
  Future<void> loadTargetUrl(String targetUrl) {
    return _controller.loadRequest(Uri.parse(targetUrl));
  }

  @override
  Future<void> stopLoading() {
    return _controller.runJavaScript('try { window.stop(); } catch (_) {}');
  }

  @override
  Future<String?> currentUrl() {
    return _controller.currentUrl();
  }

  @override
  Widget buildView() {
    return WebViewWidget(controller: _controller);
  }

  @override
  void dispose() {}
}
