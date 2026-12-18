import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hai_schedule/models/course.dart';
import 'package:hai_schedule/models/schedule_override.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/schedule_provider.dart';
import 'package:hai_schedule/services/theme_provider.dart';
import 'package:hai_schedule/utils/week_calculator.dart';
import 'package:hai_schedule/widgets/daily_schedule_view.dart';
import 'package:hai_schedule/widgets/home_next_lesson_card.dart';
import 'package:hai_schedule/widgets/home_empty_state.dart';
import 'package:hai_schedule/widgets/home_screen_sections.dart';
import 'package:hai_schedule/widgets/schedule_grid.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppStorage.instance.resetForTesting();
  });

  testWidgets('confirmed empty semester shows grid without a stale banner', (
    tester,
  ) async {
    final now = DateTime(2026, 9, 7);
    final provider = ScheduleProvider(now: () => now);
    await provider.ready;
    final theme = ThemeProvider();
    await theme.ready;
    await provider.createSemester('20261');

    Future<void> pumpBody() async {
      await tester.pumpWidget(
        _TestShell(
          scheduleProvider: provider,
          themeProvider: theme,
          child: HomeScheduleBody(
            provider: provider,
            showDayView: false,
            selectedDay: 1,
            onDaySelected: (_) {},
            onLoginFetch: () {},
            selectedSource: ScheduleSource.graduate,
            onSourceChanged: (_) {},
            wrapScheduleSemantics: (child, _) => child,
          ),
        ),
      );
      await tester.pump();
    }

    await pumpBody();
    expect(find.byType(HomeEmptyState), findsOneWidget);

    await AppStorage.instance.saveSemesterSyncRecord(
      semesterCode: '20261',
      count: 0,
      lastSyncTime: now,
    );
    provider.notifyActiveSemesterSyncRecorded('20261', 0);
    await pumpBody();
    expect(find.byType(HomeEmptyState), findsNothing);
    expect(find.byType(ScheduleGrid), findsWidgets);
    expect(find.text('本学期暂无课程'), findsOneWidget);

    await provider.upsertOverride(
      ScheduleOverride(
        id: 'temporary',
        semesterCode: '20261',
        dateKey: _dateKey(now),
        weekday: now.weekday,
        startSection: 1,
        endSection: 2,
        type: ScheduleOverrideType.add,
        courseName: '临时安排',
      ),
    );
    await pumpBody();
    expect(find.byType(HomeEmptyState), findsNothing);
    expect(find.byType(ScheduleGrid), findsWidgets);
    expect(find.text('本学期暂无课程'), findsNothing);
  });

  testWidgets(
    'home next lesson card falls forward to tomorrow when today has no remaining classes',
    (tester) async {
      final provider = ScheduleProvider();
      await provider.ready;
      final themeProvider = ThemeProvider();
      await themeProvider.ready;

      final tomorrow = DateTime.now().add(const Duration(days: 1));
      await provider.createSemester(_semesterCoveringDate(tomorrow));
      await provider.upsertOverride(
        ScheduleOverride(
          id: 'next-tomorrow',
          semesterCode: provider.currentSemesterCode!,
          dateKey: _dateKey(tomorrow),
          weekday: tomorrow.weekday,
          startSection: 1,
          endSection: 2,
          type: ScheduleOverrideType.add,
          courseName: '明天课程',
          teacher: '李老师',
          location: '教学楼A',
        ),
      );

      final now = DateTime(
        DateTime.now().year,
        DateTime.now().month,
        DateTime.now().day,
        21,
      );

      await tester.pumpWidget(
        _TestShell(
          scheduleProvider: provider,
          themeProvider: themeProvider,
          child: HomeNextLessonCard(nowFactory: () => now),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('明天课程'), findsOneWidget);
      expect(find.text('明天'), findsOneWidget);
      expect(
        find.textContaining('${tomorrow.month}/${tomorrow.day}'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.access_time), findsOneWidget);
      expect(find.byIcon(Icons.calendar_today), findsOneWidget);
      expect(find.byIcon(Icons.location_on), findsOneWidget);
      expect(find.byIcon(Icons.person), findsOneWidget);
      expect(
        find.byKey(const ValueKey('home.nextLesson.timeSectionScroller')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('home.nextLesson.dateWeekScroller')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('home.nextLesson.locationScroller')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('home.nextLesson.teacherScroller')),
        findsOneWidget,
      );
      final accessTimeIcon = tester.widget<Icon>(
        find.byIcon(Icons.access_time),
      );
      final iconContext = tester.element(find.byIcon(Icons.access_time));
      expect(
        accessTimeIcon.color,
        Theme.of(iconContext).colorScheme.primary.withValues(alpha: 0.76),
      );
    },
  );

  testWidgets('home next lesson card uses themed dark glass surface', (
    tester,
  ) async {
    final provider = ScheduleProvider();
    await provider.ready;
    final themeProvider = ThemeProvider();
    await themeProvider.ready;
    themeProvider.setTheme('dark');

    final tomorrow = DateTime.now().add(const Duration(days: 1));
    await provider.createSemester(_semesterCoveringDate(tomorrow));
    await provider.upsertOverride(
      ScheduleOverride(
        id: 'next-dark',
        semesterCode: provider.currentSemesterCode!,
        dateKey: _dateKey(tomorrow),
        weekday: tomorrow.weekday,
        startSection: 1,
        endSection: 2,
        type: ScheduleOverrideType.add,
        courseName: '深色课',
        teacher: '甲老师、乙老师、丙老师',
        location: '教学楼A',
      ),
    );

    final now = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
      21,
    );

    await tester.pumpWidget(
      _TestShell(
        scheduleProvider: provider,
        themeProvider: themeProvider,
        themeMode: ThemeMode.dark,
        child: HomeNextLessonCard(nowFactory: () => now),
      ),
    );
    await tester.pumpAndSettle();

    final shellFinder = find.byKey(const ValueKey('home.nextLesson.cardShell'));
    final shell = tester.widget<Container>(shellFinder);
    final shellContext = tester.element(shellFinder);
    final decoration = shell.decoration! as BoxDecoration;

    expect(
      decoration.color,
      Theme.of(shellContext).colorScheme.surface.withValues(alpha: 0.22),
    );
  });

  testWidgets('home next lesson card keeps a warm empty state for free days', (
    tester,
  ) async {
    final provider = ScheduleProvider();
    await provider.ready;
    final themeProvider = ThemeProvider();
    await themeProvider.ready;

    final now = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
      10,
    );

    await tester.pumpWidget(
      _TestShell(
        scheduleProvider: provider,
        themeProvider: themeProvider,
        child: HomeNextLessonCard(nowFactory: () => now),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('home.nextLesson.empty')), findsOneWidget);
    expect(find.text('今明两天都没有课'), findsOneWidget);
    expect(find.text('享受你的自由时光吧。'), findsOneWidget);
  });

  testWidgets(
    'home next lesson card opens active week overview from progress ring',
    (tester) async {
      final provider = ScheduleProvider();
      await provider.ready;
      final themeProvider = ThemeProvider();
      await themeProvider.ready;

      final tomorrow = DateTime.now().add(const Duration(days: 1));
      final semesterCode = _semesterCoveringDate(tomorrow);
      final lessonWeek = WeekCalculator.hainanuSemester(
        semesterCode,
      ).getWeekNumber(tomorrow);
      await provider.setCourses(<Course>[
        Course(
          id: 'course-sheet',
          code: 'CS101',
          name: '进度总览课',
          className: '1班',
          teacher: '陈老师',
          college: '信息学院',
          credits: 2,
          totalHours: 32,
          semester: semesterCode,
          slots: <ScheduleSlot>[
            ScheduleSlot(
              courseId: 'course-sheet',
              courseName: '进度总览课',
              teacher: '陈老师',
              weekday: tomorrow.weekday,
              startSection: 1,
              endSection: 2,
              location: '教学楼C',
              weekRanges: <WeekRange>[
                WeekRange(start: lessonWeek, end: lessonWeek),
              ],
            ),
          ],
        ),
      ], semesterCode: semesterCode);

      final now = DateTime(
        DateTime.now().year,
        DateTime.now().month,
        DateTime.now().day,
        21,
      );

      await tester.pumpWidget(
        _TestShell(
          scheduleProvider: provider,
          themeProvider: themeProvider,
          child: HomeNextLessonCard(nowFactory: () => now),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('home.nextLesson.progressRing')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('home.nextLesson.progressRing')),
      );
      await tester.pumpAndSettle();

      final inactiveWeek = lessonWeek == 1 ? 2 : 1;
      expect(
        find.byKey(const ValueKey('home.nextLesson.weeksSheet')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('home.nextLesson.week.$lessonWeek.active')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('home.nextLesson.week.$inactiveWeek.inactive')),
        findsOneWidget,
      );
    },
  );

  testWidgets('daily schedule view copy reflects the selected day', (
    tester,
  ) async {
    final provider = ScheduleProvider();
    await provider.ready;
    final themeProvider = ThemeProvider();
    await themeProvider.ready;

    final tomorrow = DateTime.now().add(const Duration(days: 1));
    await provider.createSemester(_semesterCoveringDate(tomorrow));
    await provider.upsertOverride(
      ScheduleOverride(
        id: 'daily-tomorrow',
        semesterCode: provider.currentSemesterCode!,
        dateKey: _dateKey(tomorrow),
        weekday: tomorrow.weekday,
        startSection: 3,
        endSection: 4,
        type: ScheduleOverrideType.add,
        courseName: '周末实验',
        teacher: '王老师',
        location: '实验楼B',
      ),
    );

    await tester.pumpWidget(
      _TestShell(
        scheduleProvider: provider,
        themeProvider: themeProvider,
        child: DailyScheduleView(
          provider: provider,
          week: provider.weekCalc.getWeekNumber(tomorrow),
          weekday: tomorrow.weekday,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        '周${_weekdayLabel(tomorrow.weekday)} · ${tomorrow.month}/${tomorrow.day}',
      ),
      findsOneWidget,
    );
    expect(find.text('明天有 1 节课，提前做好准备'), findsOneWidget);
    expect(find.textContaining('今天有'), findsNothing);
  });
}

