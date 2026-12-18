import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/screens/home_screen.dart';
import 'package:hai_schedule/screens/semester_management_screen.dart';
import 'package:hai_schedule/screens/windows_desktop_shell_screen.dart';
import 'package:hai_schedule/models/semester_option.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/schedule_provider.dart';
import 'package:hai_schedule/services/theme_provider.dart';
import 'package:hai_schedule/utils/week_calculator.dart';
import 'package:hai_schedule/widgets/home_screen_sections.dart';
import 'package:hai_schedule/widgets/home_empty_state.dart';
import 'package:hai_schedule/widgets/schedule_grid.dart';
import 'package:hai_schedule/widgets/week_selector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppStorage.instance.resetForTesting();
  });

  testWidgets(
    'Windows sidebar unlocks from a catalog without a course import',
    (tester) async {
      final provider = ScheduleProvider();
      await provider.ready;
      final theme = ThemeProvider();
      await theme.ready;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1250, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: provider),
            ChangeNotifierProvider.value(value: theme),
          ],
          child: MaterialApp(
            home: WindowsDesktopShellScreen(onEnterMiniMode: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('学期管理'), findsNothing);
      await provider.mergeKnownSemesterOptions(const [
        SemesterOption(code: '20251', name: '历史学期'),
      ]);
      await tester.pumpAndSettle();
      expect(provider.hasSyncedAtLeastOneSemester, isFalse);
      expect(find.text('学期管理'), findsOneWidget);
      final graduateHome = tester.state(find.byType(HomeScreen));
      await tester.ensureVisible(find.text('学期管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('学期管理'));
      await tester.pumpAndSettle();
      expect(find.byType(SemesterManagementScreen), findsOneWidget);
      await AppStorage.instance.saveActiveScheduleSource(
        ScheduleSource.undergraduate,
      );
      await provider.reloadFromStorage();
      await tester.pumpAndSettle();
      expect(find.byType(SemesterManagementScreen), findsNothing);
      expect(tester.state(find.byType(HomeScreen)), isNot(same(graduateHome)));
      expect(find.text('学期管理'), findsNothing);
    },
  );

  testWidgets('confirmed empty semester shows an editable schedule', (
    tester,
  ) async {
    final provider = ScheduleProvider();
    await provider.ready;
    await provider.createSemester('20251');
    await _pumpHome(tester, const Size(390, 844), scheduleProvider: provider);
    expect(find.byType(HomeEmptyState), findsOneWidget);
    expect(find.byType(ScheduleGrid), findsNothing);

    await AppStorage.instance.saveSemesterSyncRecord(
      semesterCode: '20251',
      count: 0,
      lastSyncTime: DateTime(2026, 1, 5),
    );
    // Mirror the sync result service's notification after its durable write.
    provider.notifyActiveSemesterSyncRecorded('20251', 0);
    await tester.pumpAndSettle();
    expect(find.byType(HomeEmptyState), findsNothing);
    expect(find.text('本学期暂无课程'), findsOneWidget);
    expect(find.byType(ScheduleGrid), findsWidgets);
    expect(
      find.descendant(
        of: find.byType(ScheduleGrid),
        matching: find.byWidgetPredicate(
          (widget) => widget is GestureDetector && widget.onLongPress != null,
        ),
      ),
      findsWidgets,
    );
  });

  testWidgets('home screen renders mobile layout shell', (tester) async {
    await _pumpHome(tester, const Size(390, 844));

    expect(find.byKey(const ValueKey('home.layout.mobile')), findsOneWidget);
    expect(find.byKey(const ValueKey('home.panel.overview')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('home.panel.quickActions')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('home.panel.navigation')), findsOneWidget);
    expect(find.byKey(const ValueKey('home.panel.schedule')), findsOneWidget);
  });

  testWidgets('home screen renders tablet layout shell', (tester) async {
    await _pumpHome(tester, const Size(900, 1200));

    expect(find.byKey(const ValueKey('home.layout.tablet')), findsOneWidget);
    expect(find.byKey(const ValueKey('home.panel.overview')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('home.panel.quickActions')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('home.panel.navigation')), findsOneWidget);
    expect(find.byKey(const ValueKey('home.panel.schedule')), findsOneWidget);
  });

  testWidgets('home screen renders desktop layout shell', (tester) async {
    await _pumpHome(tester, const Size(1400, 900));

    expect(find.byKey(const ValueKey('home.layout.desktop')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('home.layout.desktop.side')),
      findsOneWidget,
    );
    expect(find.text('更多设置'), findsOneWidget);
  });

  testWidgets('empty home lets first import choose undergraduate source', (
    tester,
  ) async {
    await _pumpHome(tester, const Size(390, 844));

    expect(find.text('研究生'), findsOneWidget);
    expect(find.text('本科'), findsOneWidget);

    await tester.tap(find.text('本科'));
    await tester.pumpAndSettle();

    expect(
      await AppStorage.instance.loadActiveScheduleSource(),
      ScheduleSource.undergraduate,
    );
  });

  testWidgets(
    'home title tap returns to today when current semester covers today',
    (tester) async {
      final scheduleProvider = ScheduleProvider();
      await scheduleProvider.ready;
      await scheduleProvider.createSemester(
        _semesterCoveringDate(DateTime.now()),
      );
      scheduleProvider.selectWeek(1);

      final currentWeek = scheduleProvider.currentWeek;
      if (currentWeek == 1) {
        scheduleProvider.selectWeek(2);
      }

      await _pumpHome(
        tester,
        const Size(390, 844),
        scheduleProvider: scheduleProvider,
      );

      await tester.tap(find.byKey(const ValueKey('home.panel.overview')));
      await tester.pumpAndSettle();

      expect(scheduleProvider.selectedWeek, scheduleProvider.currentWeek);
    },
  );

  testWidgets(
    'home title tap shows snack when today is outside active semester',
    (tester) async {
      final scheduleProvider = ScheduleProvider();
      await scheduleProvider.ready;
      await scheduleProvider.createSemester('${DateTime.now().year + 2}1');
      scheduleProvider.selectWeek(3);

      await _pumpHome(
        tester,
        const Size(390, 844),
        scheduleProvider: scheduleProvider,
      );

      await tester.tap(find.byKey(const ValueKey('home.panel.overview')));
      await tester.pump();

      expect(find.text('今日日期不在当前学期范围内，无法跳转。'), findsOneWidget);
      expect(scheduleProvider.selectedWeek, 3);
    },
  );

  testWidgets('day view keeps the date selector below the next lesson card', (
    tester,
  ) async {
    final scheduleProvider = ScheduleProvider();
    await scheduleProvider.ready;
    final themeProvider = ThemeProvider();
    await themeProvider.ready;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ScheduleProvider>.value(
            value: scheduleProvider,
          ),
          ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
        ],
        child: MaterialApp(
          theme: themeProvider.themeData,
          darkTheme: themeProvider.darkThemeData,
          home: Scaffold(
            body: SizedBox.expand(
              child: HomeScheduleBody(
                provider: scheduleProvider,
                showDayView: true,
                selectedDay: 1,
                onDaySelected: (_) {},
                onLoginFetch: () {},
                selectedSource: ScheduleSource.graduate,
                onSourceChanged: (_) {},
                wrapScheduleSemantics: (child, _) => child,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final cardFinder = find.byKey(const ValueKey('home.nextLesson.cardShell'));
    final dateFinder = find.byKey(const ValueKey('home.daySelector.shell'));
    final weekFinder = find.byType(WeekSelector);
    final cardTop = tester.getTopLeft(cardFinder).dy;
    final cardBottom = tester.getBottomLeft(cardFinder).dy;
    final dateTop = tester.getTopLeft(dateFinder).dy;

    expect(cardTop, lessThan(dateTop));
    expect(
      tester.getTopLeft(dateFinder).dx,
      moreOrLessEquals(tester.getTopLeft(cardFinder).dx, epsilon: 0.1),
    );
    expect(
      tester.getTopRight(dateFinder).dx,
      moreOrLessEquals(tester.getTopRight(cardFinder).dx, epsilon: 0.1),
    );
    expect(
      dateTop - cardBottom,
      moreOrLessEquals(cardTop - tester.getBottomLeft(weekFinder).dy),
    );
  });
}

Future<void> _pumpHome(
  WidgetTester tester,
  Size logicalSize, {
  ScheduleProvider? scheduleProvider,
  ThemeProvider? themeProvider,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = logicalSize;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final resolvedScheduleProvider = scheduleProvider ?? ScheduleProvider();
  if (scheduleProvider == null) {
    await resolvedScheduleProvider.ready;
  }

  final resolvedThemeProvider = themeProvider ?? ThemeProvider();
  if (themeProvider == null) {
    await resolvedThemeProvider.ready;
  }

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ScheduleProvider>.value(
          value: resolvedScheduleProvider,
        ),
        ChangeNotifierProvider<ThemeProvider>.value(
          value: resolvedThemeProvider,
        ),
      ],
      child: MaterialApp(
        theme: resolvedThemeProvider.themeData,
        darkTheme: resolvedThemeProvider.darkThemeData,
        home: const HomeScreen(),
      ),
    ),
  );

  await tester.pumpAndSettle();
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
