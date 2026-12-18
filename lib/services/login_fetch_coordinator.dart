import 'dart:async';

import 'package:flutter/material.dart';

import 'package:hai_schedule/models/login_fetch_coordinator_models.dart';
import 'package:hai_schedule/models/semester_option.dart';
import 'package:hai_schedule/utils/login_fetch_coordinator_text.dart';
import 'package:hai_schedule/utils/semester_code_formatter.dart'
    as semester_formatter;
import 'package:hai_schedule/services/schedule_login_fetch_service.dart';

export '../models/login_fetch_coordinator_models.dart';

class LoginFetchCoordinator {
  LoginFetchCoordinator({ScheduleLoginFetchService? loginFetchService})
    : _loginFetchService = loginFetchService ?? ScheduleLoginFetchService();

  static const fetchTimeout = Duration(seconds: 25);

  final ScheduleLoginFetchService _loginFetchService;
  Timer? _requestTimer;
  int _requestCounter = 0;
  bool _probingCatalog = false;

  String? messageForAutofillStatus(String status) {
    return LoginFetchCoordinatorText.messageForAutofillStatus(status);
  }

  LoginAutofillStateResolution resolveAutofillResult(
    LoginAutofillResult result, {
    required int attemptCount,
  }) {
    return _loginFetchService.source.isUndergraduate
        ? LoginFetchCoordinatorText.resolveUndergraduateAutofillResult(result)
        : LoginFetchCoordinatorText.resolveAutofillResult(
          result,
          attemptCount: attemptCount,
        );
  }

  bool looksLikeSemesterCode(String value) {
    return semester_formatter.looksLikeSemesterCode(value);
  }

  String formatSemesterCode(String code) {
    return semester_formatter.formatSemesterCode(code);
  }

  Future<void> startAutoFetch({
    required String? selectedSemesterCode,
    Future<void> Function(String semester)? onCatalogUnavailable,
    required LoginFetchChunkState chunkState,
    required Duration warmupDelay,
    required String bridgeCall,
    required Future<void> Function(String script) executeScript,
    required bool Function() isStillFetching,
    required ValueChanged<LoginFetchUiStateUpdate> applyState,
  }) async {
    applyState(
      LoginFetchUiStateUpdate(
        isFetching: true,
        pendingAutofill: false,
        statusText: LoginFetchCoordinatorText.initialFetchStatus(
          selectedSemesterCode,
        ),
      ),
    );

    chunkState.reset();
    if (warmupDelay > Duration.zero) await Future.delayed(warmupDelay);
    if (!isStillFetching()) return;

    try {
      _probingCatalog = true;
      final requestId = _beginRequest(
        chunkState: chunkState,
        applyState: applyState,
        onTimeout:
            selectedSemesterCode != null && onCatalogUnavailable != null
                ? () => unawaited(onCatalogUnavailable(selectedSemesterCode))
                : null,
      );
      await executeScript(
        _loginFetchService.buildDetectSemesterScript(
          bridgeCall: bridgeCall,
          requestId: requestId,
        ),
      );
    } catch (e) {
      _finishRequest(chunkState);
      if (selectedSemesterCode != null &&
          onCatalogUnavailable != null &&
          isStillFetching()) {
        await onCatalogUnavailable(selectedSemesterCode);
        return;
      }
      applyState(
        LoginFetchUiStateUpdate(
          isFetching: false,
          statusText: LoginFetchCoordinatorText.executeFailure(e),
        ),
      );
    }
  }

  Future<void> fetchWithSemester({
    required String semester,
    required LoginFetchChunkState chunkState,
    required String bridgeCall,
    required Future<void> Function(String script) executeScript,
    required ValueChanged<String> onSemesterResolved,
    required ValueChanged<LoginFetchUiStateUpdate> applyState,
  }) async {
    onSemesterResolved(semester);
    applyState(
      LoginFetchUiStateUpdate(
        isFetching: true,
        statusText: LoginFetchCoordinatorText.fetchSemesterStatus(semester),
      ),
    );

    try {
      final requestId = _beginRequest(
        chunkState: chunkState,
        applyState: applyState,
      );
      await executeScript(
        _loginFetchService.buildFetchScheduleScript(
          bridgeCall: bridgeCall,
          semester: semester,
          requestId: requestId,
        ),
      );
    } catch (e) {
      _finishRequest(chunkState);
      applyState(
        LoginFetchUiStateUpdate(
          isFetching: false,
          statusText: LoginFetchCoordinatorText.requestFailure(e),
        ),
      );
    }
  }

