import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import 'package:hai_schedule/models/course.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/models/display_schedule_slot.dart';
import 'package:hai_schedule/models/semester_option.dart';
import 'package:hai_schedule/models/schedule_override.dart';
import 'package:hai_schedule/models/school_time.dart';
import 'package:hai_schedule/utils/schedule_display_slot_resolver.dart';
import 'package:hai_schedule/utils/schedule_override_validator.dart';
import 'package:hai_schedule/utils/week_calculator.dart';
import 'package:hai_schedule/services/app_repositories.dart';
import 'package:hai_schedule/services/schedule_derived_output_coordinator.dart';
import 'package:hai_schedule/services/schedule_state_loader.dart';

export '../models/display_schedule_slot.dart';

enum ScheduleTodayNavigationResult { success, outOfRange }

class ScheduleProvider extends ChangeNotifier {
  final ScheduleRepository _scheduleRepository = ScheduleRepository();
  final SchedulePreferencesRepository _preferencesRepository =
      SchedulePreferencesRepository();
  final ScheduleOverrideRepository _overrideRepository =
      ScheduleOverrideRepository();
  final SchoolTimeRepository _schoolTimeRepository = SchoolTimeRepository();
  final SyncRepository _syncRepository = SyncRepository();
  final ScheduleStateLoader _stateLoader = ScheduleStateLoader();
  final ScheduleDerivedOutputCoordinator _derivedOutputCoordinator =
      ScheduleDerivedOutputCoordinator();

  List<Course> _courses = [];
  List<ScheduleOverride> _overrides = [];
  final Map<String, List<DisplayScheduleSlot>> _displaySlotCache = {};
  ScheduleSource _activeScheduleSource = ScheduleSource.graduate;
  int _restoreGeneration = 0;
  int _currentWeek = 1;
  int _selectedWeek = 0;
  late WeekCalculator _weekCalc;
  late SchoolTimeConfig _timeConfig;
  String? _currentSemesterCode;
  List<String> _availableSemesterCodes = const [];
  List<SemesterOption> _availableSemesterOptions = const [];
  List<SemesterOption> _knownSemesterCatalog = const [];
  bool _hasSyncedAtLeastOneSemester = false;
  bool _activeSemesterConfirmedEmpty = false;
  late final Future<void> ready = _bootstrap();

  int _displayDays = 7;
  bool _showNonCurrentWeek = true;
  Future<void> _setCoursesTail = Future<void>.value();
  Future<void> _mergeCatalogTail = Future<void>.value();

  List<Course> get courses => _courses;
  List<ScheduleOverride> get overrides => _overrides;
  ScheduleSource get activeScheduleSource => _activeScheduleSource;
  int get currentWeek => _currentWeek;
  int get selectedWeek => _selectedWeek;
  WeekCalculator get weekCalc => _weekCalc;
  SchoolTimeConfig get timeConfig => _timeConfig;
  int get todayWeekday => _weekCalc.getTodayWeekday(_now());
  String? get currentSemesterCode => _currentSemesterCode;
  List<String> get availableSemesterCodes => _availableSemesterCodes;
  List<SemesterOption> get availableSemesterOptions =>
      _availableSemesterOptions;
  List<SemesterOption> get knownSemesterCatalog => _knownSemesterCatalog;
  bool get hasSyncedAtLeastOneSemester => _hasSyncedAtLeastOneSemester;
  bool get activeSemesterConfirmedEmpty => _activeSemesterConfirmedEmpty;
  bool get canManageSemesters =>
      _hasSyncedAtLeastOneSemester ||
      _knownSemesterCatalog.isNotEmpty ||
      _availableSemesterCodes.isNotEmpty;

  int get displayDays => _displayDays;
  bool get showNonCurrentWeek => _showNonCurrentWeek;

  final DateTime Function() _now;

  ScheduleProvider({DateTime Function() now = DateTime.now}) : _now = now {
    _timeConfig = SchoolTimeConfig.hainanuDefault();
    _applySemesterContext(null);
  }

  /// 仅在课程或 override 数据真正变更时调用，确保 [getDisplaySlotsForDay] /
  /// [getDisplaySlotAt] 的缓存与最新数据保持一致。纯 UI 状态变化（如选中周次、
  /// 显示天数）不应清空此缓存，避免不必要的重计算。
  void _invalidateDisplaySlotCache() {
    _displaySlotCache.clear();
  }

