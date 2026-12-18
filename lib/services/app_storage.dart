import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hai_schedule/models/course.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/models/semester_option.dart';
import 'package:hai_schedule/models/schedule_override.dart';
import 'package:hai_schedule/models/school_time.dart';
import 'package:hai_schedule/models/storage_records.dart';
import 'package:hai_schedule/models/auto_sync_status_patch.dart';
import 'package:hai_schedule/utils/app_platform.dart';
import 'package:hai_schedule/utils/app_storage_codec.dart';
import 'package:hai_schedule/utils/app_storage_schema.dart';
import 'package:hai_schedule/utils/cookie_snapshot_store.dart';
import 'package:hai_schedule/utils/persist_retry.dart';

export '../models/storage_records.dart';
export '../models/auto_sync_status_patch.dart';

class AppStorage {
  AppStorage._();

  static final AppStorage instance = AppStorage._();
  @visibleForTesting
  static bool? debugForceAndroid;

  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();
  static final CookieSnapshotStore _cookieSnapshotStore = CookieSnapshotStore(
    secureStorage: _secureStorage,
    isAndroid: () => _isAndroid,
  );

  static const String _coursesKey = AppStorageSchema.coursesKey;
  static const String _displayDaysKey = AppStorageSchema.displayDaysKey;
  static const String _showNonCurrentWeekKey =
      AppStorageSchema.showNonCurrentWeekKey;
  static const String _activeScheduleSourceKey =
      AppStorageSchema.activeScheduleSourceKey;

  static const String _lastFetchTimeKey = AppStorageSchema.lastFetchTimeKey;
  static const String _lastAttemptTimeKey = AppStorageSchema.lastAttemptTimeKey;
  static const String _lastErrorKey = AppStorageSchema.lastErrorKey;
  static const String _lastMessageKey = AppStorageSchema.lastMessageKey;
  static const String _lastStateKey = AppStorageSchema.lastStateKey;
  static const String _lastSourceKey = AppStorageSchema.lastSourceKey;
  static const String _lastDiffSummaryKey = AppStorageSchema.lastDiffSummaryKey;
  static const String _lastStateSemesterCodeKey =
      AppStorageSchema.lastStateSemesterCodeKey;
  static const String _nextSyncTimeKey = AppStorageSchema.nextSyncTimeKey;
  static const String _frequencyKey = AppStorageSchema.frequencyKey;
  static const String _customIntervalMinutesKey =
      AppStorageSchema.customIntervalMinutesKey;
  static const String _semesterKey = AppStorageSchema.semesterKey;
  static const String _legacySemesterKey = AppStorageSchema.legacySemesterKey;
  static const String _activeSemesterKey = AppStorageSchema.activeSemesterKey;
  static const String _scheduleArchiveKey = AppStorageSchema.scheduleArchiveKey;
  static const String _semesterCatalogKey = AppStorageSchema.semesterCatalogKey;
  static const String _semesterSyncRecordsKey =
      AppStorageSchema.semesterSyncRecordsKey;
  static const String _hasSyncedAtLeastOneSemesterKey =
      AppStorageSchema.hasSyncedAtLeastOneSemesterKey;
  static const String _scheduleOverridesKey =
      AppStorageSchema.scheduleOverridesKey;
  static const String _schoolTimeConfigKey =
      AppStorageSchema.schoolTimeConfigKey;
  static const String _schoolTimeGeneratorSettingsKey =
      AppStorageSchema.schoolTimeGeneratorSettingsKey;
  static const String _lastScheduleJsonKey =
      AppStorageSchema.lastScheduleJsonKey;
  static const String _cookieSnapshotKey = AppStorageSchema.cookieSnapshotKey;
  static const String _syncInvalidationFlagKey =
      AppStorageSchema.syncInvalidationFlagKey;
  static const String _syncWritingLockKey = AppStorageSchema.syncWritingLockKey;
  static const String _studentIdKey = AppStorageSchema.studentIdKey;
  static const String _reminderLeadTimeKey =
      AppStorageSchema.reminderLeadTimeKey;
  static const String _reminderLastBuildTimeKey =
      AppStorageSchema.reminderLastBuildTimeKey;
  static const String _reminderHorizonEndKey =
      AppStorageSchema.reminderHorizonEndKey;
  static const String _reminderScheduledCountKey =
      AppStorageSchema.reminderScheduledCountKey;
  static const String _reminderExactAlarmEnabledKey =
      AppStorageSchema.reminderExactAlarmEnabledKey;

  Future<SharedPreferences>? _prefsFuture;
  SharedPreferences? _loadedPrefs;

  Future<SharedPreferences> get _prefs =>
      _prefsFuture ??= SharedPreferences.getInstance().then((prefs) {
        _loadedPrefs = prefs;
        return prefs;
      });

  static bool get _isAndroid =>
      debugForceAndroid ?? AppPlatform.instance.isAndroid;

  static String _sourceScopedKey(String key, ScheduleSource source) =>
      source.isGraduate ? key : '${source.value}.$key';

  static String _keyForPrefs(
    SharedPreferences prefs,
    String key, {
    ScheduleSource? source,
  }) => _sourceScopedKey(key, source ?? _readActiveScheduleSource(prefs));

  static ScheduleSource _readActiveScheduleSource(SharedPreferences prefs) =>
      ScheduleSource.fromValue(prefs.getString(_activeScheduleSourceKey));

  void resetForTesting() {
    _prefsFuture = null;
    _loadedPrefs = null;
  }

  Future<ScheduleSource> captureActiveScheduleSource() {
    final prefs = _loadedPrefs;
    return prefs == null
        ? loadActiveScheduleSource()
        : Future.value(_readActiveScheduleSource(prefs));
  }

  Future<ScheduleSource> loadActiveScheduleSource() async {
    final prefs = await _reloadedPrefs();
    return _readActiveScheduleSource(prefs);
  }