class _TestShell extends StatelessWidget {
  const _TestShell({
    required this.scheduleProvider,
    required this.themeProvider,
    required this.child,
    this.themeMode,
  });

  final ScheduleProvider scheduleProvider;
  final ThemeProvider themeProvider;
  final Widget child;
  final ThemeMode? themeMode;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<ScheduleProvider>.value(value: scheduleProvider),
        ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
      ],
      child: MaterialApp(
        theme: themeProvider.themeData,
        darkTheme: themeProvider.darkThemeData,
        themeMode: themeMode,
        home: Scaffold(body: child),
      ),
    );
  }
}

String _semesterCoveringDate(DateTime target) {
  final year = target.year;
  final candidates = <String>[
    '${year - 1}1',
    '${year - 1}2',
    '${year}1',
    '${year}2',
    '${year + 1}1',
  ];

  for (final code in candidates) {
    final calculator = WeekCalculator.hainanuSemester(code);
    final week = calculator.getWeekNumber(target);
    if (week >= 1 && week <= calculator.totalWeeks) {
      return code;
    }
  }

  return WeekCalculator.inferSemesterCode(target);
}

String _dateKey(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

String _weekdayLabel(int weekday) {
  const labels = <String>['一', '二', '三', '四', '五', '六', '日'];
  return labels[(weekday - 1).clamp(0, 6)];
}