  void selectWeek(int week) {
    if (week >= 1 && week <= _weekCalc.totalWeeks) {
      _selectedWeek = week;
      notifyListeners();
    }
  }

  ScheduleTodayNavigationResult goToToday([DateTime? date]) {
    final targetDate = DateUtils.dateOnly(date ?? _now());
    if (!isDateWithinActiveSemester(targetDate)) {
      return ScheduleTodayNavigationResult.outOfRange;
    }

    _currentWeek = _weekCalc.getWeekNumber(targetDate);
    _selectedWeek = _currentWeek.clamp(1, _weekCalc.totalWeeks);
    notifyListeners();
    return ScheduleTodayNavigationResult.success;
  }

  ScheduleTodayNavigationResult goToCurrentWeek([DateTime? date]) {
    return goToToday(date);
  }

  void setDisplayDays(int days) {
    _displayDays = days;
    unawaited(_savePreferences());
    notifyListeners();
  }

  void toggleShowNonCurrentWeek() {
    _showNonCurrentWeek = !_showNonCurrentWeek;
    // 该开关影响 ScheduleDisplaySlotResolver.resolve 的返回结果，必须清掉缓存。
    _invalidateDisplaySlotCache();
    unawaited(_savePreferences());
    notifyListeners();
  }

  Future<void> switchSemester(String semesterCode) async {
    if (semesterCode.isEmpty || semesterCode == _currentSemesterCode) return;

    await _scheduleRepository.saveActiveSemesterCode(semesterCode);
    await _restorePersistedState();
  }

  Future<void> createSemester(String semesterCode) async {
    final normalized = semesterCode.trim();
    if (normalized.isEmpty) return;
    await _scheduleRepository.createEmptySemester(
      semesterCode: normalized,
      makeActive: true,
    );
    await _restorePersistedState();
  }

  Future<void> deleteSemester(String semesterCode) async {
    if (semesterCode.isEmpty) return;
    await _scheduleRepository.deleteSemester(semesterCode);
    await _restorePersistedState();
  }

  Future<void> reloadFromStorage() async {
    await _restorePersistedState();
  }

  void refreshCurrentWeek() {
    final week = _weekCalc.getWeekNumber(_now());
    if (week == _currentWeek) {
      // Weekday indicators also change when crossing midnight within a week.
      notifyListeners();
      return;
    }
    final followsCurrent =
        _selectedWeek == _currentWeek.clamp(1, _weekCalc.totalWeeks);
    _currentWeek = week;
    if (followsCurrent) _selectedWeek = week.clamp(1, _weekCalc.totalWeeks);
    notifyListeners();
  }

  Future<void> refreshKnownSemesterCatalog([
    List<SemesterOption>? options,
  ]) async {
    final nextCatalog =
        options ?? await _scheduleRepository.loadSemesterCatalog();
    if (_knownSemesterCatalog.length == nextCatalog.length &&
        _knownSemesterCatalog.every(nextCatalog.contains)) {
      return;
    }

    _knownSemesterCatalog = nextCatalog;
    _availableSemesterOptions = await _stateLoader.loadAvailableSemesterOptions(
      additional: _currentSemesterCode,
    );
    notifyListeners();
  }

  Future<void> mergeKnownSemesterOptions(
    List<SemesterOption> options, {
    ScheduleSource? source,
  }) {
    final capturedOptions = List<SemesterOption>.of(options);
    final capturedSource =
        source == null
            ? _scheduleRepository.captureActiveScheduleSource()
            : Future.value(source);
    final write = _mergeCatalogTail.then<void>(
      (_) async =>
          _mergeKnownSemesterOptionsNow(capturedOptions, await capturedSource),
    );
    _mergeCatalogTail = write.catchError((Object _) {});
    return write;
  }

