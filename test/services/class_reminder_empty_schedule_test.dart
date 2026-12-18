import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hai_schedule/models/schedule_override.dart';
import 'package:hai_schedule/models/school_time.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/class_reminder_service.dart';
import 'package:hai_schedule/utils/app_platform.dart';
import 'package:hai_schedule/utils/week_calculator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'temporary arrangements retain reminders without imported courses',
    () async {
      SharedPreferences.setMockInitialValues({});
      AppStorage.instance.resetForTesting();
      AppPlatform.debugOverride = const FakeAppPlatform();
      addTearDown(() => AppPlatform.debugOverride = null);
      await AppStorage.instance.saveReminderLeadMinutes(10);

      final schoolNow = DateTime.now().toUtc().add(const Duration(hours: 8));
      final tomorrow = schoolNow.add(const Duration(days: 1));
      final day = DateTime.utc(tomorrow.year, tomorrow.month, tomorrow.day);
      final dateKey = day.toIso8601String().split('T').first;
      final weekCalc = WeekCalculator(
        semesterStart: day.subtract(Duration(days: day.weekday - 1)),
      );
      final timeConfig = SchoolTimeConfig.hainanuDefault();
      final overrides = [
        ScheduleOverride(
          id: 'temporary-reminder',
          semesterCode: '20251',
          dateKey: dateKey,
          weekday: day.weekday,
          startSection: 1,
          endSection: 2,
          type: ScheduleOverrideType.add,
          courseName: '临时安排',
        ),
      ];

      final preview = await ClassReminderService.buildPreview(
        courses: const [],
        overrides: overrides,
        weekCalc: weekCalc,
        timeConfig: timeConfig,
      );
      expect(preview, hasLength(1));

      final rebuilt = await ClassReminderService.rebuildForSchedule(
        courses: const [],
        overrides: overrides,
        weekCalc: weekCalc,
        timeConfig: timeConfig,
      );
      expect(rebuilt.snapshot.scheduledCount, 1);
    },
  );
}
