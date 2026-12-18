import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hai_schedule/models/course.dart';
import 'package:hai_schedule/models/schedule_parser.dart';
import 'package:hai_schedule/models/semester_option.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/schedule_provider.dart';
import 'package:hai_schedule/utils/app_storage_schema.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppStorage.instance.resetForTesting();
  });

  test(
    'first semester record write preserves attributed legacy sync',
    () async {
      const oldSemester = '20252';
      const newSemester = '20261';
      final oldTime = DateTime.utc(2026, 3, 2);
      final newTime = DateTime.utc(2026, 9, 1);
      final storage = AppStorage.instance;
      await storage.saveSemesterArchive(
        semesterCode: oldSemester,
        courses: [
          _course(id: 'math', code: 'MATH', name: '数学', semester: oldSemester),
        ],
        makeActive: true,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        AppStorageSchema.lastStateSemesterCodeKey,
        oldSemester,
      );
      await prefs.setString(AppStorageSchema.lastStateKey, 'success');
      await prefs.setString(
        AppStorageSchema.lastFetchTimeKey,
        oldTime.toIso8601String(),
      );
      await storage.saveSemesterArchive(
        semesterCode: newSemester,
        courses: [],
        makeActive: true,
      );

      expect(await storage.loadSemesterSyncRecord(newSemester), isNull);
      expect(
        (await storage.loadSemesterSyncRecord(
          oldSemester,
        ))?.lastSyncTime.toUtc(),
        oldTime,
      );
      expect(
        prefs.containsKey(AppStorageSchema.semesterSyncRecordsKey),
        isFalse,
      );

      await storage.saveSemesterSyncRecord(
        semesterCode: newSemester,
        count: 0,
        lastSyncTime: newTime,
      );
      final oldRecord = await storage.loadSemesterSyncRecord(oldSemester);
      final newRecord = await storage.loadSemesterSyncRecord(newSemester);
      expect(oldRecord?.count, 1);
      expect(oldRecord?.lastSyncTime.toUtc(), oldTime);
      expect(newRecord?.count, 0);
      expect(newRecord?.lastSyncTime.toUtc(), newTime);
      expect(
        prefs.getString(AppStorageSchema.lastStateSemesterCodeKey),
        oldSemester,
      );
    },
  );

  test('confirmed-empty flag follows the active semester and reload', () async {
    final provider = ScheduleProvider();
    await provider.ready;
    await provider.createSemester('20252');
    expect(provider.activeSemesterConfirmedEmpty, isFalse);

    final storage = AppStorage.instance;
    await storage.saveSemesterSyncRecord(
      semesterCode: '20252',
      count: 0,
      lastSyncTime: DateTime.utc(2026, 3, 2),
    );
    provider.notifyActiveSemesterSyncRecorded('20252', 0);
    expect(provider.activeSemesterConfirmedEmpty, isTrue);

    await provider.createSemester('20261');
    expect(provider.activeSemesterConfirmedEmpty, isFalse);
    provider.notifyActiveSemesterSyncRecorded('20252', 0);
    expect(provider.activeSemesterConfirmedEmpty, isFalse);
    await provider.switchSemester('20252');
    expect(provider.activeSemesterConfirmedEmpty, isTrue);
  });

  test(
    'cold start selects the restored semester week, not the fallback week',
    () async {
      await AppStorage.instance.saveSemesterArchive(
        semesterCode: '20261',
        courses: [
          _course(id: 'math', code: 'MATH', name: '数学', semester: '20261'),
        ],
        makeActive: true,
      );
      final provider = ScheduleProvider(now: () => DateTime(2026, 12, 15));
      await provider.ready;

      expect(provider.currentSemesterCode, '20261');
      expect(provider.currentWeek, 15);
      expect(provider.selectedWeek, 15);

      provider.selectWeek(1);
      await provider.reloadFromStorage();
      expect(provider.selectedWeek, 1);
    },
  );

  test('import resets the week only when the semester changes', () async {
    final provider = ScheduleProvider(now: () => DateTime(2026, 12, 15));
    await provider.ready;
    await provider.createSemester('20252');
    provider.selectWeek(4);

    await provider.setCourses([], semesterCode: '20261');
    expect(provider.selectedWeek, 15);
    provider.selectWeek(7);
    await provider.setCourses([], semesterCode: '20261');
    expect(provider.selectedWeek, 7);

    await provider.switchSemester('20252');
    expect(provider.selectedWeek, provider.weekCalc.totalWeeks);
    await provider.switchSemester('20261');
    expect(provider.selectedWeek, 15);
  });

  test(
    'ScheduleProvider uses inferred semester start from imported payload',
    () async {
      final provider = ScheduleProvider();
      await provider.ready;

      final payload = _samplePayload();
      await provider.setCourses(
        ScheduleParser.parseApiResponse(payload),
        semesterCode: '20251',
        rawScheduleJson: jsonEncode(payload),
      );

      expect(provider.weekCalc.semesterStart, DateTime(2025, 9, 8));
      expect(provider.weekCalc.getWeekNumber(DateTime(2025, 9, 22)), 3);

      final mondaySlots = provider.getDisplaySlotsForDay(3, DateTime.monday);
      expect(
        mondaySlots.any(
          (slot) =>
              slot.isActive &&
              slot.slot.startSection == 1 &&
              slot.slot.endSection == 2,
        ),
        isTrue,
      );
    },
  );

  test('goToToday jumps when date is inside the active semester', () async {
    final provider = ScheduleProvider();
    await provider.ready;

    await provider.createSemester('20251');
    provider.selectWeek(1);

    final result = provider.goToToday(DateTime(2025, 9, 22));

    expect(result, ScheduleTodayNavigationResult.success);
    expect(provider.currentWeek, 4);
    expect(provider.selectedWeek, 4);
  });

  test(
    'goToToday keeps position when date is outside the active semester',
    () async {
      final provider = ScheduleProvider();
      await provider.ready;

      await provider.createSemester('20251');
      provider.selectWeek(5);

      final result = provider.goToToday(DateTime(2026, 2, 1));

      expect(result, ScheduleTodayNavigationResult.outOfRange);
      expect(provider.selectedWeek, 5);
    },
  );

  test(
    'merging semester catalog does not create semester containers implicitly',
    () async {
      final provider = ScheduleProvider();
      await provider.ready;

      await provider.mergeKnownSemesterOptions(const <SemesterOption>[
        SemesterOption(code: '20251', name: '2025-2026学年 第一学期'),
        SemesterOption(code: '20252', name: '2025-2026学年 第二学期'),
      ]);

      expect(provider.availableSemesterCodes, isEmpty);
      expect(provider.knownSemesterCatalog, hasLength(2));
      expect(provider.availableSemesterOptions.map((item) => item.code), [
        '20252',
        '20251',
      ]);
    },
  );

  test(
    'setCourses refreshes known semester catalog saved before sync completes',
    () async {
      final provider = ScheduleProvider();
      await provider.ready;

      await AppStorage.instance.saveSemesterCatalog(const <SemesterOption>[
        SemesterOption(code: '20252', name: '2025-2026学年 第二学期'),
      ]);

      await provider.setCourses(
        ScheduleParser.parseApiResponse(_samplePayload()),
        semesterCode: '20252',
        rawScheduleJson: jsonEncode(_samplePayload()),
      );

      expect(provider.knownSemesterCatalog, const <SemesterOption>[
        SemesterOption(code: '20252', name: '2025-2026学年 第二学期'),
      ]);
    },
  );

  test(
    'setCourses serializes overlapping writes and keeps the last result',
    () async {
      final provider = ScheduleProvider();
      await provider.ready;

      final firstWrite = provider.setCourses([
        _course(id: 'first', code: 'FIRST001', name: '第一门课', semester: '20251'),
      ], semesterCode: '20251');
      final secondWrite = provider.setCourses([
        _course(
          id: 'second',
          code: 'SECOND001',
          name: '第二门课',
          semester: '20252',
        ),
      ], semesterCode: '20252');

      await Future.wait([firstWrite, secondWrite]);

      expect(provider.currentSemesterCode, '20252');
      expect(provider.courses, hasLength(1));
      expect(provider.courses.single.id, 'second');

      final firstArchive = await AppStorage.instance.loadSemesterArchive(
        '20251',
      );
      final secondArchive = await AppStorage.instance.loadSemesterArchive(
        '20252',
      );
      expect(firstArchive?.courses.single.id, 'first');
      expect(secondArchive?.courses.single.id, 'second');
    },
  );
}