  Future<void> _mergeKnownSemesterOptionsNow(
    List<SemesterOption> options,
    ScheduleSource source,
  ) async {
    final currentOptions = await _scheduleRepository.loadSemesterCatalog(
      source: source,
    );
    final merged = <String, SemesterOption>{};

    for (final option in currentOptions) {
      if (!option.isValid) continue;
      merged[option.normalizedCode] = SemesterOption(
        code: option.normalizedCode,
        name: option.normalizedName,
      );
    }

    for (final option in options) {
      if (!option.isValid) continue;
      final existing = merged[option.normalizedCode];
      final normalized = SemesterOption(
        code: option.normalizedCode,
        name: option.normalizedName,
      );
      merged[option.normalizedCode] =
          normalized.normalizedName.isNotEmpty
              ? normalized
              : (existing ?? normalized);
    }

    final nextOptions =
        merged.values.toList()..sort(
          (left, right) => right.normalizedCode.compareTo(left.normalizedCode),
        );
    if (!listEquals(currentOptions, nextOptions)) {
      await _scheduleRepository.saveSemesterCatalog(
        nextOptions,
        source: source,
      );
    }
    if (await _scheduleRepository.captureActiveScheduleSource() != source ||
        listEquals(_knownSemesterCatalog, nextOptions)) {
      return;
    }
    final available = await _stateLoader.loadAvailableSemesterOptions(
      additional: _currentSemesterCode,
    );
    if (await _scheduleRepository.captureActiveScheduleSource() != source) {
      return;
    }
    _knownSemesterCatalog = nextOptions;
    _availableSemesterOptions = available;
    notifyListeners();
  }

  /// Reflect the persisted sync outcome only for the currently active term.
  void notifyActiveSemesterSyncRecorded(String semesterCode, int count) {
    if (_currentSemesterCode != semesterCode) return;
    final confirmedEmpty = count == 0 && _courses.isEmpty;
    if (_activeSemesterConfirmedEmpty == confirmedEmpty) return;
    _activeSemesterConfirmedEmpty = confirmedEmpty;
    notifyListeners();
  }

  Future<void> markHasSyncedAtLeastOneSemester() async {
    if (_hasSyncedAtLeastOneSemester) {
      return;
    }
    await _scheduleRepository.saveHasSyncedAtLeastOneSemester(true);
    _hasSyncedAtLeastOneSemester = true;
    notifyListeners();
  }

  Future<void> updateTimeConfig(
    SchoolTimeConfig config, {
    ScheduleSource? source,
  }) async {
    final target =
        source ?? await _scheduleRepository.captureActiveScheduleSource();
    await _schoolTimeRepository.save(config, source: target);
    if (await _scheduleRepository.captureActiveScheduleSource() != target) {
      return;
    }
    _timeConfig = config;
    _invalidateDisplaySlotCache();
    await _syncDerivedOutputs(forceReminderRebuild: true);
    notifyListeners();
  }

  Future<void> resetTimeConfigToDefault({ScheduleSource? source}) async {
    final target =
        source ?? await _scheduleRepository.captureActiveScheduleSource();
    await _schoolTimeRepository.reset(source: target);
    if (await _scheduleRepository.captureActiveScheduleSource() != target) {
      return;
    }
    _timeConfig = SchoolTimeConfig.hainanuDefault();
    _invalidateDisplaySlotCache();
    await _syncDerivedOutputs(forceReminderRebuild: true);
    notifyListeners();
  }

  DisplayScheduleSlot? getDisplaySlotAt(int week, int weekday, int section) {
    return ScheduleDisplaySlotResolver.resolve(
      week: week,
      weekday: weekday,
      section: section,
      courses: _courses,
      overrides: _overrides,
      weekCalc: _weekCalc,
      showNonCurrentWeek: _showNonCurrentWeek,
    );
  }

  ScheduleSlot? getNonActiveSlotAt(int week, int weekday, int section) {
    final displaySlot = getDisplaySlotAt(week, weekday, section);
    if (displaySlot == null || displaySlot.isActive) return null;
    return displaySlot.slot;
  }

  List<DisplayScheduleSlot> getDisplaySlotsForDay(int week, int weekday) {
    final key = '$week-$weekday';
    return _displaySlotCache.putIfAbsent(key, () {
      final slots = <DisplayScheduleSlot>[];
      for (final time in _timeConfig.chronologicalClassTimes) {
        final section = time.section;
        final displaySlot = getDisplaySlotAt(week, weekday, section);
        if (displaySlot == null) continue;
        if (displaySlot.slot.startSection != section) continue;
        slots.add(displaySlot);
      }
      return slots;
    });
  }

  String getTeacherForSlot(ScheduleSlot slot) {
    return ScheduleDisplaySlotResolver.teacherForSlot(
      courses: _courses,
      slot: slot,
    );
  }

