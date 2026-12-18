import 'package:flutter_test/flutter_test.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/models/semester_option.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/schedule_provider.dart';
import 'package:hai_schedule/utils/app_storage_schema.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = AppStorage.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    storage.resetForTesting();
    SecureStorageMock.install();
  });

  tearDown(SecureStorageMock.uninstall);

  test(
    'new empty semester does not inherit a legacy sync or rewrite attribution',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        AppStorageSchema.lastFetchTimeKey,
        DateTime(2026, 8, 1).toIso8601String(),
      );
      await prefs.setString(AppStorageSchema.lastStateSemesterCodeKey, '20251');
      await storage.saveSemesterArchive(
        semesterCode: '20252',
        courses: const [],
        makeActive: true,
      );

      expect(await storage.loadSemesterSyncRecord('20252'), isNull);
      final snapshot = await storage.loadAutoSyncRecord(semesterCode: '20252');
      expect(snapshot.lastFetchTime, isNull);
      expect(snapshot.stateSemesterCode, '20251');
      expect(
        prefs.getString(AppStorageSchema.lastStateSemesterCodeKey),
        '20251',
      );
      expect(
        prefs.containsKey(AppStorageSchema.semesterSyncRecordsKey),
        isFalse,
      );
    },
  );

  test(
    'queued semester catalog writes stay in their captured source',
    () async {
      await storage.saveActiveScheduleSource(ScheduleSource.graduate);
      final provider = ScheduleProvider();
      await provider.ready;

      final queued = [
        provider.mergeKnownSemesterOptions(const [
          SemesterOption(code: '20251', name: '研究生'),
        ]),
        provider.mergeKnownSemesterOptions(const [
          SemesterOption(code: '20252', name: '研究生'),
        ]),
      ];
      await storage.saveActiveScheduleSource(ScheduleSource.undergraduate);
      await Future.wait(queued);
      expect(provider.knownSemesterCatalog, isEmpty);
      expect(
        await storage.loadSemesterCatalog(source: ScheduleSource.undergraduate),
        isEmpty,
      );
      expect(
        (await storage.loadSemesterCatalog(
          source: ScheduleSource.graduate,
        )).map((item) => item.normalizedCode),
        ['20252', '20251'],
      );
    },
  );
}