  Future<void> saveActiveScheduleSource(ScheduleSource source) async {
    final prefs = await _reloadedPrefs();
    final previous = _readActiveScheduleSource(prefs);
    if (previous != source) await bumpAuthGeneration(previous);
    await prefs.setString(_activeScheduleSourceKey, source.value);
  }

  Future<List<Course>> loadCourses() async {
    final prefs = await _reloadedPrefs();
    final coursesKey = _keyForPrefs(prefs, _coursesKey);
    final activeSemester = _readActiveSemesterCode(prefs);
    if (activeSemester != null && activeSemester.isNotEmpty) {
      final archive = AppStorageCodec.readSemesterArchive(
        await _loadScheduleArchiveMapFromPrefs(prefs),
        activeSemester,
      );
      return archive?.courses ?? const <Course>[];
    }

    return AppStorageCodec.decodeGlobalCourseMirror(
      prefs.getStringList(coursesKey),
    );
  }

  Future<void> saveCourses(List<Course> courses) async {
    final prefs = await _prefs;
    final coursesKey = _keyForPrefs(prefs, _coursesKey);
    final jsonList =
        courses.map((course) => json.encode(course.toJson())).toList();
    await prefs.setStringList(coursesKey, jsonList);

    final activeSemester = await loadActiveSemesterCode();
    if (activeSemester != null && activeSemester.isNotEmpty) {
      await saveSemesterArchive(semesterCode: activeSemester, courses: courses);
    }
  }

  Future<String?> loadRawScheduleJson() async {
    final prefs = await _reloadedPrefs();
    final activeSemester = _readActiveSemesterCode(prefs);
    if (activeSemester != null && activeSemester.isNotEmpty) {
      final archive = AppStorageCodec.readSemesterArchive(
        await _loadScheduleArchiveMapFromPrefs(prefs),
        activeSemester,
      );
      return archive?.rawScheduleJson;
    }

    return prefs.getString(_keyForPrefs(prefs, _lastScheduleJsonKey));
  }

  Future<void> saveRawScheduleJson(String jsonValue) async {
    final prefs = await _prefs;
    await prefs.setString(_keyForPrefs(prefs, _lastScheduleJsonKey), jsonValue);

    final activeSemester = await loadActiveSemesterCode();
    if (activeSemester != null && activeSemester.isNotEmpty) {
      await saveSemesterArchive(
        semesterCode: activeSemester,
        rawScheduleJson: jsonValue,
      );
    }
  }

  Future<String?> loadActiveSemesterCode({ScheduleSource? source}) async {
    final prefs = await _reloadedPrefs();
    return _readActiveSemesterCode(prefs, source: source);
  }

  Future<void> saveActiveSemesterCode(String semester) async {
    final prefs = await _reloadedPrefs();
    final archive = await _loadScheduleArchiveMapFromPrefs(prefs);
    final entry =
        archive[semester] is Map<String, dynamic>
            ? Map<String, dynamic>.from(
              archive[semester] as Map<String, dynamic>,
            )
            : null;
    await _applyActiveSemesterSnapshot(
      prefs,
      semesterCode: semester,
      entry: entry,
    );
  }

  Future<List<String>> loadAvailableSemesterCodes() async {
    final prefs = await _reloadedPrefs();
    final archive = AppStorageCodec.decodeScheduleArchiveMap(
      prefs.getString(_keyForPrefs(prefs, _scheduleArchiveKey)),
    );
    final codes = archive.keys.toList()..sort((a, b) => b.compareTo(a));
    if (codes.isEmpty) {
      final legacy = _readSemesterCode(prefs);
      return legacy == null || legacy.isEmpty ? const [] : <String>[legacy];
    }
    return codes;
  }

  Future<List<SemesterOption>> loadSemesterCatalog({
    ScheduleSource? source,
  }) async {
    final prefs = await _reloadedPrefs();
    final semesterCatalogKey = _sourceScopedKey(
      _semesterCatalogKey,
      source ?? _readActiveScheduleSource(prefs),
    );
    final stored = prefs.get(semesterCatalogKey);
    if (stored is List<String>) {
      try {
        return _decodeSemesterCatalogItems(stored.map(json.decode));
      } catch (_) {
        return const <SemesterOption>[];
      }
    }

    final legacyRaw = stored;
    if (legacyRaw is! String || legacyRaw.isEmpty) {
      return const <SemesterOption>[];
    }

    try {
      final decoded = json.decode(legacyRaw);
      if (decoded is! List) {
        return const <SemesterOption>[];
      }
      return _decodeSemesterCatalogItems(decoded);
    } catch (_) {
      return const <SemesterOption>[];
    }
  }

  Future<List<SemesterOption>> loadKnownSemesterOptions() =>
      loadSemesterCatalog();

  Future<void> saveSemesterCatalog(
    List<SemesterOption> options, {
    ScheduleSource? source,
  }) async {
    final prefs = await _prefs;
    final semesterCatalogKey = _sourceScopedKey(
      _semesterCatalogKey,
      source ?? _readActiveScheduleSource(prefs),
    );
    final encodedItems = options
        .where((item) => item.isValid)
        .map((item) => json.encode(item.toJson()))
        .toList(growable: false);
    await PersistRetry.run(
      description: '学期目录',
      maxAttempts: 4,
      delay: const Duration(milliseconds: 200),
      write: () => prefs.setStringList(semesterCatalogKey, encodedItems),
      verify: () async {
        await prefs.reload();
        return _sameStringList(
          prefs.getStringList(semesterCatalogKey),
          encodedItems,
        );
      },
    );
  }

  Future<void> saveKnownSemesterOptions(List<SemesterOption> options) =>
      saveSemesterCatalog(options);

  List<SemesterOption> _decodeSemesterCatalogItems(Iterable<dynamic> items) {
    return items
        .whereType<Map>()
        .map((item) => SemesterOption.fromJson(Map<String, dynamic>.from(item)))
        .where((item) => item.isValid)
        .toList();
  }

