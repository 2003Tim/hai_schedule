import 'package:flutter_test/flutter_test.dart';
import 'package:hai_schedule/models/login_fetch_models.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/utils/login_fetch_payload_parser.dart';

void main() {
  test('graduate accepts structurally empty data only when opted in', () {
    const empty = '{"code":"0","datas":{"schedule":{"rows":[]}}}';
    expect(
      LoginFetchPayloadParser.parseCourses(empty, allowEmpty: true),
      isEmpty,
    );
    expect(
      () => LoginFetchPayloadParser.parseCourses(empty),
      throwsA(isA<LoginFetchException>()),
    );
    for (final invalid in <String>[
      '{"code":"0","datas":{}}',
      '{"code":"0","datas":{"schedule":{"rows":[null]}}}',
      '{"code":"1","datas":{"schedule":{"rows":[]}}}',
    ]) {
      expect(
        () => LoginFetchPayloadParser.parseCourses(invalid, allowEmpty: true),
        throwsA(isA<LoginFetchException>()),
      );
    }
  });

  test('numeric zero is accepted without relaxing empty-result checks', () {
    const empty = '{"code":0,"datas":{"schedule":{"rows":[]}}}';
    expect(
      LoginFetchPayloadParser.parseCourses(empty, allowEmpty: true),
      isEmpty,
    );
    expect(
      () => LoginFetchPayloadParser.parseCourses(empty),
      throwsA(isA<LoginFetchException>()),
    );
  });

  test('undergraduate does not mistake missing timetable for no courses', () {
    List<Object> parse(String html, {bool allowEmpty = true}) =>
        LoginFetchPayloadParser.parseCourses(
          html,
          source: ScheduleSource.undergraduate,
          allowEmpty: allowEmpty,
        );
    expect(parse('<table id="timetable"></table>'), isEmpty);
    expect(
      () => parse('<form id="loginForm"></form>'),
      throwsA(isA<LoginFetchException>()),
    );
    expect(
      () => parse('<table id="timetable"></table>', allowEmpty: false),
      throwsA(isA<LoginFetchException>()),
    );
  });
}
