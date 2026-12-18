import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hai_schedule/widgets/login_webview_adapters.dart';
import 'package:webview_windows/webview_windows.dart';

const _home = 'https://ehall.hainanu.edu.cn/home';
const _hashRoute = '$_home#/schedule';
const _historyRoute = 'https://ehall.hainanu.edu.cn/schedule';

class _FakeWebviewController extends WebviewController {
  final urls = StreamController<String>.broadcast(sync: true);
  final errors = StreamController<WebErrorStatus>.broadcast(sync: true);
  final loading = StreamController<LoadingState>.broadcast(sync: true);
  final messages = StreamController<dynamic>.broadcast(sync: true);

  final calls = <String>[];
  final cookiesCleared = Completer<void>();
  final cacheCleared = Completer<void>();

  @override
  Stream<String> get url => urls.stream;

  @override
  Stream<WebErrorStatus> get onLoadError => errors.stream;

  @override
  Stream<LoadingState> get loadingState => loading.stream;

  @override
  Stream<dynamic> get webMessage => messages.stream;

  @override
  Future<void> initialize() async => calls.add('initialize');

  @override
  Future<void> setPortalNavigationPolicy() async => calls.add('policy');

  @override
  Future<void> loadUrl(String url) async => calls.add(url);

  @override
  Future<void> clearCookies() {
    calls.add('clear cookies');
    return cookiesCleared.future;
  }

  @override
  Future<void> clearCache() {
    calls.add('clear cache');
    return cacheCleared.future;
  }

  @override
  // The real controller was never created; it would wait for a native reply.
  // ignore: must_call_super
  Future<void> dispose() async {
    await urls.close();
    await errors.close();
    await loading.close();
    await messages.close();
  }
}

void main() {
  test('reports finished documents and distinct trusted SPA URLs', () async {
    final controller = _FakeWebviewController();
    final adapter = WindowsLoginWebviewAdapter.withController(controller);
    addTearDown(adapter.dispose);
    final urls = <String>[];
    final errors = <String>[];
    final messages = <String>[];
    await adapter.start(
      targetUrl: 'http://ehall.hainanu.edu.cn/home',
      clearSessionOnStart: false,
      onMessage: messages.add,
      onUrlChanged: urls.add,
      onLoadError: errors.add,
    );
    expect(controller.calls, ['initialize', 'policy', _home]);

    controller.loading.add(LoadingState.loading);
    controller.urls.add(_home);
    expect(urls, isEmpty);
    controller.errors.add(WebErrorStatus.WebErrorStatusOperationCanceled);
    controller.loading.add(LoadingState.navigationCompleted);
    expect(errors, isEmpty);
    expect(urls, [_home]);

    controller.errors.add(WebErrorStatus.WebErrorStatusOperationCanceled);
    controller.messages.add("ready");
    expect(messages, ["ready"]);
    await adapter.loadTargetUrl(_hashRoute);
    controller.urls.add(_hashRoute);
    controller.urls.add(_hashRoute);
    controller.urls.add(_historyRoute);
    controller.urls.add('https://ehall.hainanu.edu.cn.example.org/schedule');
    expect(urls, [_home, _hashRoute, _historyRoute]);

    controller.errors.add(WebErrorStatus.WebErrorStatusCannotConnect);
    controller.urls.add(_hashRoute);
    expect(errors, hasLength(1));
    expect(urls, [_home, _hashRoute, _historyRoute]);

    controller.loading.add(LoadingState.loading);
    controller.urls.add(_hashRoute);
    controller.loading.add(LoadingState.navigationCompleted);
    expect(urls, [_home, _hashRoute, _historyRoute, _hashRoute]);
  });

  test('waits for both cleanup replies before loading the portal', () async {
    final controller = _FakeWebviewController();
    final adapter = WindowsLoginWebviewAdapter.withController(controller);
    addTearDown(adapter.dispose);
    final started = adapter.start(
      targetUrl: _home,
      clearSessionOnStart: true,
      onMessage: (_) {},
      onUrlChanged: (_) {},
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.calls, ['initialize', 'policy', 'clear cookies']);
    expect(adapter.isReady, isFalse);

    controller.cookiesCleared.complete();
    await Future<void>.delayed(Duration.zero);
    expect(controller.calls, [
      'initialize',
      'policy',
      'clear cookies',
      'clear cache',
    ]);
    expect(adapter.isReady, isFalse);

    controller.cacheCleared.complete();
    await started;
    expect(controller.calls.last, _home);
    expect(adapter.isReady, isTrue);
  });

  test('fails closed when a native cleanup reply fails', () async {
    final controller = _FakeWebviewController();
    final adapter = WindowsLoginWebviewAdapter.withController(controller);
    addTearDown(adapter.dispose);
    final started = adapter.start(
      targetUrl: _home,
      clearSessionOnStart: true,
      onMessage: (_) {},
      onUrlChanged: (_) {},
    );
    final expectation = expectLater(started, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    controller.cookiesCleared.completeError(StateError('cleanup failed'));
    await expectation;
    expect(controller.calls, ['initialize', 'policy', 'clear cookies']);
    expect(adapter.isReady, isFalse);
  });
}
