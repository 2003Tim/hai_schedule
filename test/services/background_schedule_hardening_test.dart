import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hai_schedule/models/course.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/services/api_service.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/dio_client.dart';
import 'package:hai_schedule/utils/app_storage_schema.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = AppStorage.instance;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    storage.resetForTesting();
  });

  test('an incomplete subsequent page rejects all aggregated rows', () async {
    final client = DioClient(
      options: BaseOptions(baseUrl: 'https://ehall.hainanu.edu.cn'),
    );
    var pages = 0;
    client.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          pages++;
          handler.resolve(
            Response<Map<String, Object?>>(
              requestOptions: request,
              statusCode: 200,
              data: {
                'code': '0',
                'datas': {
                  'schedule':
                      pages == 1
                          ? {
                            'rows': List.generate(
                              100,
                              (index) => {'id': index},
                            ),
                          }
                          : {'total': 100},
                },
              },
            ),
          );
        },
      ),
    );
    await expectLater(
      ApiService(dioClient: client).fetchGraduateScheduleRaw(semester: '20251'),
      throwsA(
        isA<ApiException>().having(
          (error) => error.toString(),
          'reason',
          contains('缺少 rows'),
        ),
      ),
    );
    expect(pages, 2);
  });

  test('legacy catalog string loads without a typed preference cast', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      AppStorageSchema.semesterCatalogKey,
      '[{"code":"20251","name":"旧版学期"}]',
    );
    expect((await storage.loadSemesterCatalog()).single.normalizedName, '旧版学期');
  });

  test(
    'background commit preserves the viewed term and rejects stale generation and empty payloads',
    () async {
      const source = ScheduleSource.graduate;
      await storage.saveSemesterArchive(
        semesterCode: '20251',
        courses: [],
        makeActive: true,
      );
      final course = Course(
        id: 'course',
        code: 'course',
        name: '测试课程',
        className: '',
        teacher: '',
        college: '',
        credits: 1,
        totalHours: 0,
        semester: '20251',
        slots: [],
      );
      Future<bool> commit({
        String semester = '20251',
        int generation = 0,
        List<Course>? courses,
      }) => storage.storeBackgroundSchedule(
        source: source,
        semester: semester,
        authGeneration: generation,
        courses: courses ?? [course],
        rawScheduleJson: '{}',
        semesterStart: DateTime(2025, 9, 1),
        fetchedAt: DateTime(2025, 9, 2),
        syncSource: 'test',
        diffSummary: '',
        message: 'test',
      );
      expect(await commit(courses: []), isFalse);
      expect(await commit(semester: '20252'), isFalse);
      await storage.bumpAuthGeneration(source);
      expect(await commit(), isFalse);
      final generation = await storage.loadAuthGeneration(source);
      expect(await commit(generation: generation), isTrue);
      expect(await storage.loadActiveSemesterCode(), '20251');
      expect(
        (await storage.loadSemesterArchive('20251'))!.courses.single.id,
        'course',
      );
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(
        prefs.getString(AppStorageSchema.scheduleArchiveKey)!,
      );
      expect(raw['20251']['semesterStart'], '2025-09-01');
    },
  );
}
