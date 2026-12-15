import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hai_schedule/main.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/screens/login_router.dart';
import 'package:hai_schedule/screens/login_screen_mobile.dart';
import 'package:hai_schedule/screens/schedule_demo_screen.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/services/schedule_provider.dart';
import 'package:hai_schedule/services/theme_provider.dart';
import 'package:hai_schedule/utils/app_platform.dart';

import '../test_helpers/secure_storage_mock.dart';

void main() {
  testWidgets('iPhone home offers an isolated demo and manual sync only', (
    tester,
  ) async {
    AppPlatform.debugOverride = const FakeAppPlatform(iOS: true);
    addTearDown(() => AppPlatform.debugOverride = null);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppStorage.instance.resetForTesting();
    SecureStorageMock.install();
    addTearDown(SecureStorageMock.uninstall);
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final schedule = ScheduleProvider();
    final theme = ThemeProvider();
    await Future.wait([schedule.ready, theme.ready]);
    await tester.pumpWidget(
      HaiScheduleApp(scheduleProvider: schedule, themeProvider: theme),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AndroidShell), findsNothing);
    expect(find.text('登录并刷新课表'), findsOneWidget);
    final source = await AppStorage.instance.loadActiveScheduleSource();
    await tester.tap(find.text('体验示例课表'));
    await tester.pumpAndSettle();
    expect(find.byType(ScheduleDemoScreen), findsOneWidget);
    await tester.tap(find.text('研究生'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本科'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(schedule.courses, isEmpty);
    expect(await AppStorage.instance.loadActiveScheduleSource(), source);
    expect(schedule.hasSyncedAtLeastOneSemester, isFalse);

    await tester.tap(find.byTooltip('更多设置'));
    await tester.pumpAndSettle();
    expect(find.text('课前提醒'), findsNothing);
    await tester.tap(find.text('课表同步'));
    await tester.pumpAndSettle();
    expect(find.textContaining('iOS 版需手动登录'), findsOneWidget);
    expect(find.text('自动同步频率'), findsNothing);
    expect(find.text('Windows 端能力'), findsNothing);
    expect(find.text('登录并刷新课表'), findsOneWidget);
  });

  testWidgets('both iOS sources use mobile login without starting a WebView', (
    tester,
  ) async {
    AppPlatform.debugOverride = const FakeAppPlatform(iOS: true);
    addTearDown(() => AppPlatform.debugOverride = null);
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    for (final source in ScheduleSource.values) {
      final page = LoginRouter(
        source: source,
      ).build(tester.element(find.byType(SizedBox).first));
      expect(page, isA<LoginScreenMobile>());
      expect((page as LoginScreenMobile).source, source);
    }
  });

  testWidgets('demo switches sources and weeks without real accounts', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: ScheduleDemoScreen()));

    expect(find.text('高等数学（示例）'), findsOneWidget);
    expect(find.text('程序设计实验（示例）'), findsNothing);

    await tester.tap(find.byTooltip('下一周'));
    await tester.pumpAndSettle();
    expect(find.text('程序设计实验（示例）'), findsOneWidget);

    await tester.tap(find.text('研究生'));
    await tester.pumpAndSettle();
    expect(find.text('高等数学（示例）'), findsNothing);
    expect(find.text('机器学习（示例）'), findsOneWidget);
    expect(find.text('学术研讨（示例）'), findsOneWidget);
  });
}
