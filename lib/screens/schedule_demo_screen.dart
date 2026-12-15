import 'package:flutter/material.dart';

import 'package:hai_schedule/models/schedule_source.dart';

/// An offline preview. It never reads or writes a student's own schedule.
class ScheduleDemoScreen extends StatefulWidget {
  const ScheduleDemoScreen({super.key});

  @override
  State<ScheduleDemoScreen> createState() => _ScheduleDemoScreenState();
}

class _ScheduleDemoScreenState extends State<ScheduleDemoScreen> {
  var _source = ScheduleSource.undergraduate;
  var _week = 1;

  static const _undergraduate = [
    ('周一 · 1–2 节', '高等数学（示例）', '示例教学楼 A101', false),
    ('周三 · 3–4 节', '程序设计基础（示例）', '示例教学楼 B203', false),
    ('周五 · 5–6 节', '程序设计实验（示例）', '示例实验室 C301', true),
  ];

  static const _graduate = [
    ('周二 · 1–2 节', '科研方法（示例）', '示例教学楼 A205', false),
    ('周四 · 5–6 节', '机器学习（示例）', '示例教学楼 B102', false),
    ('周五 · 7–8 节', '学术研讨（示例）', '示例研讨室 C201', true),
  ];

  @override
  Widget build(BuildContext context) {
    final courses =
        _source == ScheduleSource.undergraduate ? _undergraduate : _graduate;

    return Scaffold(
      appBar: AppBar(title: const Text('示例课表')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('这里使用虚构课程，不需要登录，不会修改你的课表。'),
            const SizedBox(height: 16),
            SegmentedButton<ScheduleSource>(
              segments: const [
                ButtonSegment(
                  value: ScheduleSource.undergraduate,
                  label: Text('本科'),
                ),
                ButtonSegment(
                  value: ScheduleSource.graduate,
                  label: Text('研究生'),
                ),
              ],
              selected: {_source},
              onSelectionChanged: (selection) {
                setState(() => _source = selection.single);
              },
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '上一周',
                  onPressed: _week == 1 ? null : () => setState(() => _week--),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('第 $_week 周'),
                IconButton(
                  tooltip: '下一周',
                  onPressed: _week == 2 ? null : () => setState(() => _week++),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            for (final (period, name, room, secondWeekOnly) in courses)
              if (!secondWeekOnly || _week == 2)
                Card(
                  child: ListTile(
                    title: Text(name),
                    subtitle: Text('$period · $room'),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