  DateTime getDateForSlot(int week, int weekday) =>
      _weekCalc.getDate(week, weekday);

  bool isDateWithinActiveSemester(DateTime date) {
    final targetDate = DateUtils.dateOnly(date);
    final semesterStart = DateUtils.dateOnly(_weekCalc.semesterStart);
    final semesterEnd = semesterStart.add(
      Duration(days: (_weekCalc.totalWeeks * 7) - 1),
    );
    return !targetDate.isBefore(semesterStart) &&
        !targetDate.isAfter(semesterEnd);
  }

  ScheduleOverride? getOverrideForDateSlot(
    DateTime date,
    int weekday,
    int section,
  ) {
    return ScheduleDisplaySlotResolver.overrideForDateSlot(
      date: date,
      weekday: weekday,
      section: section,
      overrides: _overrides,
    );
  }

  Future<void> upsertOverride(ScheduleOverride override) async {
    final semesterCode = await _stateLoader.resolveTargetSemesterCode(
      _currentSemesterCode,
    );
    final updated =
        _overrides.where((item) => item.id != override.id).toList()..add(
          ScheduleOverride(
            id: override.id,
            semesterCode: semesterCode,
            dateKey: override.dateKey,
            weekday: override.weekday,
            startSection: override.startSection,
            endSection: override.endSection,
            type: override.type,
            targetCourseId: override.targetCourseId,
            courseName: override.courseName,
            teacher: override.teacher,
            location: override.location,
            note: override.note,
            status: override.status,
            sourceCourseName: override.sourceCourseName,
            sourceTeacher: override.sourceTeacher,
            sourceLocation: override.sourceLocation,
            sourceStartSection: override.sourceStartSection,
            sourceEndSection: override.sourceEndSection,
          ),
        );
    _overrides =
        updated..sort((a, b) {
          final dateCompare = a.dateKey.compareTo(b.dateKey);
          if (dateCompare != 0) return dateCompare;
          return a.startSection.compareTo(b.startSection);
        });
    await _overrideRepository.save(
      semesterCode: semesterCode,
      overrides: _overrides,
    );
    await _revalidateOverridesForSemester(semesterCode);
    _invalidateDisplaySlotCache();
    await _syncDerivedOutputs(forceReminderRebuild: true);
    notifyListeners();
  }

  Future<void> removeOverride(String overrideId) async {
    final semesterCode = await _stateLoader.resolveTargetSemesterCode(
      _currentSemesterCode,
    );
    _overrides = _overrides.where((item) => item.id != overrideId).toList();
    await _overrideRepository.save(
      semesterCode: semesterCode,
      overrides: _overrides,
    );
    _invalidateDisplaySlotCache();
    await _syncDerivedOutputs(forceReminderRebuild: true);
    notifyListeners();
  }

  Future<void> setCourses(
    List<Course> courses, {
    String? semesterCode,
    String? rawScheduleJson,
  }) {
    final write = _setCoursesTail.then<void>((_) {
      return _setCoursesNow(
        courses,
        semesterCode: semesterCode,
        rawScheduleJson: rawScheduleJson,
      );
    });
    _setCoursesTail = write.catchError((Object _) {});
    return write;
  }

  Future<void> _setCoursesNow(
    List<Course> courses, {
    String? semesterCode,
    String? rawScheduleJson,
  }) async {
    final resolvedSemester = await _stateLoader.resolveTargetSemesterCode(
      semesterCode,
    );
    final semesterStart = _stateLoader.inferSemesterStartFromRawScheduleJson(
      rawScheduleJson,
      semesterCode: resolvedSemester,
    );
    if (resolvedSemester != _currentSemesterCode) {
      _overrides = await _overrideRepository.load(resolvedSemester);
    }
    if (resolvedSemester != _currentSemesterCode || courses.isNotEmpty) {
      _activeSemesterConfirmedEmpty = false;
    }
    _courses = courses;
    _applySemesterContext(
      resolvedSemester,
      semesterStartOverride: semesterStart,
    );
    // 只在磁盘有有效数据时才覆盖内存 catalog，避免磁盘空值覆盖
    // mergeKnownSemesterOptions 刚写入的内存数据（竞态防御）。
    final diskCatalog = await _scheduleRepository.loadSemesterCatalog();
    if (diskCatalog.isNotEmpty) {
      _knownSemesterCatalog = diskCatalog;
    }
    _availableSemesterCodes = await _stateLoader.loadAvailableSemesterCodes(
      additional: resolvedSemester,
    );
    _availableSemesterOptions = await _stateLoader.loadAvailableSemesterOptions(
      additional: resolvedSemester,
    );
    await _scheduleRepository.saveSemesterSchedule(
      semesterCode: resolvedSemester,
      rawScheduleJson: rawScheduleJson,
      courses: courses,
      makeActive: true,
      semesterStart: _weekCalc.semesterStart,
    );
    await _revalidateOverridesForSemester(resolvedSemester);
    _invalidateDisplaySlotCache();
    await _syncDerivedOutputs(forceReminderRebuild: true);
    notifyListeners();
  }