  void handleBridgeMessage({
    required String message,
    required LoginFetchChunkState chunkState,
    required ValueChanged<LoginFetchUiStateUpdate> applyState,
    required Future<void> Function(String semester) onSemesterReady,
    required ValueChanged<List<SemesterOption>> onSemesterOptions,
    required Future<void> Function(String jsonStr) onPayloadReady,
    required ValueChanged<String> onLoginError,
    required ValueChanged<String> onAutofillStatus,
    required ValueChanged<LoginAutofillResult> onAutofillResult,
    String? fallbackSemester,
    String emptySemesterMessage =
        LoginFetchCoordinatorText.emptySemesterMessage,
  }) {
    _loginFetchService.handleBridgeMessage(
      message: message,
      chunkState: chunkState,
      onStatus:
          (status) => applyState(LoginFetchUiStateUpdate(statusText: status)),
      onSemesterDetected: (semester) {
        _finishRequest(chunkState);
        if (semester.isEmpty && fallbackSemester != null) {
          unawaited(onSemesterReady(fallbackSemester));
          return;
        }
        if (semester.isEmpty) {
          applyState(
            LoginFetchUiStateUpdate(
              isFetching: false,
              statusText: emptySemesterMessage,
            ),
          );
          return;
        }
        unawaited(onSemesterReady(semester));
      },
      onSemesterOptions: onSemesterOptions,
      onPayloadReady: (jsonStr) {
        _finishRequest(chunkState);
        unawaited(onPayloadReady(jsonStr));
      },
      onError: (error) {
        final explicitTarget = _probingCatalog ? fallbackSemester : null;
        _finishRequest(chunkState);
        if (explicitTarget != null) {
          unawaited(onSemesterReady(explicitTarget));
          return;
        }
        applyState(
          LoginFetchUiStateUpdate(
            isFetching: false,
            statusText: LoginFetchCoordinatorText.requestFailure(error),
          ),
        );
      },
      onLoginError: onLoginError,
      onAutofillStatus: onAutofillStatus,
      onAutofillResult: onAutofillResult,
    );
  }

  Future<void> processFetchedData({
    required BuildContext context,
    required String jsonStr,
    required String? semester,
    List<SemesterOption> semesterOptions = const <SemesterOption>[],
    required bool persistLoginSession,
    Future<bool> Function(String semester)? confirmEmpty,
    Future<void> Function()? beforeComplete,
    required ValueChanged<LoginFetchUiStateUpdate> applyState,
  }) async {
    try {
      final result = await _loginFetchService.processScheduleJson(
        context: context,
        jsonStr: jsonStr,
        semester: semester,
        semesterOptions: semesterOptions,
        persistLoginSession: persistLoginSession,
        confirmEmpty: confirmEmpty,
      );

      if (!context.mounted) return;
      await beforeComplete?.call();
      if (!context.mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      final navigator = Navigator.of(context);

      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            LoginFetchCoordinatorText.successSnackBarText(
              courseCount: result.courses.length,
              cookieSnapshotCaptured: result.cookieSnapshotCaptured,
            ),
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.green,
        ),
      );

      applyState(
        const LoginFetchUiStateUpdate(
          isFetching: false,
          statusText: LoginFetchCoordinatorText.fetchCompletedStatus,
        ),
      );

      if (ModalRoute.of(context)?.isCurrent == true) {
        navigator.pop(true);
      }
    } on LoginFetchException catch (e) {
      applyState(
        LoginFetchUiStateUpdate(isFetching: false, statusText: e.message),
      );
    } catch (e) {
      applyState(
        LoginFetchUiStateUpdate(
          isFetching: false,
          statusText: LoginFetchCoordinatorText.parseFailure(e),
        ),
      );
    }
  }

  String _beginRequest({
    required LoginFetchChunkState chunkState,
    required ValueChanged<LoginFetchUiStateUpdate> applyState,
    VoidCallback? onTimeout,
  }) {
    final requestId =
        '${DateTime.now().microsecondsSinceEpoch}-${_requestCounter++}';
    chunkState.arm(requestId);
    _requestTimer?.cancel();
    _requestTimer = Timer(fetchTimeout, () {
      if (chunkState.activeRequestId != requestId) return;
      _finishRequest(chunkState);
      if (onTimeout != null) {
        onTimeout();
        return;
      }
      applyState(
        const LoginFetchUiStateUpdate(
          isFetching: false,
          statusText: LoginFetchCoordinatorText.timeoutStatus,
        ),
      );
    });
    return requestId;
  }

  void cancelRequest(LoginFetchChunkState chunkState) =>
      _finishRequest(chunkState);

  void _finishRequest(LoginFetchChunkState chunkState) {
    _requestTimer?.cancel();
    _requestTimer = null;
    _probingCatalog = false;
    chunkState.reset();
  }
}
