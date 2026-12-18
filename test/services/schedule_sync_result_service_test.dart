import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';

import 'package:hai_schedule/models/course.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/models/semester_option.dart';
import 'package:hai_schedule/screens/semester_management_screen.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/schedule_provider.dart';
import 'package:hai_schedule/services/schedule_sync_result_service.dart';

import '../test_helpers/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const notificationsChannel = MethodChannel(
    'dexterous.com/flutter/local_notifications',
  );
  const homeWidgetChannel = MethodChannel('es.antonborri.home_widget');
  const autoSyncChannel = MethodChannel('hai_schedule/auto_sync');
  const nativeCredentialsChannel = MethodChannel(
    'hai_schedule/native_credentials',
  );

  setUpAll(() {
    SecureStorageMock.install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, (call) async {
          if (call.method == 'pendingNotificationRequests') {
            return <Object?>[];
          }
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(homeWidgetChannel, (call) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(autoSyncChannel, (call) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          nativeCredentialsChannel,
          (call) async => null,
        );
  });

  tearDownAll(() {
    SecureStorageMock.uninstall();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(homeWidgetChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(autoSyncChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeCredentialsChannel, null);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppStorage.instance.resetForTesting();
    SecureStorageMock.clear();
  });

  test(
    'applySuccessfulSync diffs against the target semester archive',
    () async {
      final provider = ScheduleProvider();
      await provider.ready;

      await provider.setCourses(
        [_course(code: 'ACTIVE', name: '当前学期课程', location: 'A-101')],
        semesterCode: '20251',
        rawScheduleJson: jsonEncode({'semester': '20251'}),
      );
      await AppStorage.instance.saveSemesterArchive(
        semesterCode: '20252',
        rawScheduleJson: jsonEncode({'semester': '20252'}),
        courses: [_course(code: 'MATH001', name: '高等数学', location: 'B-201')],
      );

      final result = await ScheduleSyncResultService().applySuccessfulSync(
        provider: provider,
        courses: [_course(code: 'MATH001', name: '高等数学', location: 'B-202')],
        rawScheduleJson: jsonEncode({'semester': '20252', 'updated': true}),
        source: 'login_fetch',
        semesterCode: '20252',
      );

      expect(result.diffSummary, '调整 1 门');
    },
  );

  test('an unconfirmed empty result never replaces an archive', () async {
    final provider = ScheduleProvider();
    await provider.ready;
    await provider.setCourses([
      _course(code: 'KEEP', name: '保留课程', location: 'A-101'),
    ], semesterCode: '20251');

    await expectLater(
      ScheduleSyncResultService().applySuccessfulSync(
        provider: provider,
        courses: const [],
        rawScheduleJson: '{}',
        source: 'background',
        semesterCode: '20251',
      ),
      throwsStateError,
    );

    expect(provider.courses.single.code, 'KEEP');
    expect((await AppStorage.instance.loadCourses()).single.code, 'KEEP');
    expect(await AppStorage.instance.loadSemesterSyncRecord('20251'), isNull);
  });

  test('a confirmed empty semester is saved, selected and unlocked', () async {
    final provider = ScheduleProvider();
    await provider.ready;

    await ScheduleSyncResultService().applySuccessfulSync(
      provider: provider,
      courses: const [],
      rawScheduleJson: '{}',
      source: 'login_fetch',
      semesterCode: '20252',
      allowEmpty: true,
    );

    final record = await AppStorage.instance.loadSemesterSyncRecord('20252');
    expect(record?.count, 0);
    expect(record?.lastSyncTime, isNotNull);
    expect(provider.hasSyncedAtLeastOneSemester, isTrue);
    expect(provider.currentSemesterCode, '20252');
    expect(provider.availableSemesterCodes, contains('20252'));
    final restarted = ScheduleProvider();
    await restarted.ready;
    expect(restarted.currentSemesterCode, '20252');
    expect(restarted.courses, isEmpty);
    expect(restarted.hasSyncedAtLeastOneSemester, isTrue);
  });

  test(
    'catalog discoveries merge without imports and stay source scoped',
    () async {
      final provider = ScheduleProvider();
      await provider.ready;
      await Future.wait([
        provider.mergeKnownSemesterOptions(const [
          SemesterOption(code: '20251', name: '研究生 秋'),
        ]),
        provider.mergeKnownSemesterOptions(const [
          SemesterOption(code: '20252', name: '研究生 春'),
        ]),
      ]);
      expect(provider.knownSemesterCatalog.map((item) => item.code), [
        '20252',
        '20251',
      ]);
      expect(provider.hasSyncedAtLeastOneSemester, isFalse);

      await AppStorage.instance.saveActiveScheduleSource(
        ScheduleSource.undergraduate,
      );
      await provider.reloadFromStorage();
      expect(provider.knownSemesterCatalog, isEmpty);
      await provider.mergeKnownSemesterOptions(const [
        SemesterOption(code: '20252', name: '本科 春'),
      ]);
      expect(provider.knownSemesterCatalog.single.name, '本科 春');

      await AppStorage.instance.saveActiveScheduleSource(
        ScheduleSource.graduate,
      );
      await provider.reloadFromStorage();
      expect(provider.knownSemesterCatalog.first.name, '研究生 春');
    },
  );

  testWidgets('known catalog unlocks semester creation before any sync', (
    tester,
  ) async {
    final provider = ScheduleProvider();
    await provider.ready;
    await provider.mergeKnownSemesterOptions(const [
      SemesterOption(code: '20252', name: '可选 春季'),
    ]);
    expect(provider.availableSemesterCodes, isEmpty);
    expect(provider.hasSyncedAtLeastOneSemester, isFalse);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: SemesterManagementScreen()),
      ),
    );

    expect(find.widgetWithText(FloatingActionButton, '新建学期'), findsOneWidget);
    await tester.tap(find.widgetWithText(FloatingActionButton, '新建学期'));
    await tester.pumpAndSettle();
    expect(find.text('可选 春季'), findsOneWidget);
  });
}

Course _course({
  required String code,
  required String name,
  required String location,
}) {
  return Course(
    id: code,
    code: code,
    name: name,
    className: '测试班',
    teacher: '张老师',
    college: '理学院',
    credits: 2,
    totalHours: 32,
    semester: '2025-2026学年 第二学期',
    slots: [
      ScheduleSlot(
        courseId: code,
        courseName: name,
        weekday: DateTime.monday,
        startSection: 1,
        endSection: 2,
        location: location,
        weekRanges: [WeekRange(start: 1, end: 16)],
      ),
    ],
  );
}
