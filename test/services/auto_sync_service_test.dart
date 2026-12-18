import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/auth_credentials_service.dart';
import 'package:hai_schedule/services/auto_sync_service.dart';
import 'package:hai_schedule/services/schedule_provider.dart';
import 'package:hai_schedule/services/app_repositories.dart';
import 'package:hai_schedule/utils/app_platform.dart';
import 'package:hai_schedule/services/webview_session_cleanup.dart';

import '../test_helpers/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const autoSyncChannel = MethodChannel('hai_schedule/auto_sync');
  const nativeCredentialsChannel = MethodChannel(
    'hai_schedule/native_credentials',
  );

  final channelCalls = <String>[];
  final autoSyncCalls = <MethodCall>[];
  late bool failCancelBackgroundSync;

  setUpAll(() {
    SecureStorageMock.install();
  });

  tearDownAll(() {
    SecureStorageMock.uninstall();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppStorage.instance.resetForTesting();
    SecureStorageMock.clear();
    AutoSyncService.debugForceAndroid = true;
    AuthCredentialsService.debugForceAndroid = true;
    AppStorage.debugForceAndroid = true;
    AppPlatform.debugOverride = const FakeAppPlatform(android: true);
    channelCalls.clear();
    autoSyncCalls.clear();
    failCancelBackgroundSync = false;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(autoSyncChannel, (call) async {
          channelCalls.add(call.method);
          autoSyncCalls.add(call);
          if (call.method == 'cancelBackgroundSync' &&
              failCancelBackgroundSync) {
            throw PlatformException(
              code: 'cancel_failed',
              message: 'cancel failed',
            );
          }
          return true;
        });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeCredentialsChannel, (call) async {
          channelCalls.add(call.method);
          return switch (call.method) {
            'saveCredential' => true,
            'clearCredential' => true,
            'saveCookieSnapshot' => true,
            'clearCookieSnapshot' => true,
            'loadCookieSnapshot' => null,
            'loadCredential' => null,
            _ => null,
          };
        });
  });

  tearDown(() {
    AutoSyncService.debugForceAndroid = null;
    AuthCredentialsService.debugForceAndroid = null;
    AppStorage.debugForceAndroid = null;
    AppPlatform.debugOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(autoSyncChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeCredentialsChannel, null);
  });

  test(
    'cookie snapshot writes are source scoped and never revive invalid auth',
    () async {
      final storage = AppStorage.instance;
      const graduate = ScheduleSource.graduate;
      const undergrad = ScheduleSource.undergraduate;
      await storage.saveCookieSnapshot('sid=undergrad', source: undergrad);
      await storage.setSyncInvalidationFlag(true, source: graduate);
      await storage.saveActiveScheduleSource(undergrad);
      await storage.saveCookieSnapshot('sid=old', source: graduate);

      expect(await storage.loadSyncInvalidationFlag(source: graduate), isTrue);
      expect(await storage.loadCookieSnapshot(source: graduate), isNull);
      expect(await storage.loadCookieSnapshot(), 'sid=undergrad');
      await storage.clearCookieSnapshot(source: graduate);
      expect(await storage.loadCookieSnapshot(), 'sid=undergrad');
    },
  );

  test(
    'a source switch discards the in-flight attempt without marking the new source failed',
    () async {
      final storage = AppStorage.instance;
      const graduate = ScheduleSource.graduate;
      const undergrad = ScheduleSource.undergraduate;
      await storage.saveActiveSemesterCode('20251');
      await storage.saveCookieSnapshot('sid=graduate', source: graduate);
      AppPlatform.debugOverride = const FakeAppPlatform();
      final provider = ScheduleProvider();
      addTearDown(provider.dispose);
      await provider.ready;
      AppPlatform.debugOverride = const FakeAppPlatform(android: true);
      final reachedCookieRead = Completer<void>();
      final resumeCookieRead = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(autoSyncChannel, (call) async {
            autoSyncCalls.add(call);
            if (call.method == 'getCookie' && !reachedCookieRead.isCompleted) {
              reachedCookieRead.complete();
              await resumeCookieRead.future;
              throw StateError('old read failed');
            }
            return null;
          });

      final attempt = AutoSyncService.tryAutoSync(provider, force: true);
      await reachedCookieRead.future.timeout(const Duration(seconds: 5));
      expect(
        (await storage.loadAutoSyncRecord(source: graduate)).state,
        'syncing',
      );
      await storage.saveActiveScheduleSource(undergrad);
      await storage.saveActiveSemesterCode('20252');
      final next = DateTime(2026, 12, 20, 8);
      await SyncRepository().saveStatus(
        state: 'success',
        nextSyncTime: next,
        scheduleSource: undergrad,
      );
      resumeCookieRead.complete();

      expect((await attempt).attempted, isFalse);
      expect(
        (await storage.loadAutoSyncRecord(source: graduate)).state,
        'idle',
      );
      final current = await storage.loadAutoSyncRecord(source: undergrad);
      expect(current.state, 'success');
      expect(current.nextSyncTime, next);
      expect(
        autoSyncCalls.map((call) => call.method),
        isNot(contains('cancelBackgroundSync')),
      );
    },
  );

  test(
    'native invalidation prevents secure credentials from being replayed',
    () async {
      await AuthCredentialsService.instance.save(
        username: 'fixture',
        password: 'fixture-password',
      );
      final old = await AppStorage.instance.loadAuthGeneration(
        ScheduleSource.graduate,
      );
      await AppStorage.instance.setSyncInvalidationFlag(
        true,
        source: ScheduleSource.graduate,
      );
      channelCalls.clear();
      expect(await AuthCredentialsService.instance.load(), isNull);
      expect(SecureStorageMock.read('portal_username'), isNull);
      expect(SecureStorageMock.read('portal_password'), isNull);
      expect(channelCalls, isNot(contains('saveCredential')));
      expect(
        await AppStorage.instance.loadAuthGeneration(ScheduleSource.graduate),
        old,
      );
      await AuthCredentialsService.instance.save(
        username: 'fixture-new',
        password: 'fixture-password-new',
      );
      expect(
        await AppStorage.instance.loadAuthGeneration(ScheduleSource.graduate),
        greaterThan(old),
      );
      expect(await AppStorage.instance.loadSyncInvalidationFlag(), isFalse);
    },
  );

  test(
    'handleCredentialCleared invalidates then clears native state in order',
    () async {
      await AuthCredentialsService.instance.save(
        username: '20250001',
        password: 'secret',
      );
      await AppStorage.instance.saveCookieSnapshot('foo=bar');
      channelCalls.clear();

      await AutoSyncService.handleCredentialCleared();

      expect(channelCalls, <String>[
        'cancelBackgroundSync',
        'clearCredential',
        'clearCookieSnapshot',
        'clearCookies',
      ]);
      expect(await AppStorage.instance.loadSyncInvalidationFlag(), isTrue);
      expect(SecureStorageMock.read('portal_username'), isNull);
      expect(SecureStorageMock.read('portal_password'), isNull);
      expect(SecureStorageMock.read('last_auto_sync_cookie'), isNull);
    },
  );

  test(
    'handleCredentialCleared continues clearing after alarm cancellation failure',
    () async {
      await AuthCredentialsService.instance.save(
        username: '20250001',
        password: 'secret',
      );
      await AppStorage.instance.saveCookieSnapshot('foo=bar');
      channelCalls.clear();
      failCancelBackgroundSync = true;

      await AutoSyncService.handleCredentialCleared();

      expect(channelCalls, <String>[
        'cancelBackgroundSync',
        'clearCredential',
        'clearCookieSnapshot',
        'clearCookies',
      ]);
      expect(await AppStorage.instance.loadSyncInvalidationFlag(), isTrue);
      expect(SecureStorageMock.read('portal_username'), isNull);
      expect(SecureStorageMock.read('portal_password'), isNull);
      expect(SecureStorageMock.read('last_auto_sync_cookie'), isNull);
    },
  );

  test(
    'Windows credential clear requests cleanup on the next opening',
    () async {
      AutoSyncService.debugForceAndroid = null;
      AuthCredentialsService.debugForceAndroid = null;
      AppStorage.debugForceAndroid = null;
      AppPlatform.debugOverride = const FakeAppPlatform(windows: true);
      await AutoSyncService.handleCredentialCleared();
      expect(await WebviewSessionCleanup.isPending(), isTrue);
      expect(channelCalls, isNot(contains('clearCookies')));
    },
  );

  test(
    'ensureBackgroundSchedule cancels native alarm for undergraduate',
    () async {
      await AppStorage.instance.saveActiveScheduleSource(
        ScheduleSource.undergraduate,
      );
      await AppStorage.instance.saveAutoSyncSettings('daily');
      autoSyncCalls.clear();

      await AutoSyncService.ensureBackgroundSchedule(
        credentialReadyOverride: true,
      );

      final cancelCalls =
          autoSyncCalls
              .where((call) => call.method == 'cancelBackgroundSync')
              .toList();
      expect(cancelCalls, hasLength(1));
      expect(
        cancelCalls.single.arguments,
        containsPair('source', ScheduleSource.undergraduate.value),
      );
      expect(
        await AppStorage.instance.loadActiveScheduleSource(),
        ScheduleSource.undergraduate,
      );
      expect(
        (await AppStorage.instance.loadAutoSyncRecord()).nextSyncTime,
        isNull,
      );
    },
  );
}
