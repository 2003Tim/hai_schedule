import 'dart:convert';

import 'package:html/parser.dart' as html_parser;

import 'package:hai_schedule/models/course.dart';
import 'package:hai_schedule/models/login_fetch_models.dart';
import 'package:hai_schedule/models/schedule_parser.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/models/undergraduate_schedule_parser.dart';

class LoginFetchPayloadParser {
  static List<Course> parseCourses(
    String jsonStr, {
    ScheduleSource source = ScheduleSource.graduate,
    bool allowEmpty = false,
  }) {
    if (source.isUndergraduate) {
      final result = UndergraduateScheduleParser.parseHtml(jsonStr);
      validateUndergraduateHtml(jsonStr, result, allowEmpty: allowEmpty);
      final courses = result.courses;
      return courses;
    }

    final data = json.decode(jsonStr) as Map<String, dynamic>;

    if (data['code'] != '0' && data['code'] != 0) {
      throw LoginFetchException(
        '\u63a5\u53e3\u5f02\u5e38 (code=${data['code']})',
      );
    }

    final courses = ScheduleParser.parseApiResponse(data);
    final datas = data['datas'];
    final rows =
        datas is Map
            ? datas.values
                .whereType<Map>()
                .map((value) => value['rows'])
                .whereType<List>()
                .firstOrNull
            : null;
    if (courses.isEmpty && !(allowEmpty && rows?.isEmpty == true)) {
      throw const LoginFetchException(
        '\u672a\u89e3\u6790\u5230\u8bfe\u7a0b\u6570\u636e',
      );
    }

    return courses;
  }

  static void validateUndergraduateHtml(
    String html,
    UndergraduateScheduleParseResult result, {
    bool allowEmpty = false,
  }) {
    if (result.courses.isNotEmpty) return;
    final table = html_parser.parse(html).querySelector('#timetable');
    final hasCourseBlocks =
        table
            ?.querySelectorAll('.kbcontent')
            .any(
              (block) => block.text.replaceAll('\u00a0', '').trim().isNotEmpty,
            ) ??
        false;
    if (!allowEmpty || table == null || hasCourseBlocks) {
      throw const LoginFetchException('未解析到课程数据');
    }
  }
}
