import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/models/semester_option.dart';
import 'package:hai_schedule/services/auth_credentials_service.dart';
import 'package:hai_schedule/services/auto_sync_service.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/login_fetch_coordinator.dart';
import 'package:hai_schedule/services/schedule_login_fetch_service.dart';
import 'package:hai_schedule/services/schedule_provider.dart';
import 'package:hai_schedule/services/webview_session_cleanup.dart';
import 'package:hai_schedule/utils/login_flow_autofill_controller.dart';
import 'package:hai_schedule/utils/login_flow_text.dart';
import 'package:hai_schedule/widgets/login_flow_sections.dart';
import 'package:hai_schedule/widgets/login_webview_adapters.dart';

mixin LoginFlowStateMixin<T extends StatefulWidget> on State<T> {
  late final ScheduleLoginFetchService loginFetchService =
      ScheduleLoginFetchService(source: scheduleSource);
  late final LoginFetchCoordinator _loginFlowCoordinator =
      LoginFetchCoordinator(loginFetchService: loginFetchService);
  LoginWebviewAdapter? _activeWebviewAdapter;
  LoginWebviewAdapter get _webviewAdapter =>
      _activeWebviewAdapter ??= createWebviewAdapter();
  Future<void>? _webviewStartup;
  Future<void>? _temporaryCleanup;
  bool _disposingLoginFlow = false;
  late final Future<SavedPortalCredential?> _initialCredential;
  final LoginFlowAutofillController _autofillController =
      LoginFlowAutofillController();
  final LoginFetchChunkState _chunkState = LoginFetchChunkState();
  Timer? _verificationUrlPoller;
  Timer? _verificationPageProbeTimer;

  bool _isWebviewReady = false;
  bool _isFetching = false;
  bool _isInteractingWithDialog = false;
  bool _rememberPassword = false;
  bool _suspendLoginAutomation = false;
  bool _accountSessionBlocked = false;
  bool _awaitingSecurityVerification = false;
  bool _awaitingManualWebLogin = false;
  bool _verificationRedirecting = false;
  bool _credentialEditorOpened = false;
  bool _userChoseSemesterMode = false;
  bool _waitingForSemesterChoice = false;
  String? _recommendedSemesterCode;
  List<SemesterOption> _detectedSemesterOptions = const [];
  Future<void>? _catalogPersistence;
  late final Future<void> _activeSourceReady;
  String _statusText = '';
  String? _currentUrl;
  String? _lastDetectedSemester;
  String? _selectedSemesterCode;
  SavedPortalCredential? _savedCredential;
  SavedPortalCredential? _activeCredential;
  List<SemesterOption> _semesterOptions = const [];

  LoginWebviewAdapter createWebviewAdapter();

  String get bridgeCall;

  Duration get autoFetchWarmupDelay;

  String get initialStatusText;

  String? get readyStatusText => null;

  String? get initialSemesterCode;

  bool get shouldOpenCredentialEditor;

  ScheduleSource get scheduleSource;

  void initLoginFlow() {
    _activeSourceReady = AppStorage.instance.saveActiveScheduleSource(
      scheduleSource,
    );
    _statusText = initialStatusText;
    _selectedSemesterCode = initialSemesterCode;
    _suspendLoginAutomation = shouldOpenCredentialEditor;
    _semesterOptions =
        context.read<ScheduleProvider>().availableSemesterOptions;
    _initialCredential = _loadSavedCredential();
    _webviewStartup = _initWebview();
  }

  void disposeLoginFlow() {
    _disposingLoginFlow = true;
    _loginFlowCoordinator.cancelRequest(_chunkState);
    _stopVerificationWait(clearAwaiting: true);
    _autofillController.dispose();
    unawaited(_disposeWebviewSession());
  }

  Future<void> _disposeWebviewSession() async {
    final previouslySaved = await _initialCredential.catchError(
      (Object _) => null,
    );
    await _webviewStartup;
    final adapter = _activeWebviewAdapter;
    if (adapter == null) return;
    try {
      if (!_rememberPassword &&
          (previouslySaved == null || _credentialLoaded)) {
        await _cleanupTemporarySession();
      }
    } finally {
      adapter.dispose();
    }
  }

  bool _credentialLoaded = false;

  Future<void> _cleanupTemporarySession() =>
      _temporaryCleanup ??= _clearTemporaryWebviewSession();

  Future<void> _markCleanupPendingBestEffort() async {
    try {
      await WebviewSessionCleanup.markPending();
    } catch (_) {
      debugPrint('无法写入教务会话待清理标记。');
    }
  }

  Future<void> _clearTemporaryWebviewSession() async {
    // A preferences failure must not prevent clearing the actual WebView.
    await _markCleanupPendingBestEffort();
    try {
      await _webviewAdapter.stopLoading();
    } catch (_) {
      // Still clear cookies if stopping navigation fails.
    }
    try {
      await _webviewAdapter.clearSession();
    } catch (_) {
      _temporaryCleanup = null;
      debugPrint('临时教务会话清理失败，下次打开登录页将重试。');
      return;
    }
    try {
      await WebviewSessionCleanup.markComplete();
    } catch (_) {
      debugPrint('临时教务会话已清理，但无法更新待清理标记。');
    }
  }

  Future<SavedPortalCredential?> _loadSavedCredential() async {
    final credential = await AuthCredentialsService.instance.load(
      source: scheduleSource,
    );
    if (!mounted || _disposingLoginFlow) return credential;
    _credentialLoaded = true;
    setState(() {
      _savedCredential = credential;
      _activeCredential = credential;
      _rememberPassword = credential != null;
    });
    _maybeOpenCredentialEditor(force: credential == null);
    return credential;
  }

  void _maybeOpenCredentialEditor({required bool force}) {
    if (!shouldOpenCredentialEditor ||
        _credentialEditorOpened ||
        !_isWebviewReady ||
        !mounted) {
      return;
    }
    _credentialEditorOpened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (!await _resetLoginSession() || !mounted) return;
      await _openCredentialEditor(force: force);
    });
  }

  Future<void> _initWebview() async {
    try {
      final credential = await _initialCredential;
      final needsCleanup = await WebviewSessionCleanup.isPending();
      if (!mounted || _disposingLoginFlow) return;
      final temporary = credential == null;
      if (temporary) await WebviewSessionCleanup.markPending();
      if (!mounted || _disposingLoginFlow) return;
      await _webviewAdapter.start(
        targetUrl: loginFetchService.resolvedInitialUrl,
        clearSessionOnStart: shouldOpenCredentialEditor || needsCleanup,
        onMessage: _handleMessage,
        onUrlChanged: _onUrlChanged,
        normalizeNavigationUrl: loginFetchService.normalizeNavigationUrl,
        onLoadError: (message) {
          if (!mounted) return;
          setState(() => _statusText = message);
        },
      );
      if (needsCleanup && !temporary) {
        await WebviewSessionCleanup.markComplete();
      }

      if (!mounted || _disposingLoginFlow) return;
      setState(() {
        _isWebviewReady = true;
        if (readyStatusText != null) {
          _statusText = readyStatusText!;
        }
      });
      _maybeOpenCredentialEditor(force: _savedCredential == null);
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusText = LoginFlowText.browserInitFailed(e));
    }
  }

  void _onUrlChanged(String url) {
    if (!mounted || _disposingLoginFlow) return;
    _currentUrl = url;
    if (_accountSessionBlocked || _isFetching) return;

    if (loginFetchService.isLoginUrl(url) && mounted) {
      unawaited(_installManualLoginObserver());
    }

    if (_awaitingVerificationContinuation) {
      _handleVerificationUrlCandidate(url);
      if (loginFetchService.isLoginUrl(url)) {
        unawaited(_runVerificationPageProbe());
      }
      return;
    }

    if (!_isInteractingWithDialog &&
        !_suspendLoginAutomation &&
        loginFetchService.shouldProbePageState(url)) {
      unawaited(_probeUndergraduatePageState());
      return;
    }

    if (!_isInteractingWithDialog &&
        !_suspendLoginAutomation &&
        loginFetchService.shouldAutoFetch(url)) {
      _stopVerificationWait(clearAwaiting: true);
      _autofillController.stop(clearPending: true);
      unawaited(_autoFetch());
      return;
    }

    if (loginFetchService.isLoginUrl(url) && mounted) {
      setState(() {
        _statusText =
            _activeCredential == null
                ? LoginFlowText.manualLoginPrompt
                : LoginFlowText.tryingSavedCredentialLogin;
      });
      if (!_isInteractingWithDialog &&
          _activeCredential != null &&
          (!_suspendLoginAutomation || _autofillController.pendingAutofill)) {
        _scheduleAutofillBurst();
      }
      return;
    }

    if (_isInteractingWithDialog) return;
    _autofillController.stop();
  }

  void _applyState(LoginFetchUiStateUpdate update) {
    if (!mounted) return;
    setState(() {
      if (update.isFetching != null) {
        _isFetching = update.isFetching!;
      }
      if (update.pendingAutofill != null) {
        _autofillController.setPending(update.pendingAutofill!);
      }
      if (update.statusText != null) {
        _statusText = update.statusText!;
      }
    });
  }

  bool get _awaitingVerificationContinuation =>
      _awaitingSecurityVerification || _awaitingManualWebLogin;

  void _scheduleAutofillBurst() {
    if (_accountSessionBlocked) return;
    if (_isInteractingWithDialog ||
        _activeCredential == null ||
        _autofillController.loopActive) {
      return;
    }
    _autofillController.start(_runAutofillAttempt);
  }

  Future<R?> _runWhileDialogOpen<R>(
    Future<R?> Function() action, {
    bool resumeAutofillOnClose = true,
  }) async {
    if (mounted) {
      setState(() => _isInteractingWithDialog = true);
    }
    _autofillController.stop();
    try {
      return await action();
    } finally {
      if (mounted) {
        setState(() => _isInteractingWithDialog = false);
        if (resumeAutofillOnClose) {
          _resumeAutofillIfPossible();
        }
      }
    }
  }

  void _resumeAutofillIfPossible() {
    final currentUrl = _currentUrl;
    if (_isInteractingWithDialog ||
        _isFetching ||
        _activeCredential == null ||
        !_isWebviewReady ||
        !_autofillController.pendingAutofill ||
        currentUrl == null ||
        !loginFetchService.isLoginUrl(currentUrl)) {
      return;
    }
    _scheduleAutofillBurst();
  }

  void _enterSecurityVerificationMode() {
    _autofillController.stop(clearPending: true);
    if (!mounted) return;
    setState(() {
      _isFetching = false;
      _awaitingSecurityVerification = true;
      _awaitingManualWebLogin = false;
      _suspendLoginAutomation = true;
      _statusText = LoginFlowText.securityVerificationRequired;
    });
    _startVerificationUrlPolling();
    _startVerificationPageProbe();
  }

  void _enterManualWebLoginMode() {
    _autofillController.stop(clearPending: true);
    if (!mounted) return;
    setState(() {
      _isFetching = false;
      _awaitingManualWebLogin = true;
      _suspendLoginAutomation = true;
    });
    _startVerificationUrlPolling();
    _startVerificationPageProbe();
  }

  void _startVerificationUrlPolling() {
    _verificationUrlPoller?.cancel();
    _verificationUrlPoller = Timer.periodic(
      const Duration(milliseconds: 900),
      (_) => unawaited(_pollVerificationUrl()),
    );
    unawaited(_pollVerificationUrl());
  }

  Future<void> _pollVerificationUrl() async {
    if (!mounted || !_awaitingVerificationContinuation) return;
    try {
      final url = await _webviewAdapter.currentUrl();
      if (url == null || url.isEmpty) return;
      _handleVerificationUrlCandidate(url);
    } catch (_) {
      // Best-effort URL polling only.
    }
  }

  void _handleVerificationUrlCandidate(String url) {
    _currentUrl = url;
    if (!_isInteractingWithDialog &&
        !_isFetching &&
        _awaitingVerificationContinuation &&
        loginFetchService.shouldProbePageState(url)) {
      unawaited(_probeUndergraduatePageState());
      return;
    }

    if (_isInteractingWithDialog ||
        _isFetching ||
        !_awaitingVerificationContinuation ||
        !loginFetchService.shouldAutoFetch(url)) {
      return;
    }

    _stopVerificationWait();
    _autofillController.stop(clearPending: true);
    if (!mounted) return;
    setState(() {
      _awaitingSecurityVerification = false;
      _awaitingManualWebLogin = false;
      _suspendLoginAutomation = false;
      _statusText = LoginFlowText.securityVerificationCompleted;
    });
    unawaited(_autoFetch());
  }

  void _stopVerificationUrlPolling() {
    _verificationUrlPoller?.cancel();
    _verificationUrlPoller = null;
  }

  void _startVerificationPageProbe() {
    _verificationPageProbeTimer?.cancel();
    _verificationPageProbeTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_runVerificationPageProbe()),
    );
    unawaited(_runVerificationPageProbe());
  }

  void _stopVerificationPageProbe() {
    _verificationPageProbeTimer?.cancel();
    _verificationPageProbeTimer = null;
  }

  void _stopVerificationWait({bool clearAwaiting = false}) {
    _stopVerificationUrlPolling();
    _stopVerificationPageProbe();
    if (clearAwaiting) {
      _awaitingSecurityVerification = false;
      _awaitingManualWebLogin = false;
    }
  }

  Future<void> _installManualLoginObserver() async {
    if (!mounted || !_isWebviewReady) return;
    try {
      await _webviewAdapter.executeScript(
        loginFetchService.buildManualLoginObserverScript(
          bridgeCall: bridgeCall,
        ),
      );
    } catch (_) {
      // Best-effort observer for users who type directly into the web page.
    }
  }

  Future<void> _runVerificationPageProbe() async {
    if (!mounted ||
        !_awaitingVerificationContinuation ||
        _verificationRedirecting ||
        !_isWebviewReady ||
        _isFetching) {
      return;
    }
    try {
      await _webviewAdapter.executeScript(
        scheduleSource.isUndergraduate
            ? loginFetchService.buildPageStateProbeScript(
              bridgeCall: bridgeCall,
            )
            : loginFetchService.buildPostVerificationProbeScript(
              bridgeCall: bridgeCall,
            ),
      );
    } catch (_) {
      // Best-effort probe while the user is completing verification.
    }
  }

  Future<void> _probeUndergraduatePageState() async {
    if (!mounted ||
        _isInteractingWithDialog ||
        _isFetching ||
        !_isWebviewReady ||
        !scheduleSource.isUndergraduate) {
      return;
    }
    try {
      await _webviewAdapter.executeScript(
        loginFetchService.buildPageStateProbeScript(bridgeCall: bridgeCall),
      );
    } catch (_) {
      // Best-effort probe for undergraduate pages that reuse target URLs.
    }
  }

  Future<void> _probeUndergraduatePageStateAfterDelay() async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (!mounted) return;
    await _probeUndergraduatePageState();
  }

  Future<void> _resumeTargetAfterVerification() async {
    if (!mounted ||
        !_awaitingVerificationContinuation ||
        _verificationRedirecting ||
        !_isWebviewReady) {
      return;
    }
    _verificationRedirecting = true;
    _stopVerificationWait(clearAwaiting: true);
    _autofillController.stop(clearPending: true);
    if (mounted) {
      setState(() {
        _statusText = '认证后仍停留在二维码页，正在返回课表入口...';
      });
    }
    try {
      await _webviewAdapter.loadTargetUrl(loginFetchService.resolvedTargetUrl);
    } catch (_) {
      if (mounted) {
        setState(() {
          _statusText = '验证已完成，但返回课表入口失败，请手动重试同步';
        });
      }
    } finally {
      _verificationRedirecting = false;
    }
  }

  void _handleAutofillStatus(String status) {
    final message = _loginFlowCoordinator.messageForAutofillStatus(status);
    if (message != null) {
      _applyState(LoginFetchUiStateUpdate(statusText: message));
    }

    if (status == 'VERIFICATION_REQUIRED') {
      if (!_awaitingSecurityVerification) {
        _enterSecurityVerificationMode();
      }
      return;
    }
    if (status == 'MANUAL_LOGIN_SUBMITTED') {
      if (!_awaitingManualWebLogin) {
        _enterManualWebLoginMode();
      }
      return;
    }
    if (status == 'AUTH_PAGE_QR_LOGIN') {
      if (_awaitingVerificationContinuation) {
        unawaited(_resumeTargetAfterVerification());
      }
      return;
    }
    if (status == 'AUTH_PAGE_CREDENTIAL_LOGIN') {
      if (_awaitingSecurityVerification && _activeCredential != null) {
        _stopVerificationWait(clearAwaiting: true);
        if (mounted) {
          setState(() => _suspendLoginAutomation = false);
        }
        _autofillController.setPending(true);
        _scheduleAutofillBurst();
        return;
      }
      if (_awaitingManualWebLogin) {
        _stopVerificationWait(clearAwaiting: true);
        if (mounted) {
          setState(() => _suspendLoginAutomation = false);
        }
      }
    }
    if (status == 'UNDERGRAD_SCHEDULE_READY') {
      _stopVerificationWait(clearAwaiting: true);
      _autofillController.stop(clearPending: true);
      if (mounted) {
        setState(() {
          _awaitingSecurityVerification = false;
          _awaitingManualWebLogin = false;
          _suspendLoginAutomation = false;
        });
      }
      unawaited(_autoFetch());
      return;
    }
    if (status == 'UNDERGRAD_HOME_READY') {
      _stopVerificationWait(clearAwaiting: true);
      _autofillController.stop(clearPending: true);
      if (mounted) {
        setState(() {
          _awaitingSecurityVerification = false;
          _awaitingManualWebLogin = false;
          _suspendLoginAutomation = false;
        });
      }
      unawaited(
        _webviewAdapter.loadTargetUrl(loginFetchService.resolvedTargetUrl),
      );
      return;
    }
    if (status == 'UNDERGRAD_NOT_FOUND') {
      _stopVerificationWait(clearAwaiting: true);
      _autofillController.stop(clearPending: true);
      if (mounted) {
        setState(() {
          _awaitingSecurityVerification = false;
          _awaitingManualWebLogin = false;
          _suspendLoginAutomation = false;
          _statusText = '本科教务返回页面未找到，正在重新打开课表入口...';
        });
      }
      unawaited(
        _webviewAdapter.loadTargetUrl(loginFetchService.resolvedTargetUrl),
      );
      return;
    }
    if (status == 'UNDERGRAD_LOGIN_RESPONSE') {
      _stopVerificationWait(clearAwaiting: true);
      _autofillController.stop(clearPending: true);
      if (mounted) {
        setState(() {
          _awaitingSecurityVerification = false;
          _awaitingManualWebLogin = false;
          _suspendLoginAutomation = false;
        });
      }
      unawaited(
        _webviewAdapter.loadTargetUrl(loginFetchService.resolvedLoginEntryUrl),
      );
      unawaited(_probeUndergraduatePageStateAfterDelay());
      return;
    }
    if (status == 'UNDERGRAD_LOGIN_PAGE') {
      _stopVerificationWait(clearAwaiting: true);
      if (mounted) {
        setState(() {
          _awaitingSecurityVerification = false;
          _awaitingManualWebLogin = false;
          _suspendLoginAutomation = false;
          _statusText =
              _activeCredential == null
                  ? LoginFlowText.manualLoginPrompt
                  : LoginFlowText.undergraduateCaptchaPrompt;
        });
      }
      unawaited(_installManualLoginObserver());
      if (_activeCredential != null) {
        _autofillController.setPending(true);
        _scheduleAutofillBurst();
      }
      return;
    }
  }

  void _handleAutofillResult(LoginAutofillResult result) {
    if (result.verificationRequired) {
      _enterSecurityVerificationMode();
      return;
    }
    final resolution = _loginFlowCoordinator.resolveAutofillResult(
      result,
      attemptCount: _autofillController.attemptCount,
    );
    _autofillController.handleResolution(resolution);
    if (!mounted) return;
    setState(() {
      _statusText = resolution.statusText;
    });
  }

  void _runAutofillAttempt() {
    if (!mounted || !_autofillController.loopActive) return;
    if (_isInteractingWithDialog) {
      _autofillController.stop();
      return;
    }
    _autofillController.beginAttempt();
    unawaited(
      _autofillSavedCredential(
        autoSubmit: _autofillController.shouldAutoSubmit,
      ),
    );
    if (_autofillController.hasRemainingRetries) {
      _autofillController.scheduleNext(_runAutofillAttempt);
      return;
    }

    final showIncomplete = _autofillController.exhaustPending();
    if (showIncomplete && mounted) {
      setState(() {
        _statusText = LoginFlowText.autofillIncomplete;
      });
    }
  }

  Future<void> _autofillSavedCredential({required bool autoSubmit}) async {
    if (_accountSessionBlocked) return;
    final credential = _activeCredential;
    if (_isInteractingWithDialog) {
      return;
    }
    if (credential == null || !_isWebviewReady) {
      _autofillController.stop(clearPending: true);
      return;
    }
    try {
      await _webviewAdapter.executeScript(
        loginFetchService.buildFillCredentialScript(
          username: credential.username,
          password: credential.password,
          bridgeCall: bridgeCall,
          autoSubmit: autoSubmit,
          enableTrustOption: _rememberPassword,
        ),
      );
      if (mounted && !_accountSessionBlocked) {
        if (!_awaitingVerificationContinuation) {
          setState(() {
            _suspendLoginAutomation = false;
          });
        }
      }
    } catch (_) {
      // Best-effort autofill only.
    }
  }

  Future<void> _handleLoginError(String errorText) async {
    if (scheduleSource.isUndergraduate) {
      _stopVerificationWait(clearAwaiting: true);
      _autofillController.stop(clearPending: true);
      if (!mounted) return;
      // The probe at undergraduate_schedule_login_scripts.dart reports both
      // captcha errors (验证码错误/不正确/不能为空) and credential errors
      // (用户名密码有误 / 密码错误 / ...). Only the captcha variants should
      // re-prompt the user for a new captcha; credential variants must stop
      // automation and surface the raw error like the graduate branch, so
      // the user doesn't get steered toward the wrong fix.
      final isCaptchaError = errorText.contains('验证码');
      setState(() {
        _isFetching = false;
        _awaitingSecurityVerification = false;
        _awaitingManualWebLogin = false;
        _suspendLoginAutomation = !isCaptchaError;
        if (isCaptchaError) {
          _statusText =
              errorText.isNotEmpty ? '$errorText，请重新输入验证码' : '本科登录失败，请重新输入验证码';
        } else {
          _statusText =
              errorText.isNotEmpty ? errorText : '本科登录失败，已停止自动尝试，请核对账密';
        }
      });
      if (isCaptchaError) {
        await _webviewAdapter.loadTargetUrl(
          loginFetchService.resolvedLoginEntryUrl,
        );
        if (!mounted) return;
        if (_activeCredential != null) {
          _autofillController.setPending(true);
          await Future<void>.delayed(const Duration(milliseconds: 600));
          await _autofillSavedCredential(autoSubmit: false);
        }
      } else {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('本科登录失败，已停止自动尝试，请核对账密')));
      }
      return;
    }

    _stopVerificationWait(clearAwaiting: true);
    _autofillController.stop(clearPending: true);
    try {
      await _webviewAdapter.stopLoading();
    } catch (_) {
      // Best-effort stop only.
    }
    await AutoSyncService.handleCredentialCleared();
    if (!mounted) return;
    setState(() {
      _savedCredential = null;
      _activeCredential = null;
      _rememberPassword = false;
      _isFetching = false;
      _awaitingSecurityVerification = false;
      _awaitingManualWebLogin = false;
      _suspendLoginAutomation = true;
      _statusText = errorText.isNotEmpty ? errorText : '检测到登录报错，已停止自动尝试，请核对账密';
    });
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('检测到登录报错，已停止自动尝试，请核对账密')));
  }

  Future<bool> _resetLoginSession() async {
    if (!_isWebviewReady || !mounted) return false;
    _stopVerificationWait(clearAwaiting: true);
    _autofillController.stop(clearPending: true);
    setState(() {
      _suspendLoginAutomation = true;
      _accountSessionBlocked = true;
    });
    await _markCleanupPendingBestEffort();
    try {
      await _webviewAdapter.clearSession();
      if (_rememberPassword) await WebviewSessionCleanup.markComplete();
    } catch (_) {
      if (mounted) {
        setState(() => _statusText = '会话清理失败，请退出登录页后重试。');
      }
      return false;
    }

    if (!mounted) return false;
    setState(() {
      _isFetching = false;
      _awaitingSecurityVerification = false;
      _awaitingManualWebLogin = false;
      _statusText = LoginFlowText.sessionCleared;
    });

    try {
      _temporaryCleanup = null;
      await _webviewAdapter.loadTargetUrl(loginFetchService.resolvedInitialUrl);
      if (!mounted) return false;
      _accountSessionBlocked = false;
      return true;
    } catch (_) {
      if (mounted) setState(() => _statusText = '无法重新打开登录页面，请重试。');
      return false;
    }
  }

  Future<void> _clearSavedCredential({bool showToast = true}) async {
    await AutoSyncService.handleCredentialCleared();
    if (!mounted) return;
    setState(() {
      _savedCredential = null;
      _activeCredential = null;
      _rememberPassword = false;
      _awaitingSecurityVerification = false;
      _awaitingManualWebLogin = false;
      _suspendLoginAutomation = false;
      _statusText = LoginFlowText.savedCredentialCleared;
    });
    _autofillController.stop(clearPending: true);
    if (!await _resetLoginSession() || !mounted) return;
    setState(() => _suspendLoginAutomation = false);
    if (!showToast) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text(LoginFlowText.savedCredentialClearedToast)),
    );
  }

  Future<void> _openCredentialEditor({bool force = false}) async {
    final result = await _runWhileDialogOpen(
      () => showLoginCredentialEditorDialog(
        context: context,
        currentCredential: _activeCredential ?? _savedCredential,
        rememberPassword: _rememberPassword,
        force: force,
      ),
      resumeAutofillOnClose: false,
    );

    if (result == null || !mounted) {
      _resumeAutofillIfPossible();
      return;
    }
    final username = result.username.trim();
    final password = result.password;
    final credential = SavedPortalCredential(
      username: username,
      password: password,
    );
    _autofillController.stop(clearPending: true);
    setState(() {
      _suspendLoginAutomation = true;
      _accountSessionBlocked = true;
    });
    try {
      await WebviewSessionCleanup.markPending();
    } catch (_) {
      if (mounted) setState(() => _statusText = '无法记录待清理会话，请重试。');
      return;
    }
    if (!mounted) return;
    if (result.rememberPassword) {
      await AuthCredentialsService.instance.save(
        username: username,
        password: password,
        source: scheduleSource,
      );
    } else {
      await AutoSyncService.handleCredentialCleared();
    }
    if (!mounted) return;
    setState(() {
      _savedCredential = result.rememberPassword ? credential : null;
      _activeCredential = credential;
      _rememberPassword = result.rememberPassword;
      _awaitingSecurityVerification = false;
      _awaitingManualWebLogin = false;
      _statusText =
          result.rememberPassword
              ? LoginFlowText.switchingSavedCredentialSession
              : LoginFlowText.temporaryCredentialLogin;
    });
    if (!await _resetLoginSession() || !mounted) return;
    setState(() => _suspendLoginAutomation = false);
    _autofillController.setPending(true);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!mounted || _suspendLoginAutomation) return;
    await _autofillSavedCredential(autoSubmit: true);
    _scheduleAutofillBurst();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.rememberPassword
              ? LoginFlowText.savedCredentialStored(credential.maskedUsername)
              : LoginFlowText.temporaryCredentialUsed(
                credential.maskedUsername,
              ),
        ),
      ),
    );
  }

  Future<void> _autoFetch({bool skipWarmup = false}) async {
    if (_accountSessionBlocked ||
        _isFetching ||
        _isInteractingWithDialog ||
        _waitingForSemesterChoice) {
      return;
    }
    _detectedSemesterOptions = const [];
    _catalogPersistence = null;
    _stopVerificationWait(clearAwaiting: true);
    await _loginFlowCoordinator.startAutoFetch(
      selectedSemesterCode: _selectedSemesterCode,
      chunkState: _chunkState,
      warmupDelay: skipWarmup ? Duration.zero : autoFetchWarmupDelay,
      bridgeCall: bridgeCall,
      executeScript: _webviewAdapter.executeScript,
      isStillFetching: () => mounted && _isFetching,
      applyState: _applyState,
      onCatalogUnavailable: _fetchWithSemester,
    );
  }

  Future<void> _fetchWithSemester(String semester) async {
    await _catalogPersistence;
    if (!mounted || !_isFetching) return;
    _recommendedSemesterCode = semester.isEmpty ? null : semester;
    var targetSemester = _selectedSemesterCode;
    if (targetSemester == null &&
        !_userChoseSemesterMode &&
        _detectedSemesterOptions.length >= 2) {
      setState(() {
        _isFetching = false;
        _waitingForSemesterChoice = true;
        _statusText = '已识别教务学期，请选择要导入的学期。';
      });
      final selection = await _showSemesterPicker(
        options: _detectedSemesterOptions,
        title: '选择要导入的学期',
        allowAutomatic: false,
      );
      if (!mounted) return;
      if (selection == null) return;
      targetSemester = selection.semesterCode;
      _recordSemesterChoice(targetSemester);
    }
    targetSemester ??= _recommendedSemesterCode;
    if (targetSemester == null && _detectedSemesterOptions.isNotEmpty) {
      final detectedCodes =
          _detectedSemesterOptions.map((option) => option.code).toList()
            ..sort();
      targetSemester = detectedCodes.last;
    }
    if (targetSemester == null) {
      setState(() {
        _isFetching = false;
        _statusText = LoginFlowText.emptyDetectedSemester;
      });
      return;
    }
    await _loginFlowCoordinator.fetchWithSemester(
      semester: targetSemester,
      chunkState: _chunkState,
      bridgeCall: bridgeCall,
      executeScript: _webviewAdapter.executeScript,
      onSemesterResolved: (value) => _lastDetectedSemester = value,
      applyState: _applyState,
    );
  }

  Future<LoginSemesterSelection?> _showSemesterPicker({
    required List<SemesterOption> options,
    String title = '目标学期',
    bool allowAutomatic = true,
  }) {
    return _runWhileDialogOpen(
      () => showLoginSemesterPicker(
        context: context,
        selectedSemesterCode: _selectedSemesterCode,
        optionLabels:
            options.map((option) {
              return option.normalizedName.isNotEmpty
                  ? option.normalizedName
                  : _loginFlowCoordinator.formatSemesterCode(option.code);
            }).toList(),
        optionCodes: options.map((option) => option.code).toList(),
        title: title,
        recommendedSemesterCode: _recommendedSemesterCode,
        allowAutomatic: allowAutomatic,
      ),
    );
  }

  void _recordSemesterChoice(String? semesterCode) {
    setState(() {
      _selectedSemesterCode = semesterCode;
      _userChoseSemesterMode = true;
      _waitingForSemesterChoice = false;
    });
  }

  bool _canReloadSelectedSemester({required bool retryFromEmpty}) {
    final url = _currentUrl;
    return mounted &&
        _isWebviewReady &&
        !_awaitingVerificationContinuation &&
        !_verificationRedirecting &&
        (!_suspendLoginAutomation || retryFromEmpty) &&
        url != null &&
        !loginFetchService.isLoginUrl(url) &&
        loginFetchService.shouldAutoFetch(url);
  }

  Future<void> _pickTargetSemester({String? excludeSemesterCode}) async {
    if (_isFetching || _isInteractingWithDialog) return;
    final selection = await _showSemesterPicker(
      options:
          _semesterOptions
              .where((option) => option.code != excludeSemesterCode)
              .toList(),
      title: excludeSemesterCode == null ? '目标学期' : '选择其他学期',
      allowAutomatic: excludeSemesterCode == null,
    );
    if (selection == null || !mounted) return;
    _recordSemesterChoice(selection.semesterCode);
    final retryFromEmpty = excludeSemesterCode != null;
    if (_canReloadSelectedSemester(retryFromEmpty: retryFromEmpty)) {
      if (retryFromEmpty) _suspendLoginAutomation = false;
      await _autoFetch(skipWarmup: true);
    }
  }

  Future<void> _handleSemesterOptions(List<SemesterOption> options) async {
    if (!mounted || options.isEmpty) return;
    final byCode = {for (final option in _semesterOptions) option.code: option};
    for (final option in options) {
      byCode[option.code] = option;
    }
    int descending(SemesterOption left, SemesterOption right) =>
        right.normalizedCode.compareTo(left.normalizedCode);
    setState(() {
      _detectedSemesterOptions = [...options]..sort(descending);
      _semesterOptions = byCode.values.toList()..sort(descending);
    });
    try {
      final provider = context.read<ScheduleProvider>();
      await _activeSourceReady;
      if (!mounted) return;
      await provider.mergeKnownSemesterOptions(options, source: scheduleSource);
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
    }
  }

  void _handleMessage(String message) {
    if (!mounted || _disposingLoginFlow || _accountSessionBlocked) return;
    _loginFlowCoordinator.handleBridgeMessage(
      message: message,
      chunkState: _chunkState,
      applyState: _applyState,
      onSemesterReady: _fetchWithSemester,
      fallbackSemester: _selectedSemesterCode,
      onSemesterOptions: (options) {
        _catalogPersistence = _handleSemesterOptions(options);
      },
      onPayloadReady: _processData,
      onLoginError: (error) {
        unawaited(_handleLoginError(error));
      },
      onAutofillStatus: _handleAutofillStatus,
      onAutofillResult: _handleAutofillResult,
      emptySemesterMessage: LoginFlowText.emptyDetectedSemester,
    );
  }

  Future<void> _processData(String jsonStr) async {
    String? switchFrom;
    final persistLoginSession = _rememberPassword;
    await _loginFlowCoordinator.processFetchedData(
      context: context,
      jsonStr: jsonStr,
      semester: _lastDetectedSemester,
      semesterOptions: _detectedSemesterOptions,
      persistLoginSession: persistLoginSession,
      beforeComplete: persistLoginSession ? null : _cleanupTemporarySession,
      applyState: _applyState,
      confirmEmpty: (semester) async {
        if (!mounted || _disposingLoginFlow) return false;
        final provider = context.read<ScheduleProvider>();
        final byCode = {
          for (final option in _semesterOptions) option.normalizedCode: option,
          for (final option in provider.knownSemesterCatalog)
            option.normalizedCode: option,
        };
        setState(() {
          _semesterOptions =
              byCode.values.toList()..sort(
                (left, right) =>
                    right.normalizedCode.compareTo(left.normalizedCode),
              );
        });
        final action = await _runWhileDialogOpen(
          () => showEmptySemesterDialog(
            context: context,
            semesterLabel: _loginFlowCoordinator.formatSemesterCode(semester),
            canPickAnother: _semesterOptions.any(
              (option) => option.code != semester,
            ),
          ),
          resumeAutofillOnClose: false,
        );
        if (action == EmptySemesterAction.pickAnother) {
          switchFrom = semester;
        }
        return action == EmptySemesterAction.save;
      },
    );
    if (mounted && switchFrom != null) {
      await _pickTargetSemester(excludeSemesterCode: switchFrom);
    }
  }

  Widget buildLoginFlowPage({
    Color? activeBackgroundColor,
    Color? idleBackgroundColor,
    TextStyle? statusTextStyle,
  }) {
    final selectedSemesterLabel =
        _selectedSemesterCode == null
            ? null
            : _semesterOptions
                .where((option) => option.code == _selectedSemesterCode)
                .map((option) => option.normalizedName)
                .where((name) => name.isNotEmpty)
                .cast<String?>()
                .firstWhere(
                  (value) => value != null && value.isNotEmpty,
                  orElse:
                      () => _loginFlowCoordinator.formatSemesterCode(
                        _selectedSemesterCode!,
                      ),
                );
    return LoginFlowScaffold(
      isFetching: _isFetching,
      canManualFetch: _isWebviewReady,
      rememberPassword: _rememberPassword,
      activeCredential: _activeCredential,
      hasSavedCredential: _savedCredential != null,
      selectedSemesterCode: _selectedSemesterCode,
      selectedSemesterLabel: selectedSemesterLabel,
      statusText: _statusText,
      onOpenCredentialEditor: _openCredentialEditor,
      onClearSavedCredential: _clearSavedCredential,
      onPickTargetSemester: _pickTargetSemester,
      onAutoFetch: () async {
        if (_waitingForSemesterChoice) {
          await _pickTargetSemester();
        } else {
          await _autoFetch();
        }
      },
      onRememberPasswordChanged: (value) async {
        if (value) {
          await _openCredentialEditor(force: _savedCredential == null);
          return;
        }
        await _clearSavedCredential(showToast: false);
      },
      activeBackgroundColor: activeBackgroundColor,
      idleBackgroundColor: idleBackgroundColor,
      statusTextStyle: statusTextStyle,
      content:
          _isWebviewReady
              ? _webviewAdapter.buildView()
              : const Center(child: CircularProgressIndicator()),
    );
  }
}