Map<String, dynamic> _samplePayload() {
  return {
    'datas': {
      'cxkb': {
        'rows': [
          {
            'WID': '836080d7e7dc47be9f1ebb37fc6e09c8',
            'KCMC': '人工智能',
            'KCDM': 'SX81232007',
            'BJMC': '人工智能25计科6选3',
            'RKJS': '齐琦,李华,白晓东,张志才',
            'KKDW_DISPLAY': '计算机科学与技术学院',
            'XF': 2.0,
            'ZXS': 32.0,
            'XNXQDM_DISPLAY': '2025-2026学年 第一学期',
            'XQDM_DISPLAY': '海甸校区',
            'SKFSDM_DISPLAY': '讲授',
            'SCSKRQ': '2025-09-22',
            'PKSJ':
                '3-4,6-7周 星期一[1-2节];8-11周 星期一[1-2节];12-15周 星期一[1-2节];20周 星期一[3-6节];20周 星期二[2-5节]',
            'PKSJDD':
                '3-4,6-7周 星期一[1-2节](海甸)2-106;8-11周 星期一[1-2节](海甸)2-106;12-15周 星期一[1-2节](海甸)2-106;20周 星期一[3-6节](海甸)5-102;20周 星期二[2-5节](海甸)5-102',
          },
        ],
      },
    },
  };
}

Course _course({
  required String id,
  required String code,
  required String name,
  required String semester,
}) {
  return Course(
    id: id,
    code: code,
    name: name,
    className: '$name 班',
    teacher: '测试老师',
    college: '测试学院',
    credits: 2,
    totalHours: 32,
    semester: semester,
    slots: [
      ScheduleSlot(
        courseId: id,
        courseName: name,
        weekday: 1,
        startSection: 1,
        endSection: 2,
        location: '测试教室',
        weekRanges: [WeekRange(start: 1, end: 16)],
      ),
    ],
  );
}
