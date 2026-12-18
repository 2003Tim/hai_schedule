import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/screens/login_flow_state_mixin.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/schedule_login_fetch_service.dart';
import 'package:hai_schedule/services/schedule_provider.dart';
import 'package:hai_schedule/services/webview_session_cleanup.dart';
import 'package:hai_schedule/widgets/login_webview_adapters.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers/secure_storage_mock.dart';

const _new = '20252';
const _old = '20251';
const _catalog =
    '[{"code":"20252","name":"最新学期"},{"code":"20251","name":"历史学期"}]';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppStorage.instance.resetForTesting();
    SecureStorageMock.install();
  });

  tearDown(SecureStorageMock.uninstall);

  for (final source in ScheduleSource.values) {
    testWidgets(
      '${source.name}: catalog precedes fetch; empty can retry or be saved',
      (tester) async {
        final provider = ScheduleProvider();
        await provider.ready;
        final adapter = _FakeWebview(source);
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: provider,
            child: MaterialApp(
              home: Builder(
                builder:
                    (context) => Scaffold(
                      body: TextButton(
                        onPressed:
                            () => Navigator.of(context).push<bool>(
                              MaterialPageRoute(
                                builder: (_) => _LoginHarness(adapter),
                              ),
                            ),
                        child: const Text('打开同步页'),
                      ),
                    ),
              ),
            ),
          ),
        );
        Future<void> settleRoute() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump();
        }

        await tester.tap(find.text('打开同步页'));
        await settleRoute();
        adapter.onUrl(
          ScheduleLoginFetchService(source: source).resolvedTargetUrl,
        );
        if (source.isUndergraduate) {
          adapter.onMessage('AUTOFILL_STATUS:UNDERGRAD_SCHEDULE_READY');
        }
        await tester.pump(const Duration(seconds: 2));
        await settleRoute();
        expect(adapter.detects, hasLength(1));
        adapter.sendCatalog();
        await settleRoute();

        expect(find.text('选择要导入的学期'), findsOneWidget);
        expect(adapter.fetches, isEmpty);
        expect(
          find.byType(CircularProgressIndicator, skipOffstage: false),
          findsNothing,
        );
        expect(
          provider.knownSemesterCatalog.map((item) => item.code),
          containsAll([_new, _old]),
        );
        expect(provider.canManageSemesters, isTrue);
        expect(provider.hasSyncedAtLeastOneSemester, isFalse);

        await tester.tap(find.text('历史学期'));
        await settleRoute();
        expect(adapter.fetches, [_old]);
        adapter.sendError();
        await settleRoute();
        expect(find.text('所选学期暂无课程'), findsNothing);

        // Re-selecting the same explicit term retries without the initial warmup.
        await tester.tap(find.byTooltip(RegExp('切换目标学期')));
        await settleRoute();
        await tester.tap(find.text('历史学期'));
        await settleRoute();
        expect(adapter.detects, hasLength(2));
        adapter.sendCatalog();
        await settleRoute();
        expect(adapter.fetches, [_old, _old]);
        adapter.sendError();
        await settleRoute();

        await tester.tap(find.byTooltip(RegExp('切换目标学期')));
        await settleRoute();
        await tester.tap(find.text('自动选择最新学期'));
        await settleRoute();
        expect(adapter.detects, hasLength(3));
        final portalDefault = source.isUndergraduate ? _old : _new;
        final other = portalDefault == _old ? _new : _old;
        adapter.sendCatalog(defaultCode: portalDefault);
        await settleRoute();
        expect(adapter.fetches, [_old, _old, portalDefault]);

        adapter.sendEmpty();
        await settleRoute();
        expect(find.text('所选学期暂无课程'), findsOneWidget);
        expect(provider.hasSyncedAtLeastOneSemester, isFalse);
        // A late status from the previous undergraduate page suspends automatic
        // login, but an explicit retry on the timetable page must still work.
        if (source.isUndergraduate) {
          adapter.onMessage('LOGIN_ERROR:stale login state');
          await settleRoute();
        }
        await tester.tap(find.text('切换其他学期并重新拉取'));
        await settleRoute();
        if (source.isUndergraduate) {
          expect(find.text('HTML 新发现学期'), findsOneWidget);
        }
        await tester.tap(find.text(other == _old ? '历史学期' : '最新学期'));
        await settleRoute();
        expect(adapter.detects, hasLength(4));
        adapter.sendCatalog(defaultCode: portalDefault);
        await settleRoute();
        expect(adapter.fetches, [_old, _old, portalDefault, other]);

        adapter.sendEmpty();
        await settleRoute();
        await tester.tap(find.text('保存为空学期并进入课表页'));
        await settleRoute();
        expect(provider.courses, isEmpty);
        expect(provider.currentSemesterCode, other);
        expect(provider.hasSyncedAtLeastOneSemester, isTrue);
        expect(find.text('打开同步页'), findsOneWidget);
        expect(
          adapter.clearCalls,
          1,
          reason: 'temporary import clears before leaving',
        );
        await settleRoute();
        expect(adapter.disposed, isTrue);
        expect(await WebviewSessionCleanup.isPending(), isFalse);
      },
    );
  }
  testWidgets('cancel clears a temporary session; pending cleanup is retried', (
    tester,
  ) async {
    final provider = ScheduleProvider();
    await provider.ready;
    final adapter = _FakeWebview(ScheduleSource.graduate)..failClear = true;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: MaterialApp(
          home: Builder(
            builder:
                (context) => TextButton(
                  onPressed:
                      () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => _LoginHarness(adapter),
                        ),
                      ),
                  child: const Text('打开临时登录'),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开临时登录'));
    await tester.pumpAndSettle();
    expect(await WebviewSessionCleanup.isPending(), isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    for (var i = 0; i < 4 && !adapter.disposed; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(adapter.clearCalls, 1);
    expect(adapter.disposed, isTrue);
    expect(await WebviewSessionCleanup.isPending(), isTrue);

    adapter.failClear = false;
    await tester.tap(find.text('打开临时登录'));
    await tester.pumpAndSettle();
    expect(adapter.startClearSession, isTrue);
    expect(await WebviewSessionCleanup.isPending(), isTrue);
  });

  for (final fail in [true, false]) {
    testWidgets(
      'account reset preserves temporary marker, failure blocks autofill: $fail',
      (tester) async {
        final provider = ScheduleProvider();
        await provider.ready;
        final adapter = _FakeWebview(ScheduleSource.graduate)..failClear = fail;
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: provider,
            child: MaterialApp(home: _LoginHarness(adapter)),
          ),
        );
        await tester.pumpAndSettle();
        expect(await WebviewSessionCleanup.isPending(), isTrue);
        await tester.tap(find.byTooltip('输入账号').hitTestable().first);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).at(0), 'fixture-user');
        await tester.enterText(
          find.byType(TextField).at(1),
          'fixture-password',
        );
        await tester.tap(find.text('登录并同步'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        expect(await WebviewSessionCleanup.isPending(), isTrue);
        expect(adapter.clearCalls, 1);
        expect(adapter.reloadCalls, fail ? 0 : 1);
        if (fail) {
          expect(find.textContaining('会话清理失败'), findsOneWidget);
          expect(find.byType(SnackBar), findsNothing);
          expect(adapter.injectedCredentialScripts, 0);
          adapter.onMessage('AUTOFILL_STATUS:UNDERGRAD_SCHEDULE_READY');
          await tester.pump(const Duration(seconds: 3));
          expect(adapter.detects, isEmpty);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }
}

class _LoginHarness extends StatefulWidget {
  const _LoginHarness(this.adapter);
  final _FakeWebview adapter;
  @override
  State<_LoginHarness> createState() => _LoginHarnessState();
}

class _LoginHarnessState extends State<_LoginHarness>
    with LoginFlowStateMixin<_LoginHarness> {
  @override
  LoginWebviewAdapter createWebviewAdapter() => widget.adapter;
  @override
  ScheduleSource get scheduleSource => widget.adapter.source;
  @override
  String get bridgeCall => 'Bridge';
  @override
  Duration get autoFetchWarmupDelay => const Duration(seconds: 2);
  @override
  String get initialStatusText => '正在加载';
  @override
  String? get initialSemesterCode => null;
  @override
  bool get shouldOpenCredentialEditor => false;
  @override
  void initState() {
    super.initState();
    initLoginFlow();
  }

  @override
  void dispose() {
    disposeLoginFlow();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => buildLoginFlowPage();
}

class _FakeWebview implements LoginWebviewAdapter {
  _FakeWebview(this.source);
  final ScheduleSource source;
  late LoginWebviewMessageHandler onMessage;
  late LoginWebviewUrlHandler onUrl;
  final detects = <String>[];
  final fetches = <String>[];
  final fetchIds = <String>[];
  int clearCalls = 0;
  int reloadCalls = 0;
  int injectedCredentialScripts = 0;
  bool disposed = false;
  bool failClear = false;
  bool? startClearSession;

  @override
  bool get isReady => true;
  @override
  Future<void> start({
    required String targetUrl,
    required bool clearSessionOnStart,
    required LoginWebviewMessageHandler onMessage,
    required LoginWebviewUrlHandler onUrlChanged,
    LoginWebviewUrlNormalizer? normalizeNavigationUrl,
    void Function(String message)? onLoadError,
  }) async {
    this.onMessage = onMessage;
    onUrl = onUrlChanged;
    startClearSession = clearSessionOnStart;
    if (clearSessionOnStart) await clearSession();
  }

  @override
  Future<void> executeScript(String script) async {
    if (script.contains('fixture-password')) injectedCredentialScripts++;
    final match = RegExp(r'var requestId = "([^"]+)"').firstMatch(script);
    if (match == null) return;
    final id = match.group(1)!;
    final graduateTarget = RegExp(
      r'encodeURIComponent\("(\d{5})"\)',
    ).firstMatch(script)?.group(1);
    final undergraduateTarget = RegExp(
      r'var semesterValue = "(\d{4})-\d{4}-([12])"',
    ).firstMatch(script);
    final target =
        graduateTarget ??
        (undergraduateTarget == null
            ? null
            : "${undergraduateTarget.group(1)}${undergraduateTarget.group(2)}");
    if (target == null) {
      detects.add(id);
    } else {
      fetches.add(target);
      fetchIds.add(id);
    }
  }

  void sendCatalog({String defaultCode = _new}) {
    final id = detects.last;
    onMessage('SEMESTER_OPTIONS:$id:$_catalog');
    onMessage('SEMESTER:$id:$defaultCode');
  }

  void sendError() =>
      onMessage('SCHEDULE_ERR:${fetchIds.last}:fixture failure');

  void sendEmpty() {
    final id = fetchIds.last;
    final payload =
        source.isUndergraduate
            ? '<select id="xnxq01id">'
                '<option selected value="2025-2026-${fetches.last.endsWith('1') ? '1' : '2'}">教务当前</option>'
                '<option value="2026-2027-1">HTML 新发现学期</option>'
                '</select><table id="timetable"></table>'
            : '{"code":"0","datas":{"schedule":{"rows":[]}}}';
    onMessage('CHUNK_START:$id:1:${payload.length}');
    onMessage('CHUNK_DATA:$id:0:$payload');
    onMessage('CHUNK_END:$id');
  }

  @override
  Future<void> clearSession() async {
    clearCalls++;
    if (failClear) throw StateError('fixture cleanup failure');
  }

  @override
  Future<void> loadTargetUrl(String targetUrl) async {
    reloadCalls++;
  }

  @override
  Future<void> stopLoading() async {}
  @override
  Future<String?> currentUrl() async => ScheduleLoginFetchService.targetUrl;
  @override
  Widget buildView() => const SizedBox.shrink();
  @override
  void dispose() => disposed = true;
}
