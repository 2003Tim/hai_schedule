import 'package:flutter_test/flutter_test.dart';
import 'package:hai_schedule/utils/week_calculator.dart';

void main() {
  test('semester and week boundaries follow the calendar date', () {
    final weeks = WeekCalculator(
      semesterStart: DateTime(2026, 3, 2),
      totalWeeks: 2,
    );
    expect(weeks.getWeekNumber(DateTime(2026, 3, 1, 23, 59)), 0);
    expect(weeks.getWeekNumber(DateTime(2026, 3, 2)), 1);
    expect(weeks.getWeekNumber(DateTime(2026, 3, 8, 23, 59)), 1);
    expect(weeks.getWeekNumber(DateTime(2026, 3, 9)), 2);
    expect(weeks.getWeekNumber(DateTime(2026, 3, 16)), 3);
  });

  test('the semester start time does not shift the week boundary', () {
    final weeks = WeekCalculator(semesterStart: DateTime(2026, 3, 2, 15));
    expect(weeks.getWeekNumber(DateTime(2026, 3, 9)), 2);
  });

  test('slot dates stay on the requested weekday across offset changes', () {
    final weeks = WeekCalculator.hainanuSemester('20261');
    final tuesday = DateTime(2026, 12, 15);
    expect(weeks.getWeekMonday(15), DateTime(2026, 12, 14));
    expect(weeks.getDate(15, DateTime.tuesday), tuesday);
    expect(weeks.getWeekNumber(tuesday), 15);
  });
}