  Future<void> _bootstrap() async {
    await _restorePersistedState();
  }

  Future<void> _restorePersistedState() async {
    final generation = ++_restoreGeneration;
    final source = await _scheduleRepository.captureActiveScheduleSource();
    final state = await _stateLoader.load();
    final semesterCode = state.currentSemesterCode;
    final emptyRecord =
        state.courses.isEmpty && semesterCode != null
            ? await _syncRepository.loadSemesterSyncRecord(
              semesterCode,
              source: source,
            )
            : null;
    if (await _scheduleRepository.captureActiveScheduleSource() != source ||
        generation != _restoreGeneration) {
      return;
    }
    if (_activeScheduleSource != source) _selectedWeek = 0;
    _activeScheduleSource = source;
    _applyLoadedState(state);
    _activeSemesterConfirmedEmpty = emptyRecord?.count == 0;
    await _revalidateOverridesForSemester(state.currentSemesterCode);
    _invalidateDisplaySlotCache();
    await _syncDerivedOutputs(forceReminderRebuild: true);
    notifyListeners();
  }

  Future<void> _savePreferences() async {
    await _preferencesRepository.save(
      displayDays: _displayDays,
      showNonCurrentWeek: _showNonCurrentWeek,
    );
  }

  Future<void> _syncDerivedOutputs({bool forceReminderRebuild = false}) async {
    await _derivedOutputCoordinator.sync(
      courses: _courses,
      overrides: _overrides,
      weekCalc: _weekCalc,
      timeConfig: _timeConfig,
      forceReminderRebuild: forceReminderRebuild,
    );
  }

  void _applySemesterContext(
    String? semesterCode, {
    DateTime? semesterStartOverride,
  }) {
    // 只在同一学期刷新时保留手选周，不能沿用启动时的临时周次。
    final semesterChanged = semesterCode != _currentSemesterCode;
    _currentSemesterCode = semesterCode;
    _weekCalc =
        semesterStartOverride == null
            ? WeekCalculator.hainanuSemester(semesterCode)
            : WeekCalculator(semesterStart: semesterStartOverride);
    _currentWeek = _weekCalc.getWeekNumber(_now());
    final desiredWeek =
        semesterChanged || _selectedWeek == 0 ? _currentWeek : _selectedWeek;
    _selectedWeek = desiredWeek.clamp(1, _weekCalc.totalWeeks);
  }

  Future<void> _revalidateOverridesForSemester(String? semesterCode) async {
    if (semesterCode == null || semesterCode.isEmpty) return;

    final result = ScheduleOverrideValidator.revalidate(
      overrides: _overrides,
      courses: _courses,
      semesterCode: semesterCode,
      weekCalc: _weekCalc,
    );
    _overrides = result.overrides;

    if (result.changed) {
      await _overrideRepository.save(
        semesterCode: semesterCode,
        overrides: _overrides,
      );
    }
  }

  void _applyLoadedState(LoadedScheduleState state) {
    _courses = state.courses;
    _overrides = state.overrides;
    _timeConfig = state.timeConfig;
    _availableSemesterCodes = state.availableSemesterCodes;
    _availableSemesterOptions = state.availableSemesterOptions;
    _knownSemesterCatalog = state.knownSemesterCatalog;
    _hasSyncedAtLeastOneSemester = state.hasSyncedAtLeastOneSemester;
    _displayDays = state.displayDays;
    _showNonCurrentWeek = state.showNonCurrentWeek;
    _applySemesterContext(
      state.currentSemesterCode,
      semesterStartOverride: state.semesterStart,
    );
  }
}
