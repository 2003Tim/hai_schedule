import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hai_schedule/models/semester_option.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/services/api_service.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/course_repository.dart';
import 'package:hai_schedule/services/catalog_parsing_exception.dart';
import 'package:hai_schedule/services/portal_redirect_exception.dart';
import 'package:hai_schedule/services/schedule_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppStorage.instance.resetForTesting();
  });

  test(
    'syncCourse performs preflight semester catalog fetch when cache is empty',
    () async {
      final apiService = _FakeApiService(
        portalPage: const PortalPageResult(
          body: '''
          <html>
            <body>
              <select>
                <option value="20252">2025-2026学年 第二学期</option>
              </select>
            </body>
          </html>
        ''',
          contentType: 'text/html; charset=utf-8',
        ),
        schedulePayload: _sampleSchedulePayload(),
      );
      final repository = CourseRepository(
        apiService: apiService,
        storage: AppStorage.instance,
      );

      final result = await repository.syncCourse(semester: '20252');
      final options = await AppStorage.instance.loadKnownSemesterOptions();

      expect(apiService.fetchPortalHomePageCount, 1);
      expect(apiService.fetchGraduateScheduleCount, 1);
      expect(options.map((item) => item.code), ['20252']);
      expect(result.courses, hasLength(1));
    },
  );

  test(
    'syncCourse refreshes semester catalog when cache already exists',
    () async {
      await AppStorage.instance.saveKnownSemesterOptions(const [
        SemesterOption(code: '20252', name: '2025-2026学年 第二学期'),
      ]);
      final apiService = _FakeApiService(
        portalPage: const PortalPageResult(
          body: '''
          <html>
            <body>
              <select>
                <option value="20253">2026-2027学年 第一学期</option>
              </select>
            </body>
          </html>
        ''',
          contentType: 'text/html; charset=utf-8',
        ),
        schedulePayload: _sampleSchedulePayload(),
      );
      final repository = CourseRepository(
        apiService: apiService,
        storage: AppStorage.instance,
      );

      await repository.syncCourse(semester: '20252');
      final options = await AppStorage.instance.loadKnownSemesterOptions();

      expect(apiService.fetchPortalHomePageCount, 1);
      expect(apiService.fetchGraduateScheduleCount, 1);
      expect(options.map((item) => item.code), ['20253']);
    },
  );

  test(
    'fetchSemesterCatalog throws PortalRedirectException for non html content',
    () async {
      final apiService = _FakeApiService(
        portalPage: const PortalPageResult(
          body: 'PNG',
          contentType: 'image/png',
        ),
        schedulePayload: _sampleSchedulePayload(),
      );
      final repository = CourseRepository(
        apiService: apiService,
        storage: AppStorage.instance,
      );

      await expectLater(
        repository.fetchSemesterCatalog(),
        throwsA(isA<PortalRedirectException>()),
      );
    },
  );

  test('fetchSemesterCatalog saves catalog and notifies the caller', () async {
    final apiService = _FakeApiService(
      portalPage: const PortalPageResult(
        body: '''
        <html>
          <body>
            <select>
              <option value="20252">2025-2026学年 第二学期</option>
            </select>
          </body>
        </html>
      ''',
        contentType: 'text/html; charset=utf-8',
      ),
      schedulePayload: _sampleSchedulePayload(),
    );
    final repository = CourseRepository(
      apiService: apiService,
      storage: AppStorage.instance,
    );
    List<SemesterOption> notified = const <SemesterOption>[];

    final options = await repository.fetchSemesterCatalog(
      onCatalogUpdated: (nextOptions) async {
        notified = nextOptions;
      },
    );

    expect(options, isNotEmpty);
    expect(notified.map((item) => item.code), ['20252']);
    expect(
      (await AppStorage.instance.loadSemesterCatalog()).map(
        (item) => item.code,
      ),
      ['20252'],
    );
  });

  test(
    'fetchSemesterCatalog refreshes ScheduleProvider through callback',
    () async {
      final apiService = _FakeApiService(
        portalPage: const PortalPageResult(
          body: '''
        <html>
          <body>
            <select>
              <option value="20252">2025-2026学年 第二学期</option>
            </select>
          </body>
        </html>
      ''',
          contentType: 'text/html; charset=utf-8',
        ),
        schedulePayload: _sampleSchedulePayload(),
      );
      final repository = CourseRepository(
        apiService: apiService,
        storage: AppStorage.instance,
      );
      final provider = ScheduleProvider();
      await provider.ready;
      var notificationCount = 0;
      provider.addListener(() {
        notificationCount += 1;
      });

      final options = await repository.fetchSemesterCatalog(
        onCatalogUpdated: provider.refreshKnownSemesterCatalog,
      );

      expect(provider.knownSemesterCatalog, options);
      expect(notificationCount, greaterThan(0));
    },
  );

  test(
    'fetchSemesterCatalog throws CatalogParsingException for empty catalog',
    () async {
      final apiService = _FakeApiService(
        portalPage: const PortalPageResult(
          body: '<html><body><div>欢迎使用教务系统</div></body></html>',
          contentType: 'text/html; charset=utf-8',
        ),
        schedulePayload: _sampleSchedulePayload(),
      );
      final repository = CourseRepository(
        apiService: apiService,
        storage: AppStorage.instance,
      );

      await expectLater(
        repository.fetchSemesterCatalog(),
        throwsA(isA<CatalogParsingException>()),
      );
    },
  );

  test('syncCourse routes undergraduate source through HTML parser', () async {
    final apiService = _FakeApiService(
      portalPage: const PortalPageResult(
        body: '''
          <html>
            <body>
              <select id="xnxq01id">
                <option value="2024-2025-2">2024-2025-2</option>
              </select>
            </body>
          </html>
        ''',
        contentType: 'text/html; charset=utf-8',
      ),
      schedulePayload: _sampleSchedulePayload(),
      undergraduateHtml: _undergraduateHtml,
    );
    final repository = CourseRepository(
      apiService: apiService,
      storage: AppStorage.instance,
    );
    List<SemesterOption> notified = const <SemesterOption>[];

    final result = await repository.syncCourse(
      semester: '20242',
      source: ScheduleSource.undergraduate,
      onSemesterCatalogUpdated: (options) async {
        notified = options;
      },
    );

    expect(apiService.fetchPortalHomePageCount, 0);
    expect(apiService.fetchGraduateScheduleCount, 0);
    expect(apiService.fetchUndergraduateScheduleCount, 1);
    expect(result.rawJson, _undergraduateHtml);
    expect(result.rawData['source'], 'undergraduate');
    expect(result.courses.single.name, '形势与政策8');
    expect(notified.map((item) => item.code), ['20242']);
    expect(
      (await AppStorage.instance.loadSemesterCatalog(
        source: ScheduleSource.undergraduate,
      )).map((item) => item.code),
      ['20242'],
    );
  });
}

