import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:hai_schedule/main.dart' as app;
import 'package:hai_schedule/services/app_storage.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('fresh iPhone opens both fictional schedules without a login', (
    tester,
  ) async {
    await app.main();
    await tester.pumpAndSettle();
    final source = await AppStorage.instance.loadActiveScheduleSource();
    final demo = find.text('体验示例课表');
    await tester.ensureVisible(demo);
    await tester.tap(demo);
    await tester.pumpAndSettle();
    expect(find.text('高等数学（示例）'), findsOneWidget);
    expect(find.text('程序设计实验（示例）'), findsNothing);
    await tester.tap(find.byTooltip('下一周'));
    await tester.pumpAndSettle();
    expect(find.text('程序设计实验（示例）'), findsOneWidget);
    await tester.tap(find.text('研究生'));
    await tester.pumpAndSettle();
    expect(find.text('学术研讨（示例）'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('还没有导入课表'), findsOneWidget);
    expect(await AppStorage.instance.loadActiveScheduleSource(), source);
  });
}
