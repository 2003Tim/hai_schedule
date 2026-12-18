import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hai_schedule/widgets/login_flow_sections.dart';

void main() {
  testWidgets('automatic semester selection is a result, not cancellation', (
    tester,
  ) async {
    LoginSemesterSelection? selection;
    var returned = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder:
                (context) => TextButton(
                  onPressed: () async {
                    selection = await showLoginSemesterPicker(
                      context: context,
                      selectedSemesterCode: '2025-2026-1',
                      optionLabels: const ['2025 秋季'],
                      optionCodes: const ['2025-2026-1'],
                    );
                    returned = true;
                  },
                  child: const Text('Open'),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自动选择最新学期'));
    await tester.pumpAndSettle();
    expect(returned, isTrue);
    expect(selection, isNotNull);
    expect(selection!.semesterCode, isNull);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(selection, isNull);
  });

  testWidgets('empty semester picks retry or save explicitly', (tester) async {
    EmptySemesterAction? action;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder:
                (context) => TextButton(
                  onPressed: () async {
                    action = await showEmptySemesterDialog(
                      context: context,
                      semesterLabel: '2025 秋季',
                      canPickAnother: true,
                    );
                  },
                  child: const Text('Open'),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('切换其他学期并重新拉取'));
    await tester.pumpAndSettle();
    expect(action, EmptySemesterAction.pickAnother);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存为空学期并进入课表页'));
    await tester.pumpAndSettle();
    expect(action, EmptySemesterAction.save);
  });
}