  bool _sameStringList(List<String>? left, List<String> right) {
    if (left == null || left.length != right.length) {
      return false;
    }
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) {
        return false;
      }
    }
    return true;
  }

  Future<bool> loadHasSyncedAtLeastOneSemester() async {
    final prefs = await _reloadedPrefs();
    final hasSyncedKey = _keyForPrefs(prefs, _hasSyncedAtLeastOneSemesterKey);
    final stored = prefs.getBool(hasSyncedKey);
    if (stored != null) {
      return stored;
    }

    final migrated = await _migrateHasSyncedAtLeastOneSemester(prefs);
    return migrated;
  }

  Future<void> saveHasSyncedAtLeastOneSemester(bool value) async {
    final prefs = await _prefs;
    await prefs.setBool(
      _keyForPrefs(prefs, _hasSyncedAtLeastOneSemesterKey),
      value,
    );
  }

  Future<SemesterSyncRecord?> loadSemesterSyncRecord(
    String semesterCode, {
    ScheduleSource? source,
  }) async {
    final prefs = await _reloadedPrefs();
    return _readSemesterSyncRecord(prefs, semesterCode, source: source);
  }

  Future<void> saveSemesterSyncRecord({
    required String semesterCode,
    required int count,
    required DateTime lastSyncTime,
  }) async {
    final prefs = await _reloadedPrefs();
    final semesterSyncRecordsKey = _keyForPrefs(prefs, _semesterSyncRecordsKey);
    final records = AppStorageCodec.decodeSemesterSyncRecordMap(
      prefs.getString(semesterSyncRecordsKey),
    );
    if (records.isEmpty) {
      final legacySemester =
          prefs.getString(_keyForPrefs(prefs, _lastStateSemesterCodeKey)) ??
          _readActiveSemesterCode(prefs);
      if (legacySemester != null && legacySemester != semesterCode) {
        final legacyRecord = _readSemesterSyncRecord(prefs, legacySemester);
        if (legacyRecord != null) records[legacySemester] = legacyRecord;
      }
    }
    records[semesterCode] = SemesterSyncRecord(
      count: count,
      lastSyncTime: lastSyncTime,
    );
    await prefs.setString(
      semesterSyncRecordsKey,
      AppStorageCodec.encodeSemesterSyncRecordMap(records),
    );
  }

  Future<StoredSemesterSchedule?> loadSemesterArchive(
    String semesterCode, {
    ScheduleSource? source,
  }) async {
    final prefs = await _reloadedPrefs();
    return AppStorageCodec.readSemesterArchive(
      await _loadScheduleArchiveMapFromPrefs(prefs, source: source),
      semesterCode,
    );
  }

  Future<void> saveSemesterArchive({
    required String semesterCode,
    String? rawScheduleJson,
    List<Course>? courses,
    bool makeActive = false,
    DateTime? semesterStart,
  }) async {
    final prefs = await _reloadedPrefs();
    final archive = await _loadScheduleArchiveMapFromPrefs(prefs);
    final scheduleArchiveKey = _keyForPrefs(prefs, _scheduleArchiveKey);
    final previous = archive[semesterCode];
    final previousMap =
        previous is Map<String, dynamic>
            ? Map<String, dynamic>.from(previous)
            : <String, dynamic>{};

    if (rawScheduleJson != null) {
      previousMap['rawScheduleJson'] = rawScheduleJson;
    }
    if (courses != null) {
      previousMap['courses'] =
          courses.map((course) => course.toJson()).toList();
    }

    if (semesterStart != null) {
      previousMap['semesterStart'] = _semesterDateKey(semesterStart);
    }
    archive[semesterCode] = previousMap;

    await prefs.setString(
      scheduleArchiveKey,
      AppStorageCodec.encodeScheduleArchiveMap(archive),
    );

    if (makeActive) {
      await _applyActiveSemesterSnapshot(
        prefs,
        semesterCode: semesterCode,
        entry: previousMap,
      );
    }
  }

  static String _semesterDateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  /// Background writes use a fixed source/keyspace and never select a semester.
  Future<bool> storeBackgroundSchedule({
    required ScheduleSource source,
    required String semester,
    required int authGeneration,
    required List<Course> courses,
    required String rawScheduleJson,
    required DateTime semesterStart,
    required DateTime fetchedAt,
    required String syncSource,
    required String diffSummary,
    required String message,
    String? cookie,
  }) async {
    if (courses.isEmpty) return false;
    final prefs = await _reloadedPrefs();
    String key(String name) => _sourceScopedKey(name, source);
    bool current() =>
        _readActiveScheduleSource(prefs) == source &&
        _readActiveSemesterCode(prefs) == semester &&
        (prefs.getInt(key(_authGenerationKey)) ?? 0) == authGeneration &&
        prefs.getBool(key(_syncInvalidationFlagKey)) != true;
    if (!current()) return false;

    if (cookie != null && cookie.isNotEmpty) {
      // Do not remove the invalidation flag: a concurrent clear must win.
      await _cookieSnapshotStore.persist(cookie, source: source);
    }
    if (_isAndroid) await prefs.reload();
    if (!current()) return false;
    final archive = AppStorageCodec.decodeScheduleArchiveMap(
      prefs.getString(key(_scheduleArchiveKey)),
    );
    final previous = archive[semester];
    archive[semester] = <String, dynamic>{
      if (previous is Map<String, dynamic>) ...previous,
      'rawScheduleJson': rawScheduleJson,
      'courses': courses.map((course) => course.toJson()).toList(),
      'semesterStart': _semesterDateKey(semesterStart),
    };
    final records = AppStorageCodec.decodeSemesterSyncRecordMap(
      prefs.getString(key(_semesterSyncRecordsKey)),
    );
    records[semester] = SemesterSyncRecord(
      count: courses.length,
      lastSyncTime: fetchedAt,
    );
    if (!await prefs.setString(
      key(_scheduleArchiveKey),
      AppStorageCodec.encodeScheduleArchiveMap(archive),
    )) {
      return false;
    }
    await prefs.setString(
      key(_semesterSyncRecordsKey),
      AppStorageCodec.encodeSemesterSyncRecordMap(records),
    );
    await prefs.setString(key(_lastFetchTimeKey), fetchedAt.toIso8601String());
    await prefs.setString(
      key(_lastAttemptTimeKey),
      fetchedAt.toIso8601String(),
    );
    await prefs.setString(key(_lastStateKey), 'success');
    await prefs.setString(key(_lastSourceKey), syncSource);
    await prefs.setString(key(_lastMessageKey), message);
    await prefs.setString(key(_lastStateSemesterCodeKey), semester);
    await prefs.setString(key(_lastDiffSummaryKey), diffSummary);
    await prefs.remove(key(_lastErrorKey));
    await prefs.setBool(key(_hasSyncedAtLeastOneSemesterKey), true);
    return true;
  }

  Future<void> deleteSemesterArchive(String semesterCode) async {
    final prefs = await _reloadedPrefs();
    final archive = await _loadScheduleArchiveMapFromPrefs(prefs);
    final semesterSyncRecordsKey = _keyForPrefs(prefs, _semesterSyncRecordsKey);
    final scheduleOverridesKey = _keyForPrefs(prefs, _scheduleOverridesKey);
    archive.remove(semesterCode);

    await prefs.setString(
      _keyForPrefs(prefs, _scheduleArchiveKey),
      AppStorageCodec.encodeScheduleArchiveMap(archive),
    );

    final syncRecords = AppStorageCodec.decodeSemesterSyncRecordMap(
      prefs.getString(semesterSyncRecordsKey),
    );
    if (syncRecords.remove(semesterCode) != null) {
      await prefs.setString(
        semesterSyncRecordsKey,
        AppStorageCodec.encodeSemesterSyncRecordMap(syncRecords),
      );
    }

    final overrides = AppStorageCodec.decodeScheduleOverrides(
      prefs.getString(scheduleOverridesKey),
    );
    final retainedOverrides =
        overrides.where((item) => item.semesterCode != semesterCode).toList();
    await prefs.setString(
      scheduleOverridesKey,
      AppStorageCodec.encodeScheduleOverrides(retainedOverrides),
    );

    final activeSemester = _readActiveSemesterCode(prefs);
    final storedSemester = _readSemesterCode(prefs);
    final legacySemester = prefs.getString(
      _keyForPrefs(prefs, _legacySemesterKey),
    );
    if (activeSemester == semesterCode ||
        storedSemester == semesterCode ||
        legacySemester == semesterCode) {
      final fallbackCodes =
          archive.keys.toList()..sort((a, b) => b.compareTo(a));
      if (fallbackCodes.isNotEmpty) {
        final fallbackCode = fallbackCodes.first;
        final fallbackEntry =
            archive[fallbackCode] is Map<String, dynamic>
                ? Map<String, dynamic>.from(
                  archive[fallbackCode] as Map<String, dynamic>,
                )
                : null;
        await _applyActiveSemesterSnapshot(
          prefs,
          semesterCode: fallbackCode,
          entry: fallbackEntry,
        );
      } else {
        await _applyActiveSemesterSnapshot(prefs);
      }
    }
  }

  Future<List<ScheduleOverride>> loadScheduleOverrides({
    String? semesterCode,
  }) async {
    final prefs = await _reloadedPrefs();
    final allOverrides = AppStorageCodec.decodeScheduleOverrides(
      prefs.getString(_keyForPrefs(prefs, _scheduleOverridesKey)),
    );
    final activeSemester = semesterCode ?? _readActiveSemesterCode(prefs);
    return allOverrides
        .where(
          (item) =>
              activeSemester == null || item.semesterCode == activeSemester,
        )
        .toList();
  }

  Future<void> saveScheduleOverrides(
    List<ScheduleOverride> overrides, {
    required String semesterCode,
  }) async {
    final prefs = await _reloadedPrefs();
    final scheduleOverridesKey = _keyForPrefs(prefs, _scheduleOverridesKey);
    final existing = AppStorageCodec.decodeScheduleOverrides(
      prefs.getString(scheduleOverridesKey),
    );

    final merged =
        existing.where((item) => item.semesterCode != semesterCode).toList()
          ..addAll(overrides);

    await prefs.setString(
      scheduleOverridesKey,
      AppStorageCodec.encodeScheduleOverrides(merged),
    );
  }

  Future<SchoolTimeConfig> loadSchoolTimeConfig({
    ScheduleSource? source,
  }) async {
    final prefs = await _reloadedPrefs();
    return AppStorageCodec.decodeSchoolTimeConfig(
      prefs.getString(
        _keyForPrefs(prefs, _schoolTimeConfigKey, source: source),
      ),
    );
  }

  Future<void> saveSchoolTimeConfig(
    SchoolTimeConfig config, {
    ScheduleSource? source,
  }) async {
    final prefs = await _reloadedPrefs();
    await prefs.setString(
      _keyForPrefs(prefs, _schoolTimeConfigKey, source: source),
      json.encode(config.toJson()),
    );
  }

  Future<void> clearSchoolTimeConfig({ScheduleSource? source}) async {
    final prefs = await _reloadedPrefs();
    await prefs.remove(
      _keyForPrefs(prefs, _schoolTimeConfigKey, source: source),
    );
    await prefs.remove(
      _keyForPrefs(prefs, _schoolTimeGeneratorSettingsKey, source: source),
    );
  }

  Future<SchoolTimeGeneratorSettings> loadSchoolTimeGeneratorSettings({
    ScheduleSource? source,
  }) async {
    final prefs = await _reloadedPrefs();
    return AppStorageCodec.decodeSchoolTimeGeneratorSettings(
      prefs.getString(
        _keyForPrefs(prefs, _schoolTimeGeneratorSettingsKey, source: source),
      ),
    );
  }

  Future<void> saveSchoolTimeGeneratorSettings(
    SchoolTimeGeneratorSettings settings, {
    ScheduleSource? source,
  }) async {
    final prefs = await _reloadedPrefs();
    await prefs.setString(
      _keyForPrefs(prefs, _schoolTimeGeneratorSettingsKey, source: source),
      json.encode(settings.toJson()),
    );
  }

  Future<ScheduleViewPreferences> loadScheduleViewPreferences() async {
    final prefs = await _prefs;
    return ScheduleViewPreferences(
      displayDays: prefs.getInt(_displayDaysKey) ?? 7,
      showNonCurrentWeek: prefs.getBool(_showNonCurrentWeekKey) ?? true,
    );
  }

  Future<void> saveScheduleViewPreferences({
    required int displayDays,
    required bool showNonCurrentWeek,
  }) async {
    final prefs = await _prefs;
    await prefs.setInt(_displayDaysKey, displayDays);
    await prefs.setBool(_showNonCurrentWeekKey, showNonCurrentWeek);
  }

  Future<StoredAutoSyncRecord> loadAutoSyncRecord({
    String? semesterCode,
    ScheduleSource? source,
  }) async {
    final prefs = await _reloadedPrefs();
    final lastStateSemesterCodeKey = _keyForPrefs(
      prefs,
      _lastStateSemesterCodeKey,
      source: source,
    );
    final resolvedSemester =
        semesterCode?.trim().isNotEmpty == true
            ? semesterCode!.trim()
            : _readActiveSemesterCode(prefs, source: source);
    final semesterSyncRecord = _readSemesterSyncRecord(
      prefs,
      resolvedSemester,
      source: source,
    );
    final stateSemesterCode = prefs.getString(lastStateSemesterCodeKey);
    final stateMatchesActive =
        resolvedSemester != null &&
        resolvedSemester.isNotEmpty &&
        stateSemesterCode == resolvedSemester;

    return StoredAutoSyncRecord(
      frequency:
          prefs.getString(_keyForPrefs(prefs, _frequencyKey, source: source)) ??
          'daily',
      customIntervalMinutes: prefs.getInt(
        _keyForPrefs(prefs, _customIntervalMinutesKey, source: source),
      ),
      lastFetchTime: semesterSyncRecord?.lastSyncTime,
      lastAttemptTime:
          stateMatchesActive
              ? AppStorageCodec.readTime(
                prefs.getString(
                  _keyForPrefs(prefs, _lastAttemptTimeKey, source: source),
                ),
              )
              : null,
      nextSyncTime: AppStorageCodec.readTime(
        prefs.getString(_keyForPrefs(prefs, _nextSyncTimeKey, source: source)),
      ),
      state:
          stateMatchesActive
              ? prefs.getString(
                _keyForPrefs(prefs, _lastStateKey, source: source),
              )
              : semesterSyncRecord != null
              ? 'success'
              : 'idle',
      message:
          stateMatchesActive
              ? prefs.getString(
                _keyForPrefs(prefs, _lastMessageKey, source: source),
              )
              : semesterSyncRecord != null
              ? '当前学期已同步 ${semesterSyncRecord.count} 门课程'
              : '当前学期未同步',
      lastError:
          stateMatchesActive
              ? prefs.getString(
                _keyForPrefs(prefs, _lastErrorKey, source: source),
              )
              : null,
      lastSource:
          stateMatchesActive
              ? prefs.getString(
                _keyForPrefs(prefs, _lastSourceKey, source: source),
              )
              : null,
      lastDiffSummary:
          stateMatchesActive
              ? prefs.getString(
                _keyForPrefs(prefs, _lastDiffSummaryKey, source: source),
              )
              : null,
      semesterCode: resolvedSemester,
      stateSemesterCode: stateSemesterCode,
      cookieSnapshot: await loadCookieSnapshot(source: source),
      rawScheduleJson: prefs.getString(
        _keyForPrefs(prefs, _lastScheduleJsonKey, source: source),
      ),
      semesterSyncRecord: semesterSyncRecord,
    );
  }

  Future<void> saveAutoSyncSettings(
    String frequency, {
    int? customIntervalMinutes,
  }) async {
    final prefs = await _prefs;
    await prefs.setString(_keyForPrefs(prefs, _frequencyKey), frequency);
    final customIntervalMinutesKey = _keyForPrefs(
      prefs,
      _customIntervalMinutesKey,
    );
    if (customIntervalMinutes != null) {
      await prefs.setInt(customIntervalMinutesKey, customIntervalMinutes);
    } else if (frequency != 'custom') {
      await prefs.remove(customIntervalMinutesKey);
    }
  }

  Future<void> applyAutoSyncStatusPatch(
    AutoSyncStatusPatch patch, {
    ScheduleSource? source,
  }) async {
    if (!patch.hasAnyChange) return;
    final prefs = await _reloadedPrefs();
    source ??= _readActiveScheduleSource(prefs);
    final lastStateKey = _keyForPrefs(prefs, _lastStateKey, source: source);
    final lastMessageKey = _keyForPrefs(prefs, _lastMessageKey, source: source);
    final lastSourceKey = _keyForPrefs(prefs, _lastSourceKey, source: source);
    final lastDiffSummaryKey = _keyForPrefs(
      prefs,
      _lastDiffSummaryKey,
      source: source,
    );
    final lastErrorKey = _keyForPrefs(prefs, _lastErrorKey, source: source);
    final lastFetchTimeKey = _keyForPrefs(
      prefs,
      _lastFetchTimeKey,
      source: source,
    );
    final lastAttemptTimeKey = _keyForPrefs(
      prefs,
      _lastAttemptTimeKey,
      source: source,
    );
    final lastStateSemesterCodeKey = _keyForPrefs(
      prefs,
      _lastStateSemesterCodeKey,
      source: source,
    );
    final nextSyncTimeKey = _keyForPrefs(
      prefs,
      _nextSyncTimeKey,
      source: source,
    );
    final cookieSnapshotKey = _keyForPrefs(
      prefs,
      _cookieSnapshotKey,
      source: source,
    );
    final resolvedSemester =
        patch.semesterCode?.trim().isNotEmpty == true
            ? patch.semesterCode!.trim()
            : _readActiveSemesterCode(prefs, source: source);

    await _writeOptionalString(prefs, lastStateKey, patch.state);
    await _writeOptionalString(prefs, lastMessageKey, patch.message);
    await _writeOptionalString(prefs, lastSourceKey, patch.source);

    await _writeOrClearString(
      prefs,
      lastDiffSummaryKey,
      value: patch.diffSummary,
      clear: patch.clearDiffSummary,
    );
    await _writeOrClearString(
      prefs,
      lastErrorKey,
      value: patch.error,
      clear: patch.clearError,
    );

    if (patch.lastFetchTime != null) {
      await prefs.setString(
        lastFetchTimeKey,
        patch.lastFetchTime!.toIso8601String(),
      );
    }

    final changesSemesterStatus =
        patch.semesterCode != null ||
        patch.state != null ||
        patch.message != null ||
        patch.source != null ||
        patch.diffSummary != null ||
        patch.error != null ||
        patch.clearError ||
        patch.clearDiffSummary ||
        patch.lastFetchTime != null ||
        patch.lastAttemptTime != null;
    if (changesSemesterStatus) {
      if (resolvedSemester != null && resolvedSemester.isNotEmpty) {
        await prefs.setString(lastStateSemesterCodeKey, resolvedSemester);
      } else {
        await prefs.remove(lastStateSemesterCodeKey);
      }
    }

    if (patch.lastAttemptTime != null) {
      await prefs.setString(
        lastAttemptTimeKey,
        patch.lastAttemptTime!.toIso8601String(),
      );
    }

    await _writeOrClearString(
      prefs,
      nextSyncTimeKey,
      value: patch.nextSyncTime?.toIso8601String(),
      clear: patch.clearNextSyncTime,
    );

    if (patch.cookieSnapshot != null) {
      // #C3: persist the cookie under the source the patch was created for
      // (not whatever source is active at write time). Falls back to the
      // active source only when the patch did not specify one.
      await _persistCookieSnapshot(
        patch.cookieSnapshot!,
        overrideSource: patch.cookieSource ?? source,
      );
      await prefs.remove(cookieSnapshotKey);
    }
  }

  // Only an attempt that still owns the syncing marker can retire it. Do not
  // touch the source's next alarm or overwrite a newer sync/credential result.
  Future<void> discardStaleAutoSyncAttempt({
    required ScheduleSource source,
    required String semester,
    required DateTime startedAt,
  }) async {
    final prefs = await _reloadedPrefs();
    String key(String name) => _sourceScopedKey(name, source);
    if (prefs.getString(key(_lastStateKey)) != 'syncing' ||
        prefs.getString(key(_lastStateSemesterCodeKey)) != semester ||
        prefs.getString(key(_lastAttemptTimeKey)) !=
            startedAt.toIso8601String()) {
      return;
    }
    await prefs.setString(key(_lastStateKey), 'idle');
    await prefs.setString(key(_lastMessageKey), '同步条件已变化，已丢弃旧结果');
  }

  /// Backwards-compatible wrapper retained for legacy callers and tests that
  /// still invoke the wide-keyword API. New code should construct an
  /// [AutoSyncStatusPatch] and call [applyAutoSyncStatusPatch] directly.
  Future<void> saveAutoSyncRecord({
    String? state,
    String? message,
    String? source,
    String? diffSummary,
    String? error,
    String? semesterCode,
    bool clearError = false,
    bool clearDiffSummary = false,
    DateTime? lastFetchTime,
    DateTime? lastAttemptTime,
    DateTime? nextSyncTime,
    bool clearNextSyncTime = false,
    String? cookieSnapshot,
    ScheduleSource? cookieSource,
  }) {
    return applyAutoSyncStatusPatch(
      AutoSyncStatusPatch(
        state: state,
        message: message,
        source: source,
        diffSummary: diffSummary,
        error: error,
        semesterCode: semesterCode,
        cookieSnapshot: cookieSnapshot,
        cookieSource: cookieSource,
        lastFetchTime: lastFetchTime,
        lastAttemptTime: lastAttemptTime,
        nextSyncTime: nextSyncTime,
        clearError: clearError,
        clearDiffSummary: clearDiffSummary,
        clearNextSyncTime: clearNextSyncTime,
      ),
    );
  }

  Future<void> _writeOptionalString(
    SharedPreferences prefs,
    String key,
    String? value,
  ) async {
    if (value == null) return;
    await prefs.setString(key, value);
  }

  Future<void> _writeOrClearString(
    SharedPreferences prefs,
    String key, {
    required String? value,
    required bool clear,
  }) async {
    if (value != null) {
      await prefs.setString(key, value);
    } else if (clear) {
      await prefs.remove(key);
    }
  }

  Future<void> saveLastFetchTime(DateTime time) async {
    final prefs = await _prefs;
    await prefs.setString(
      _keyForPrefs(prefs, _lastFetchTimeKey),
      time.toIso8601String(),
    );
  }

  Future<void> saveCookieSnapshot(
    String cookie, {
    ScheduleSource? source,
  }) async {
    final prefs = await _reloadedPrefs();
    source ??= _readActiveScheduleSource(prefs);
    await _cookieSnapshotStore.persist(cookie, source: source);
    await prefs.remove(_sourceScopedKey(_cookieSnapshotKey, source));
  }

  static const _authGenerationKey = 'auth_generation';

  Future<int> loadAuthGeneration(ScheduleSource source) async {
    final prefs = await _reloadedPrefs();
    return prefs.getInt(_sourceScopedKey(_authGenerationKey, source)) ?? 0;
  }

  Future<void> bumpAuthGeneration(ScheduleSource source) async {
    final prefs = await _reloadedPrefs();
    final key = _sourceScopedKey(_authGenerationKey, source);
    // A monotonic timestamp avoids lost increments if Flutter and the native
    // receiver invalidate around the same time.
    final previous = prefs.getInt(key) ?? 0;
    final now = DateTime.now().microsecondsSinceEpoch;
    await prefs.setInt(key, now > previous ? now : previous + 1);
  }

  Future<bool> loadSyncInvalidationFlag({ScheduleSource? source}) async {
    final prefs = await _reloadedPrefs();
    return prefs.getBool(
          _keyForPrefs(prefs, _syncInvalidationFlagKey, source: source),
        ) ??
        false;
  }

  Future<void> setSyncInvalidationFlag(
    bool value, {
    ScheduleSource? source,
  }) async {
    final prefs = await _reloadedPrefs();
    final key = _keyForPrefs(prefs, _syncInvalidationFlagKey, source: source);
    if (value) {
      await prefs.setBool(key, true);
    } else {
      await prefs.remove(key);
    }
  }

  Future<void> clearSyncInvalidationFlag({ScheduleSource? source}) =>
      setSyncInvalidationFlag(false, source: source);

  Future<bool> loadSyncWritingLock() async {
    final prefs = await _reloadedPrefs();
    return prefs.getBool(_keyForPrefs(prefs, _syncWritingLockKey)) ?? false;
  }

  Future<void> setSyncWritingLock(bool value) async {
    final prefs = await _prefs;
    final syncWritingLockKey = _keyForPrefs(prefs, _syncWritingLockKey);
    if (value) {
      await prefs.setBool(syncWritingLockKey, true);
      return;
    }
    await prefs.remove(syncWritingLockKey);
  }

  Future<String?> loadCookieSnapshot({ScheduleSource? source}) async {
    final prefs = await _reloadedPrefs();
    source ??= _readActiveScheduleSource(prefs);
    if (prefs.getBool(_sourceScopedKey(_syncInvalidationFlagKey, source)) ==
        true) {
      return null;
    }
    return _cookieSnapshotStore.load(source: source);
  }

  Future<void> clearCookieSnapshot({
    bool strict = false,
    ScheduleSource? source,
  }) async {
    final prefs = await _reloadedPrefs();
    await _cookieSnapshotStore.clear(
      strict: strict,
      source: source ?? _readActiveScheduleSource(prefs),
    );
  }

  Future<void> saveStudentId(String studentId) async {
    await _secureStorage.write(key: _studentIdKey, value: studentId);
  }

  Future<String?> loadStudentId() async {
    final secure = await _secureStorage.read(key: _studentIdKey);
    if (secure != null) return secure;
    // 迁移旧版明文存储
    final prefs = await _prefs;
    final plain = prefs.getString(_studentIdKey);
    if (plain != null) {
      await _secureStorage.write(key: _studentIdKey, value: plain);
      await prefs.remove(_studentIdKey);
    }
    return plain;
  }

  Future<StoredReminderRecord> loadReminderRecord() async {
    final prefs = await _prefs;
    await prefs.reload();
    return StoredReminderRecord(
      leadMinutes: prefs.getInt(_reminderLeadTimeKey) ?? 0,
      lastBuildTime: AppStorageCodec.readTime(
        prefs.getString(_reminderLastBuildTimeKey),
      ),
      horizonEnd: AppStorageCodec.readTime(
        prefs.getString(_reminderHorizonEndKey),
      ),
      scheduledCount: prefs.getInt(_reminderScheduledCountKey) ?? 0,
      exactAlarmEnabled: prefs.getBool(_reminderExactAlarmEnabledKey) ?? false,
    );
  }

  Future<void> saveReminderLeadMinutes(int leadMinutes) async {
    final prefs = await _prefs;
    await prefs.setInt(_reminderLeadTimeKey, leadMinutes);
  }

  Future<void> saveReminderRecord({
    int? scheduledCount,
    DateTime? lastBuildTime,
    bool clearLastBuildTime = false,
    DateTime? horizonEnd,
    bool? exactAlarmEnabled,
    bool clearHorizonEnd = false,
  }) async {
    final prefs = await _prefs;
    if (scheduledCount != null) {
      await prefs.setInt(_reminderScheduledCountKey, scheduledCount);
    }
    if (lastBuildTime != null) {
      await prefs.setString(
        _reminderLastBuildTimeKey,
        lastBuildTime.toIso8601String(),
      );
    } else if (clearLastBuildTime) {
      await prefs.remove(_reminderLastBuildTimeKey);
    }
    if (horizonEnd != null) {
      await prefs.setString(
        _reminderHorizonEndKey,
        horizonEnd.toIso8601String(),
      );
    } else if (clearHorizonEnd) {
      await prefs.remove(_reminderHorizonEndKey);
    }
    if (exactAlarmEnabled != null) {
      await prefs.setBool(_reminderExactAlarmEnabledKey, exactAlarmEnabled);
    }
  }

  Future<SharedPreferences> _reloadedPrefs() async {
    final prefs = await _prefs;
    if (_isAndroid) await prefs.reload();
    return prefs;
  }

  String? _readSemesterCode(SharedPreferences prefs, {ScheduleSource? source}) {
    return prefs.getString(_keyForPrefs(prefs, _semesterKey, source: source)) ??
        prefs.getString(
          _keyForPrefs(prefs, _legacySemesterKey, source: source),
        );
  }

  String? _readActiveSemesterCode(
    SharedPreferences prefs, {
    ScheduleSource? source,
  }) {
    return prefs.getString(
          _keyForPrefs(prefs, _activeSemesterKey, source: source),
        ) ??
        _readSemesterCode(prefs, source: source);
  }

  Future<void> _applyActiveSemesterSnapshot(
    SharedPreferences prefs, {
    String? semesterCode,
    Map<String, dynamic>? entry,
  }) async {
    final activeSemesterKey = _keyForPrefs(prefs, _activeSemesterKey);
    final semesterKey = _keyForPrefs(prefs, _semesterKey);
    final legacySemesterKey = _keyForPrefs(prefs, _legacySemesterKey);
    final lastScheduleJsonKey = _keyForPrefs(prefs, _lastScheduleJsonKey);
    final coursesKey = _keyForPrefs(prefs, _coursesKey);
    if (semesterCode == null || semesterCode.isEmpty) {
      await prefs.remove(activeSemesterKey);
      await prefs.remove(semesterKey);
      await prefs.remove(legacySemesterKey);
      await prefs.remove(lastScheduleJsonKey);
      await prefs.remove(coursesKey);
      return;
    }

    await prefs.setString(activeSemesterKey, semesterCode);
    await prefs.setString(semesterKey, semesterCode);
    await prefs.setString(legacySemesterKey, semesterCode);

    final rawScheduleJson = entry?['rawScheduleJson'] as String?;
    if (rawScheduleJson != null && rawScheduleJson.isNotEmpty) {
      await prefs.setString(lastScheduleJsonKey, rawScheduleJson);
    } else {
      await prefs.remove(lastScheduleJsonKey);
    }

    final mirroredCourses = AppStorageCodec.encodeMirroredCourses(entry);
    if (mirroredCourses != null) {
      await prefs.setStringList(coursesKey, mirroredCourses);
    } else {
      await prefs.remove(coursesKey);
    }
  }

  Future<Map<String, dynamic>> _loadScheduleArchiveMapFromPrefs(
    SharedPreferences prefs, {
    ScheduleSource? source,
  }) async {
    return AppStorageCodec.decodeScheduleArchiveMap(
      prefs.getString(_keyForPrefs(prefs, _scheduleArchiveKey, source: source)),
    );
  }

  SemesterSyncRecord? _readSemesterSyncRecord(
    SharedPreferences prefs,
    String? semesterCode, {
    ScheduleSource? source,
  }) {
    if (semesterCode == null || semesterCode.trim().isEmpty) return null;
    final records = AppStorageCodec.decodeSemesterSyncRecordMap(
      prefs.getString(
        _keyForPrefs(prefs, _semesterSyncRecordsKey, source: source),
      ),
    );
    if (records.isNotEmpty) return records[semesterCode];

    // Legacy metadata has a single timestamp. Never assign it to another
    // archive or persist anything on a read path.
    final attributedSemester = prefs.getString(
      _keyForPrefs(prefs, _lastStateSemesterCodeKey, source: source),
    );
    final archive = AppStorageCodec.decodeScheduleArchiveMap(
      prefs.getString(_keyForPrefs(prefs, _scheduleArchiveKey, source: source)),
    );
    if (attributedSemester != null) {
      if (attributedSemester != semesterCode ||
          prefs.getString(_keyForPrefs(prefs, _lastStateKey, source: source)) !=
              'success') {
        return null;
      }
    } else if (archive.isNotEmpty ||
        _readActiveSemesterCode(prefs, source: source) != semesterCode) {
      return null;
    }
    final storedSemester = AppStorageCodec.readSemesterArchive(
      archive,
      semesterCode,
    );
    final count =
        storedSemester?.courses.length ??
        (_readActiveSemesterCode(prefs, source: source) == semesterCode
            ? AppStorageCodec.decodeGlobalCourseMirror(
              prefs.getStringList(
                _keyForPrefs(prefs, _coursesKey, source: source),
              ),
            ).length
            : 0);
    if (count == 0) return null;
    final timestamp = AppStorageCodec.readTime(
      prefs.getString(_keyForPrefs(prefs, _lastFetchTimeKey, source: source)),
    );
    return timestamp == null
        ? null
        : SemesterSyncRecord(count: count, lastSyncTime: timestamp);
  }

  Future<bool> _migrateHasSyncedAtLeastOneSemester(
    SharedPreferences prefs,
  ) async {
    final hasSyncedKey = _keyForPrefs(prefs, _hasSyncedAtLeastOneSemesterKey);
    final hasSemesterArchives =
        AppStorageCodec.decodeScheduleArchiveMap(
          prefs.getString(_keyForPrefs(prefs, _scheduleArchiveKey)),
        ).isNotEmpty;
    final hasSyncRecords =
        AppStorageCodec.decodeSemesterSyncRecordMap(
          prefs.getString(_keyForPrefs(prefs, _semesterSyncRecordsKey)),
        ).isNotEmpty;
    final hasSuccessfulFetch =
        AppStorageCodec.readTime(
          prefs.getString(_keyForPrefs(prefs, _lastFetchTimeKey)),
        ) !=
        null;
    final hasSuccessfulState =
        prefs.getString(_keyForPrefs(prefs, _lastStateKey)) == 'success';

    final migrated =
        hasSemesterArchives ||
        hasSyncRecords ||
        hasSuccessfulFetch ||
        hasSuccessfulState;
    await prefs.setBool(hasSyncedKey, migrated);
    return migrated;
  }

  Future<void> _persistCookieSnapshot(
    String cookie, {
    ScheduleSource? overrideSource,
  }) async {
    final prefs = await _prefs;
    final source = overrideSource ?? _readActiveScheduleSource(prefs);
    await _cookieSnapshotStore.persist(cookie, source: source);
  }
}
