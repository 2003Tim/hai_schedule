import 'package:flutter/material.dart';

import 'package:hai_schedule/models/course.dart';
import 'package:hai_schedule/models/schedule_override.dart';
import 'package:hai_schedule/models/school_time.dart';
import 'package:hai_schedule/services/schedule_provider.dart';
import 'package:hai_schedule/services/app_storage.dart';
import 'package:hai_schedule/widgets/course_card.dart';
import 'package:hai_schedule/widgets/schedule_day_strip.dart';
import 'package:hai_schedule/widgets/schedule_slot_dialogs.dart';

class ScheduleGrid extends StatelessWidget {
  final ScheduleProvider provider;
  final int? weekOverride;

  const ScheduleGrid({super.key, required this.provider, this.weekOverride});

  static const double _timeColWidth = 40;
  static const double _cellHeight = 58;
  static const double _periodGap = 10;
  static const EdgeInsets _cardInset = EdgeInsets.symmetric(
    horizontal: 2,
    vertical: 1.5,
  );

  static const int _statusNone = 0;
  static const int _statusCurrent = 1;
  static const int _statusUpcoming = 2;

  @override
  Widget build(BuildContext context) {
    final week = weekOverride ?? provider.selectedWeek;
    final days = provider.displayDays;
    final timeConfig = provider.timeConfig;

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
        child: Column(
          children: [
            _buildDayHeader(context, week, days),
            const SizedBox(height: 10),
            Expanded(
              child: SingleChildScrollView(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RepaintBoundary(
                      child: _buildTimeColumn(context, timeConfig),
                    ),
                    Expanded(
                      child: RepaintBoundary(
                        child: _buildGrid(context, week, days, timeConfig),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDayHeader(BuildContext context, int week, int days) {
    return ScheduleDayStrip(
      surfaceKey: const ValueKey('scheduleGrid.dayHeader'),
      dayKeyPrefix: 'scheduleGrid.dayHeader.item',
      displayDays: days,
      leadingWidth: _timeColWidth,
      highlightedWeekday:
          week == provider.currentWeek ? provider.todayWeekday : null,
      dateForWeekday: (weekday) => provider.weekCalc.getDate(week, weekday),
    );
  }

  Map<String, List<ClassTime>> _timeGroups(SchoolTimeConfig config) {
    final groups = <String, List<ClassTime>>{};
    for (final time in config.chronologicalClassTimes) {
      final minutes = time.startMinutes;
      final label =
          minutes < 11 * 60 + 30
              ? '上午'
              : minutes < 14 * 60 + 25
              ? '中午'
              : minutes < 19 * 60
              ? '下午'
              : '晚上';
      (groups[label] ??= []).add(time);
    }
    return groups;
  }

  Widget _buildTimeColumn(BuildContext context, SchoolTimeConfig config) {
    final theme = Theme.of(context);
    final isLightTheme = theme.brightness == Brightness.light;
    final primaryTextColor =
        isLightTheme ? theme.colorScheme.onSurface : Colors.white;
    final secondaryTextColor =
        isLightTheme
            ? theme.colorScheme.onSurface.withValues(alpha: 0.70)
            : Colors.white.withValues(alpha: 0.70);
    final children = <Widget>[];

    for (final period in _timeGroups(config).entries) {
      children.add(
        Container(
          height: 18,
          alignment: Alignment.center,
          child: Text(
            period.key,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w700,
              color: secondaryTextColor,
              letterSpacing: 2,
            ),
          ),
        ),
      );

      for (final ct in period.value) {
        final s = ct.section;
        children.add(
          GestureDetector(
            onLongPress:
                () =>
                    _openSectionTimeEditor(context, section: s, classTime: ct),
            child: SizedBox(
              height: _cellHeight,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '$s',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: primaryTextColor,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    '${ct.startTime}\n${ct.endTime}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 7.2,
                      height: 1.2,
                      color: secondaryTextColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      if (period.key != _timeGroups(config).keys.last) {
        children.add(const SizedBox(height: _periodGap));
      }
    }

    return SizedBox(width: _timeColWidth, child: Column(children: children));
  }

  Widget _buildGrid(
    BuildContext context,
    int week,
    int days,
    SchoolTimeConfig timeConfig,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: List.generate(days, (dayIndex) {
        final weekday = dayIndex + 1;
        return Expanded(
          child: RepaintBoundary(
            child: _buildDayColumn(context, week, weekday, timeConfig),
          ),
        );
      }),
    );
  }

  Widget _buildDayColumn(
    BuildContext context,
    int week,
    int weekday,
    SchoolTimeConfig timeConfig,
  ) {
    final displaySlots =
        provider.getDisplaySlotsForDay(week, weekday).toList()..sort((a, b) {
          final referenceCompare = (a.isReferenceOnly ? 0 : 1).compareTo(
            b.isReferenceOnly ? 0 : 1,
          );
          if (referenceCompare != 0) return referenceCompare;
          final startCompare = timeConfig.compareSectionStarts(
            a.slot.startSection,
            b.slot.startSection,
          );
          if (startCompare != 0) return startCompare;
          return a.slot.endSection.compareTo(b.slot.endSection);
        });

    return SizedBox(
      height: _dayColumnHeight(timeConfig),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: _buildDayTrack(
              context,
              week: week,
              weekday: weekday,
              timeConfig: timeConfig,
            ),
          ),
          ...displaySlots.map((displaySlot) {
            final lessonStatus = _lessonStatusForSlot(
              week: week,
              weekday: weekday,
              slot: displaySlot.slot,
            );
            final top = _offsetForSection(
              displaySlot.slot.startSection,
              timeConfig,
            );
            final height =
                _offsetForSection(displaySlot.slot.endSection, timeConfig) -
                top +
                _cellHeight;
            if (height <= 0) return const SizedBox.shrink();
            return Positioned(
              top: top,
              left: 0,
              right: 0,
              height: height,
              child: Padding(
                padding: _cardInset,
                child: CourseCard(
                  key: ValueKey(
                    'schedule-card-$weekday-${displaySlot.slot.courseId}-${displaySlot.slot.startSection}-${displaySlot.slot.endSection}',
                  ),
                  slot: displaySlot.slot,
                  timeConfig: timeConfig,
                  cellHeight: _cellHeight,
                  isActive: displaySlot.isActive,
                  teacher: displaySlot.teacher,
                  overrideType: displaySlot.overrideType,
                  isCurrentLesson: lessonStatus == _statusCurrent,
                  isUpcomingLesson: lessonStatus == _statusUpcoming,
                  margin: EdgeInsets.zero,
                  onTap:
                      () => openScheduleSlotDetails(
                        context,
                        provider: provider,
                        week: week,
                        weekday: weekday,
                        displaySlot: displaySlot,
                      ),
                  onLongPress:
                      () => openScheduleSlotMenu(
                        context,
                        provider: provider,
                        week: week,
                        weekday: weekday,
                        displaySlot: displaySlot,
                      ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildDayTrack(
    BuildContext context, {
    required int week,
    required int weekday,
    required SchoolTimeConfig timeConfig,
  }) {
    final children = <Widget>[];

    for (final period in _timeGroups(timeConfig).entries) {
      children.add(const SizedBox(height: 18));

      for (final time in period.value) {
        final targetSection = time.section;
        children.add(
          _EmptyScheduleCell(
            height: _cellHeight,
            onLongPress:
                () => openScheduleOverrideForm(
                  context,
                  provider: provider,
                  week: week,
                  weekday: weekday,
                  type: ScheduleOverrideType.add,
                  initialStartSection: targetSection,
                  initialEndSection: targetSection,
                ),
          ),
        );
      }

      if (period.key != _timeGroups(timeConfig).keys.last) {
        children.add(const SizedBox(height: _periodGap));
      }
    }

    return Column(children: children);
  }

  double _dayColumnHeight(SchoolTimeConfig timeConfig) {
    var height = 0.0;
    for (final period in _timeGroups(timeConfig).entries) {
      height += 18;
      height += period.value.length * _cellHeight;
      if (period.key != _timeGroups(timeConfig).keys.last) {
        height += _periodGap;
      }
    }
    return height;
  }

  double _offsetForSection(int section, SchoolTimeConfig timeConfig) {
    var offset = 0.0;
    for (final period in _timeGroups(timeConfig).entries) {
      offset += 18;
      for (final time in period.value) {
        if (time.section == section) return offset;
        offset += _cellHeight;
      }
      if (period.key != _timeGroups(timeConfig).keys.last) {
        offset += _periodGap;
      }
    }
    return offset;
  }

  Future<void> _openSectionTimeEditor(
    BuildContext context, {
    required int section,
    required ClassTime classTime,
  }) async {
    final config = provider.timeConfig;
    final source = await AppStorage.instance.loadActiveScheduleSource();
    if (!context.mounted || !identical(provider.timeConfig, config)) return;
    final start = await _pickTime(
      context,
      initial: classTime.startTime,
      title: '选择第$section节开始时间',
    );
    if (start == null || !context.mounted) return;

    final end = await _pickTime(
      context,
      initial: classTime.endTime,
      title: '选择第$section节结束时间',
    );
    if (end == null || !context.mounted) return;

    final startMinutes = _timeToMinutes(start);
    final endMinutes = _timeToMinutes(end);
    if (startMinutes == null ||
        endMinutes == null ||
        startMinutes >= endMinutes) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('开始时间必须早于结束时间')));
      return;
    }

    final updated =
        config.classTimes.map((item) {
          return item.section == section
              ? item.copyWith(startTime: start, endTime: end)
              : item;
        }).toList();

    if (!_validateClassTimes(updated)) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('该节时间会与相邻节次重叠，请重新调整')));
      return;
    }

    await provider.updateTimeConfig(
      config.copyWith(classTimes: updated),
      source: source,
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('第$section节时间已更新')));
  }

  Future<String?> _pickTime(
    BuildContext context, {
    required String initial,
    required String title,
  }) async {
    final parts = initial.split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.tryParse(parts.first) ?? 8,
        minute: int.tryParse(parts.last) ?? 0,
      ),
      helpText: title,
      builder: (context, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
    if (picked == null) return null;
    final hour = picked.hour.toString().padLeft(2, '0');
    final minute = picked.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  bool _validateClassTimes(List<ClassTime> classTimes) {
    final ordered =
        SchoolTimeConfig(
          name: '',
          classTimes: classTimes,
        ).chronologicalClassTimes;
    for (var index = 0; index < ordered.length; index++) {
      final current = ordered[index];
      if (current.startMinutes >= current.endMinutes) {
        return false;
      }
      if (index > 0) {
        final previous = ordered[index - 1];
        if (current.startMinutes < previous.endMinutes) {
          return false;
        }
      }
    }
    return true;
  }

  int _lessonStatusForSlot({
    required int week,
    required int weekday,
    required ScheduleSlot slot,
  }) {
    final displayAtStart = provider.getDisplaySlotAt(
      week,
      weekday,
      slot.startSection,
    );
    if (displayAtStart == null || !displayAtStart.isActive) {
      return _statusNone;
    }
    if (week != provider.currentWeek || weekday != provider.todayWeekday) {
      return _statusNone;
    }

    final now = DateTime.now();
    final currentMinutes = now.hour * 60 + now.minute;
    final times = provider.timeConfig.getSlotTime(
      slot.startSection,
      slot.endSection,
    );
    final startMinutes = _timeToMinutes(times?.$1);
    final endMinutes = _timeToMinutes(times?.$2);
    if (startMinutes == null || endMinutes == null) return _statusNone;

    if (currentMinutes >= startMinutes && currentMinutes <= endMinutes) {
      return _statusCurrent;
    }

    if (currentMinutes >= startMinutes) {
      return _statusNone;
    }

    for (final time in provider.timeConfig.chronologicalClassTimes) {
      final section = time.section;
      final displaySlot = provider.getDisplaySlotAt(week, weekday, section);
      if (displaySlot == null || !displaySlot.isActive) continue;
      if (displaySlot.slot.startSection != section) continue;

      final candidateTimes = provider.timeConfig.getSlotTime(
        displaySlot.slot.startSection,
        displaySlot.slot.endSection,
      );
      final candidateStart = _timeToMinutes(candidateTimes?.$1);
      if (candidateStart == null || candidateStart < currentMinutes) continue;

      return displaySlot.slot.courseId == slot.courseId &&
              displaySlot.slot.startSection == slot.startSection &&
              displaySlot.slot.endSection == slot.endSection
          ? _statusUpcoming
          : _statusNone;
    }

    return _statusNone;
  }

  int? _timeToMinutes(String? value) {
    if (value == null || value.isEmpty) return null;
    final parts = value.split(':');
    if (parts.length != 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return null;
    return hour * 60 + minute;
  }
}

class _EmptyScheduleCell extends StatelessWidget {
  final double height;
  final VoidCallback onLongPress;

  const _EmptyScheduleCell({required this.height, required this.onLongPress});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onLongPress: onLongPress,
      child: Container(
        height: height,
        margin: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    );
  }
}