class _FakeApiService extends ApiService {
  _FakeApiService({
    required this.portalPage,
    required this.schedulePayload,
    this.undergraduateHtml = '',
  });

  final PortalPageResult portalPage;
  final Map<String, dynamic> schedulePayload;
  final String undergraduateHtml;
  int fetchPortalHomePageCount = 0;
  int fetchGraduateScheduleCount = 0;
  int fetchUndergraduateScheduleCount = 0;
  String? _cookie;

  @override
  String? get currentCookie => _cookie;

  @override
  void updateCookie(String cookie) {
    _cookie = cookie;
  }

  @override
  Future<PortalPageResult> fetchPortalHomePage() async {
    fetchPortalHomePageCount += 1;
    return portalPage;
  }

  @override
  Future<Map<String, dynamic>> fetchGraduateScheduleRaw({
    required String semester,
  }) async {
    fetchGraduateScheduleCount += 1;
    return schedulePayload;
  }

  @override
  Future<PortalPageResult> fetchUndergraduateSchedulePage({
    required String semester,
  }) async {
    fetchUndergraduateScheduleCount += 1;
    return PortalPageResult(
      body: undergraduateHtml,
      contentType: 'text/html; charset=utf-8',
    );
  }
}

Map<String, dynamic> _sampleSchedulePayload() {
  return <String, dynamic>{
    'code': '0',
    'datas': <String, dynamic>{
      'cxkb': <String, dynamic>{
        'rows': <Map<String, dynamic>>[
          <String, dynamic>{
            'WID': 'course-1',
            'KCMC': '软件工程',
            'KCDM': 'SE001',
            'BJMC': '计科一班',
            'RKJS': '陈老师',
            'KKDW_DISPLAY': '计算机学院',
            'XF': 3.0,
            'ZXS': 48.0,
            'XNXQDM_DISPLAY': '2025-2026学年 第二学期',
            'XQDM_DISPLAY': '海甸校区',
            'SKFSDM_DISPLAY': '讲授',
            'PKSJDD': '1-16周 星期一[1-2节](海甸)2-101',
          },
        ],
      },
    },
  };
}

const _undergraduateHtml = '''
<html>
<body>
<select id="xnxq01id"><option selected value="2024-2025-2">2024-2025-2</option></select>
<table id="timetable">
  <tr><th></th><th>星期一</th><th>星期二</th></tr>
  <tr><th>9、10、11节<br>(09,10,11小节)<br>19:20-21:55</th><td></td><td>
    <div class="kbcontent">
      <font>形势与政策8</font><font title="教师">郎筱宇()</font>
      <font title="周次(节次)">10-11(周)[09-10节]</font>
      <font title="教室">(海甸)3-308</font>
      <font title="通知单编号">通知单编号：202420252012135</font>
    </div>
  </td></tr>
</table>
</body>
</html>
''';
