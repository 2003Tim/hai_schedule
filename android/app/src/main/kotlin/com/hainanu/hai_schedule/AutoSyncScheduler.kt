package com.hainanu.hai_schedule

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.util.Log
import android.webkit.CookieManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import javax.net.ssl.HttpsURLConnection
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.regex.Pattern
import kotlin.concurrent.thread

private class InvalidCredentialsException(
    message: String = AutoSyncScheduler.invalidCredentialsMessage,
) : IllegalStateException(message)

private data class SyncExecutionResult(
    val succeeded: Boolean,
    val shouldReschedule: Boolean = true,
)

class AutoSyncScheduler : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (isInvalidated(context)) {
            cancel(context, clearNextSyncTime = true)
            return
        }
        logd("收到广播: ${intent.action}")
        when (intent.action) {
            ACTION_RUN -> {
                val pendingResult = goAsync()
                thread(name = "hai-schedule-auto-sync") {
                    var executionResult = SyncExecutionResult(succeeded = false)
                    try {
                        executionResult = performSync(context)
                    } catch (t: Throwable) {
                        Log.e(TAG, "后台自动同步异常", t)
                        writeState(
                            context,
                            state = "failed",
                            message = "后台自动同步异常: ${t.message ?: "未知错误"}",
                            error = "${t::class.java.simpleName}: ${t.message ?: "未知错误"}",
                        )
                    } finally {
                        if (executionResult.shouldReschedule) {
                            schedule(
                                context,
                                afterSuccessfulSync = executionResult.succeeded,
                            )
                        } else {
                            cancel(context)
                            synchronized(PREFS_WRITE_LOCK) {
                                val prefs = flutterPrefs(context)
                                val source = activeSource(prefs)
                                prefs.edit()
                                    .remove(flutterKey(KEY_NEXT_SYNC, source))
                                    .commit()
                            }
                        }
                        pendingResult.finish()
                    }
                }
            }
        }
    }

    companion object {
        private const val TAG = "HaiAutoSync"
        private const val ACTION_RUN = "com.hainanu.hai_schedule.AUTO_SYNC_RUN"
        private const val CHANNEL_ID = "hai_schedule_auto_sync_status"
        private const val CHANNEL_NAME = "课表自动同步"
        private const val CHANNEL_DESCRIPTION = "后台自动同步结果通知"
        private const val RESULT_NOTIFICATION_ID = 9311
        private const val DEFAULT_LOGIN_EXPIRED_MESSAGE = "登录已失效，请点击下方“登录并刷新课表”重连"
        const val invalidCredentialsMessage = "登录失败：密码错误，请手动重新关联"
        private val PREFS_WRITE_LOCK = Any()

        @Suppress("NOTHING_TO_INLINE")
        private inline fun logd(msg: String) {
            if (Log.isLoggable(TAG, Log.DEBUG)) Log.d(TAG, msg)
        }
        private const val REQUEST_CODE = 9310

        private const val BASE_URL = "https://ehall.hainanu.edu.cn"
        private const val INDEX_URL = "https://ehall.hainanu.edu.cn/gsapp/sys/wdkbapp/*default/index.do"

        /**
         * Hosts the background re-login is allowed to POST credentials to.
         * Anything outside this list is rejected as a defence-in-depth measure
         * against malicious or MITM'd login pages that inject a different
         * <form action="..."> URL. (#S1)
         */
        private val ALLOWED_LOGIN_HOSTS: Set<String> = setOf(
            "ehall.hainanu.edu.cn",
            "authserver.hainanu.edu.cn",
        )

        /**
         * Returns true if [url]'s host is in [ALLOWED_LOGIN_HOSTS] (case
         * insensitive, port-stripped). Null/blank/unparseable input is
         * treated as not allowed.
         */
        private fun isAllowedLoginHost(url: String?): Boolean {
            if (url.isNullOrBlank()) return false
            return try {
                val host = java.net.URI(url).host?.lowercase(Locale.ROOT)
                host != null && host in ALLOWED_LOGIN_HOSTS
            } catch (_: Exception) {
                false
            }
        }
        private const val API_URL = "https://ehall.hainanu.edu.cn/gsapp/sys/wdkbapp/modules/xskcb/xsjxrwcx.do"
        private const val WEBVIEW_USER_AGENT = "Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36"

        private const val PREFS_FLUTTER = "FlutterSharedPreferences"
        private const val KEY_FREQUENCY = "auto_sync_frequency"
        private const val KEY_CUSTOM_INTERVAL_MINUTES = "auto_sync_custom_interval_minutes"
        private const val KEY_ACTIVE_SOURCE = "active_schedule_source"
        private const val KEY_LAST_FETCH = "last_fetch_time"
        private const val KEY_LAST_ATTEMPT = "last_auto_sync_attempt_time"
        private const val KEY_LAST_STATE = "last_auto_sync_state"
        private const val KEY_LAST_MESSAGE = "last_auto_sync_message"
        private const val KEY_LAST_ERROR = "last_auto_sync_error"
        private const val KEY_LAST_SOURCE = "last_auto_sync_source"
        private const val KEY_LAST_DIFF_SUMMARY = "last_auto_sync_diff_summary"
        private const val KEY_LAST_STATE_SEMESTER = "last_auto_sync_state_semester_code"
        private const val KEY_LAST_SCHEDULE_JSON = "last_schedule_json"
        private const val KEY_LAST_SEMESTER = "last_semester_code"
        private const val KEY_LEGACY_SEMESTER = "current_semester"
        private const val KEY_ACTIVE_SEMESTER = "active_semester_code"
        private const val KEY_SEMESTER_SYNC_RECORDS = "semester_sync_records"
        private const val KEY_NEXT_SYNC = "next_background_sync_time"
        private const val KEY_COOKIE_SNAPSHOT = "last_auto_sync_cookie"
        private const val KEY_COOKIE_SNAPSHOT_INVALIDATED = "last_auto_sync_cookie_invalidated"
        private const val KEY_AUTH_GENERATION = "auth_generation"
        private const val KEY_SYNC_INVALIDATION_FLAG = "sync_invalidation_flag"
        private const val KEY_SYNC_WRITING_LOCK = "sync_writing_lock"
        private const val KEY_SCHEDULE_ARCHIVE = "schedule_archive_by_semester"
        private const val KEY_SCHEDULE_OVERRIDES = "schedule_overrides"
        private const val KEY_SCHOOL_TIME_CONFIG = "school_time_config"
        private const val DEFAULT_TOTAL_WEEKS = 20
        private const val PAGE_SIZE = 100
        private const val MAX_PAGES = 20
        private const val DEFAULT_CUSTOM_INTERVAL_MINUTES = 12 * 60
        private const val MIN_CUSTOM_INTERVAL_MINUTES = 60
        private const val MAX_CUSTOM_INTERVAL_MINUTES = 30 * 24 * 60
        private const val SOURCE_UNDERGRADUATE = "undergraduate"
        private const val SOURCE_GRADUATE = "graduate"

        private fun normalizeSource(source: String?): String {
            return if (source == SOURCE_UNDERGRADUATE) SOURCE_UNDERGRADUATE else SOURCE_GRADUATE
        }

        private fun activeSource(prefs: SharedPreferences): String {
            return normalizeSource(prefs.getString(flutterKey(KEY_ACTIVE_SOURCE), SOURCE_GRADUATE))
        }

        private fun resolveSource(prefs: SharedPreferences, source: String?): String {
            return source?.let(::normalizeSource) ?: activeSource(prefs)
        }

        private fun sourceScopedKey(key: String, source: String): String {
            return if (source == SOURCE_UNDERGRADUATE) "undergraduate.$key" else key
        }

        private fun flutterKey(key: String, source: String): String {
            return "flutter.${sourceScopedKey(key, source)}"
        }

        fun configure(
            context: Context,
            enabled: Boolean,
            frequency: String,
            customIntervalMinutes: Int?,
            afterSuccessfulSync: Boolean,
            preserveExistingCustomSchedule: Boolean,
            source: String? = null,
        ): String? {
            val prefs = flutterPrefs(context)
            val resolvedSource = resolveSource(prefs, source)
            prefs.edit().putString(flutterKey(KEY_FREQUENCY, resolvedSource), frequency).apply()
            if (customIntervalMinutes != null) {
                prefs.edit()
                    .putLong(flutterKey(KEY_CUSTOM_INTERVAL_MINUTES, resolvedSource), customIntervalMinutes.toLong())
                    .apply()
            } else if (frequency != "custom") {
                prefs.edit().remove(flutterKey(KEY_CUSTOM_INTERVAL_MINUTES, resolvedSource)).apply()
            }

            if (resolvedSource == SOURCE_UNDERGRADUATE || !enabled || frequency == "manual") {
                cancel(context, clearNextSyncTime = true, source = resolvedSource)
                return null
            }

            if (isInvalidated(context, resolvedSource)) {
                cancel(context, clearNextSyncTime = true, source = resolvedSource)
                return null
            }

            return schedule(
                context = context,
                frequency = frequency,
                customIntervalMinutes = customIntervalMinutes,
                afterSuccessfulSync = afterSuccessfulSync,
                preserveExistingCustomSchedule = preserveExistingCustomSchedule,
                source = resolvedSource,
            )
        }

        fun schedule(
            context: Context,
            frequency: String? = null,
            customIntervalMinutes: Int? = null,
            afterSuccessfulSync: Boolean,
            preserveExistingCustomSchedule: Boolean = true,
            source: String? = null,
        ): String? {
            val prefs = flutterPrefs(context)
            val resolvedSource = resolveSource(prefs, source)
            if (resolvedSource == SOURCE_UNDERGRADUATE) {
                cancel(context, clearNextSyncTime = true, source = resolvedSource)
                return null
            }
            if (isInvalidated(context, resolvedSource)) {
                cancel(context, clearNextSyncTime = true, source = resolvedSource)
                return null
            }
            val resolvedFrequency = frequency
                ?: prefs.getString(flutterKey(KEY_FREQUENCY, resolvedSource), "daily")
                ?: "daily"
            val resolvedCustomIntervalMinutes = customIntervalMinutes
                ?: (prefs.all[flutterKey(KEY_CUSTOM_INTERVAL_MINUTES, resolvedSource)] as? Number)?.toInt()
                ?: DEFAULT_CUSTOM_INTERVAL_MINUTES

            if (resolvedFrequency == "manual") {
                cancel(context, clearNextSyncTime = true, source = resolvedSource)
                return null
            }

            val triggerAt = computeNextTriggerMillis(
                prefs = prefs,
                frequency = resolvedFrequency,
                customIntervalMinutes = resolvedCustomIntervalMinutes,
                afterSuccessfulSync = afterSuccessfulSync,
                preserveExistingCustomSchedule = preserveExistingCustomSchedule,
                source = resolvedSource,
            )
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val pendingIntent = createPendingIntent(context)
            alarmManager.cancel(pendingIntent)

            AlarmSchedulerCompat.schedule(
                context = context,
                alarmManager = alarmManager,
                type = AlarmManager.RTC_WAKEUP,
                triggerAtMillis = triggerAt,
                pendingIntent = pendingIntent,
                logTag = TAG,
            )

            val nextIso = toIsoString(triggerAt)
            prefs.edit().putString(flutterKey(KEY_NEXT_SYNC, resolvedSource), nextIso).apply()
            logd("后台同步已调度: $resolvedFrequency at $nextIso")
            return nextIso
        }

        fun cancel(context: Context, clearNextSyncTime: Boolean = false, source: String? = null) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            alarmManager.cancel(createPendingIntent(context))
            if (clearNextSyncTime) {
                synchronized(PREFS_WRITE_LOCK) {
                    val prefs = flutterPrefs(context)
                    val resolvedSource = resolveSource(prefs, source)
                    prefs.edit()
                        .remove(flutterKey(KEY_NEXT_SYNC, resolvedSource))
                        .commit()
                }
            }
        }

        private data class SyncTarget(val source: String, val semester: String?, val authGeneration: Long)

        fun commitIfAuthGenerationMatches(context: Context, source: String?, expectedGeneration: Long?, write: () -> Unit): Boolean =
            synchronized(PREFS_WRITE_LOCK) {
                if (expectedGeneration != null &&
                    authGeneration(flutterPrefs(context), normalizeSource(source)) != expectedGeneration) {
                    return@synchronized false
                }
                write()
                true
            }

        private fun authGeneration(prefs: SharedPreferences, source: String): Long =
            (prefs.all[flutterKey(KEY_AUTH_GENERATION, source)] as? Number)?.toLong() ?: 0L

        private fun activeSemester(prefs: SharedPreferences, source: String): String? =
            prefs.getString(flutterKey(KEY_ACTIVE_SEMESTER, source), null)
                ?: prefs.getString(flutterKey(KEY_LAST_SEMESTER, source), null)
                ?: prefs.getString(flutterKey(KEY_LEGACY_SEMESTER, source), null)

        private fun isCurrent(context: Context, prefs: SharedPreferences, target: SyncTarget): Boolean =
            activeSource(prefs) == target.source &&
                activeSemester(prefs, target.source) == target.semester &&
                authGeneration(prefs, target.source) == target.authGeneration &&
                !isInvalidated(context, target.source)

        private fun performSync(
            context: Context,
            retryDepth: Int = 0,
            previousTarget: SyncTarget? = null,
        ): SyncExecutionResult {
            logd("开始执行后台同步")
            val prefs = flutterPrefs(context)
            val currentSource = activeSource(prefs)
            val currentSemester = activeSemester(prefs, currentSource)
            val target = previousTarget ?: SyncTarget(currentSource, currentSemester, authGeneration(prefs, currentSource))
            val source = target.source
            val semester = target.semester
            if (!isCurrent(context, prefs, target)) return SyncExecutionResult(false, false)
            if (source == SOURCE_UNDERGRADUATE) {
                logd("后台同步终止: 本科课表使用前台登录抓取链路")
                writeState(
                    context = context,
                    state = "login_required",
                    message = "本科课表请打开应用前台登录刷新",
                    error = null,
                    semester = semester,
                    source = source,
                )
                return SyncExecutionResult(
                    succeeded = false,
                    shouldReschedule = false,
                )
            }
            if (isInvalidated(context, source)) {
                logd("后台同步终止: 执行阶段命中凭据失效标记")
                return SyncExecutionResult(
                    succeeded = false,
                    shouldReschedule = false,
                )
            }
            logd("当前目标学期: ${semester ?: "<empty>"}")

            synchronized(PREFS_WRITE_LOCK) {
                prefs.edit()
                    .putString(flutterKey(KEY_LAST_ATTEMPT, source), toIsoString(System.currentTimeMillis()))
                    .putString(flutterKey(KEY_LAST_STATE, source), "syncing")
                    .putString(flutterKey(KEY_LAST_SOURCE, source), "background")
                    .putString(flutterKey(KEY_LAST_MESSAGE, source), "后台正在同步课表...")
                    .putString(flutterKey(KEY_LAST_STATE_SEMESTER, source), semester)
                    .commit()
            }

            if (semester.isNullOrBlank()) {
                logd("后台同步终止: 缺少学期信息")
                writeState(
                    context,
                    state = "login_required",
                    message = "缺少学期信息，请先手动登录抓取一次",
                    error = null,
                    semester = semester,
                    source = source,
                )
                return SyncExecutionResult(succeeded = false)
            }

            val cookie = try {
                val liveCookie = readMergedLiveCookie()
                if (!liveCookie.isNullOrBlank()) {
                    if (!isCurrent(context, prefs, target)) return SyncExecutionResult(false, false)
                    persistCookieSnapshot(context, prefs, liveCookie, source, target)
                    liveCookie
                } else {
                    loadStoredCookieSnapshot(context, prefs, source)
                }
            } catch (t: Throwable) {
                loadStoredCookieSnapshot(context, prefs, source)
            }

            if (cookie.isNullOrBlank()) {
                logd("未读取到有效 cookie，尝试后台续登")
                val reloginCookie = try {
                    tryBackgroundRelogin(context, source)
                } catch (e: InvalidCredentialsException) {
                    if (isCurrent(context, prefs, target)) {
                        handleInvalidCredentials(context, prefs, semester, e.message, source)
                    }
                    return SyncExecutionResult(
                        succeeded = false,
                        shouldReschedule = false,
                    )
                }
                if (!reloginCookie.isNullOrBlank()) {
                    logd("后台续登成功，准备重试同步")
                    if (!isCurrent(context, prefs, target)) return SyncExecutionResult(false, false)
                    persistCookieSnapshot(context, prefs, reloginCookie, source, target)
                    if (retryDepth >= 1) {
                        logd("后台同步重试次数已达上限，终止重试")
                        writeState(
                            context,
                            state = "failed",
                            message = "后台同步重试次数过多，请手动刷新",
                            error = null,
                            semester = semester,
                            source = source,
                        )
                        return SyncExecutionResult(succeeded = false)
                    }
                    return performSync(context, retryDepth = retryDepth + 1, previousTarget = target)
                }
                if (!isCurrent(context, prefs, target)) return SyncExecutionResult(false, false)
                logd("后台续登失败，无法继续同步")
                clearPersistedCookieSnapshot(context, prefs, source)
                writeState(
                    context,
                    state = "login_required",
                    message = "后台未读取到有效登录态，请先登录并刷新课表一次",
                    error = null,
                    semester = semester,
                    source = source,
                )
                return SyncExecutionResult(succeeded = false)
            }

            val json = fetchSchedulePayload(cookie, semester)
            if (!isCurrent(context, prefs, target)) return SyncExecutionResult(false, false)
            val responseText = json.toString()
            val code = json.optString("code")
            logd("课表接口返回 code=$code")
            if (code != "0") {
                logd("现有登录态无效，尝试后台续登后重试")
                val reloginCookie = try {
                    tryBackgroundRelogin(context, source)
                } catch (e: InvalidCredentialsException) {
                    if (isCurrent(context, prefs, target)) {
                        handleInvalidCredentials(context, prefs, semester, e.message, source)
                    }
                    return SyncExecutionResult(
                        succeeded = false,
                        shouldReschedule = false,
                    )
                }
                if (!reloginCookie.isNullOrBlank()) {
                    logd("后台续登成功，正在重试课表接口")
                    if (!isCurrent(context, prefs, target)) return SyncExecutionResult(false, false)
                    persistCookieSnapshot(context, prefs, reloginCookie, source, target)
                    val retryJson = fetchSchedulePayload(reloginCookie, semester)
                    val retryText = retryJson.toString()
                    logd("重试课表接口返回 code=${retryJson.optString("code")}")
                    if (retryJson.optString("code") == "0") {
                        return SyncExecutionResult(
                            succeeded = persistSuccessfulSync(
                                context = context,
                                prefs = prefs,
                                semester = semester,
                                root = retryJson,
                                rawScheduleJson = retryText,
                                source = source,
                                target = target,
                            ),
                        )
                    }
                }
                if (!isCurrent(context, prefs, target)) return SyncExecutionResult(false, false)
                logd("后台同步失败: 登录态仍无效")
                clearPersistedCookieSnapshot(context, prefs, source)
                writeState(
                    context,
                    state = "login_required",
                    message = DEFAULT_LOGIN_EXPIRED_MESSAGE,
                    error = "code=$code",
                    semester = semester,
                    source = source,
                )
                return SyncExecutionResult(succeeded = false)
            }

            return SyncExecutionResult(
                succeeded = persistSuccessfulSync(
                    context = context,
                    prefs = prefs,
                    semester = semester,
                    root = json,
                    rawScheduleJson = responseText,
                    source = source,
                    target = target,
                ),
            )
        }

        private fun persistSuccessfulSync(
            context: Context,
            prefs: SharedPreferences,
            semester: String,
            root: JSONObject,
            rawScheduleJson: String,
            source: String,
            target: SyncTarget,
        ): Boolean {
            if (!isCurrent(context, prefs, target)) return false
            val courses = ScheduleNativeParser.parseValidBackgroundCourses(root)
            if (courses == null) {
                if (isCurrent(context, prefs, target)) {
                    writeState(context, state = "failed", message = "后台未收到有效的非空课表，已保留原课表",
                        error = "empty_or_invalid_schedule", semester = semester, source = source)
                }
                return false
            }
            val previousCourses = loadArchivedCourses(prefs, semester, source)
            val diffSummary = buildCourseDiffSummary(previousCourses, courses)
            val message = buildSuccessMessage(courses.size, diffSummary)
            val nowIso = toIsoString(System.currentTimeMillis())

            setSyncWritingLock(prefs, true, source)
            try {
                synchronized(PREFS_WRITE_LOCK) {
                    if (!isCurrent(context, prefs, target)) return false
                    prefs.edit()
                        .putString(flutterKey(KEY_LAST_FETCH, source), nowIso)
                        .putString(flutterKey(KEY_LAST_STATE, source), "success")
                        .putString(flutterKey(KEY_LAST_SOURCE, source), "background")
                        .putString(flutterKey(KEY_LAST_MESSAGE, source), message)
                        .putString(flutterKey(KEY_LAST_DIFF_SUMMARY, source), diffSummary)
                        .putString(flutterKey(KEY_LAST_STATE_SEMESTER, source), semester)
                        .remove(flutterKey(KEY_LAST_ERROR, source))
                        .commit()

                persistSemesterSyncRecord(
                    prefs = prefs,
                    semester = semester,
                    count = courses.size,
                    lastSyncTimeIso = nowIso,
                    source = source,
                )
                persistScheduleArchive(context, semester, rawScheduleJson, courses, source)
                }
            } finally {
                setSyncWritingLock(prefs, false, source)
            }
            if (activeSource(prefs) == source &&
                activeSemester(prefs, source) == semester &&
                isCurrent(context, prefs, target)) {
            saveProjectionPayload(context, semester, courses, source)
            ClassReminderScheduler.rebuildFromStoredProjection(context)
            ClassSilenceScheduler.rebuildFromStoredProjection(context)
            TodayScheduleWidgetProvider.refreshAll(context)
            WidgetRefreshScheduler.start(context)
            }
            notifyBackgroundSyncResult(
                context = context,
                title = "自动同步成功",
                body = message,
                highPriority = false,
            )
            return true
        }

        private fun writeState(
            context: Context,
            state: String,
            message: String,
            error: String?,
            semester: String? = null,
            source: String? = null,
        ) {
            val prefs = flutterPrefs(context)
            val resolvedSource = resolveSource(prefs, source)
            val editor = prefs.edit()
                .putString(flutterKey(KEY_LAST_STATE, resolvedSource), state)
                .putString(flutterKey(KEY_LAST_SOURCE, resolvedSource), "background")
                .putString(flutterKey(KEY_LAST_MESSAGE, resolvedSource), message)

            if (!semester.isNullOrBlank()) {
                editor.putString(flutterKey(KEY_LAST_STATE_SEMESTER, resolvedSource), semester)
            } else {
                editor.remove(flutterKey(KEY_LAST_STATE_SEMESTER, resolvedSource))
            }

            if (state != "success") {
                editor.remove(flutterKey(KEY_LAST_DIFF_SUMMARY, resolvedSource))
            }
            if (error.isNullOrBlank()) {
                editor.remove(flutterKey(KEY_LAST_ERROR, resolvedSource))
            } else {
                editor.putString(flutterKey(KEY_LAST_ERROR, resolvedSource), error)
            }
            synchronized(PREFS_WRITE_LOCK) {
                editor.commit()
            }

            if (state == "login_required") {
                notifyBackgroundSyncResult(
                    context = context,
                    title = when {
                        error == "invalid_credentials" ||
                            message == invalidCredentialsMessage -> "登录失败：密码错误"
                        message == DEFAULT_LOGIN_EXPIRED_MESSAGE -> "登录失效，请手动处理"
                        else -> "自动同步需要处理"
                    },
                    body = message,
                    highPriority = true,
                )
            }
        }

        private fun persistCookieSnapshot(
            context: Context,
            prefs: SharedPreferences,
            cookie: String,
            source: String,
            target: SyncTarget,
        ) {
            synchronized(PREFS_WRITE_LOCK) {
                if (!isCurrent(context, prefs, target)) return
                NativeCredentialStore.saveCookieSnapshot(context, cookie, source)
                prefs.edit()
                    .remove(flutterKey(KEY_COOKIE_SNAPSHOT, source))
                    .remove(flutterKey(KEY_COOKIE_SNAPSHOT_INVALIDATED, source))
                    .commit()
            }
        }

        private fun clearPersistedCookieSnapshot(
            context: Context,
            prefs: SharedPreferences,
            source: String,
        ) {
            NativeCredentialStore.clearCookieSnapshot(context, source)
            synchronized(PREFS_WRITE_LOCK) {
                prefs.edit()
                    .remove(flutterKey(KEY_COOKIE_SNAPSHOT, source))
                    .putBoolean(flutterKey(KEY_COOKIE_SNAPSHOT_INVALIDATED, source), true)
                    .commit()
            }
        }

        private fun setSyncWritingLock(
            prefs: SharedPreferences,
            writing: Boolean,
            source: String,
        ) {
            synchronized(PREFS_WRITE_LOCK) {
                val editor = prefs.edit()
                if (writing) {
                    editor.putBoolean(flutterKey(KEY_SYNC_WRITING_LOCK, source), true)
                } else {
                    editor.remove(flutterKey(KEY_SYNC_WRITING_LOCK, source))
                }
                editor.commit()
            }
        }

        fun isInvalidated(context: Context, source: String? = null): Boolean {
            val prefs = flutterPrefs(context)
            val resolvedSource = resolveSource(prefs, source)
            return prefs.getBoolean(
                flutterKey(KEY_SYNC_INVALIDATION_FLAG, resolvedSource),
                false,
            )
        }

        private fun loadStoredCookieSnapshot(
            context: Context,
            prefs: SharedPreferences,
            source: String,
        ): String? {
            val secure = NativeCredentialStore.loadCookieSnapshot(context, source)
            if (!secure.isNullOrBlank()) {
                synchronized(PREFS_WRITE_LOCK) {
                    prefs.edit().remove(flutterKey(KEY_COOKIE_SNAPSHOT, source)).commit()
                }
                return secure
            }

            val legacy = prefs.getString(flutterKey(KEY_COOKIE_SNAPSHOT, source), null)
            if (!legacy.isNullOrBlank()) {
                NativeCredentialStore.saveCookieSnapshot(context, legacy, source)
                synchronized(PREFS_WRITE_LOCK) {
                    prefs.edit().remove(flutterKey(KEY_COOKIE_SNAPSHOT, source)).commit()
                }
                return legacy
            }
            return null
        }

        private fun readMergedLiveCookie(): String? {
            val manager = CookieManager.getInstance()
            manager.setAcceptCookie(true)
            manager.flush()

            val merged = mergeCookieStrings(
                listOfNotNull(
                    manager.getCookie(API_URL),
                    manager.getCookie(INDEX_URL),
                    manager.getCookie(BASE_URL),
                ),
            )
            return merged.ifBlank { null }
        }

        private fun tryBackgroundRelogin(context: Context, source: String): String? {
            val credential = NativeCredentialStore.load(context, source) ?: return null
            return try {
                logd("读取到已保存凭据，开始后台续登")
                val cookieJar = linkedMapOf<String, String>()
                val loginPage = openRequest(
                    url = INDEX_URL,
                    cookieJar = cookieJar,
                    followRedirects = true,
                )
                logd("后台续登已获取登录页: ${loginPage.url}")
                val form = parseLoginForm(loginPage.url, loginPage.body) ?: return null
                logd("后台续登已解析登录表单: ${form.actionUrl}")

                // Defence-in-depth: only POST credentials to allow-listed
                // hosts. A MITM'd or rogue portal page may inject an arbitrary
                // <form action="...">; the background re-login refuses to
                // submit to any host that is not part of the university
                // authserver surface. (#S1)
                if (!isAllowedLoginHost(form.actionUrl)) {
                    logd("后台续登拒绝:表单 action host 不在白名单内: ${form.actionUrl}")
                    return null
                }

                val fields = LinkedHashMap(form.hiddenFields)
                fields["username"] = credential.first
                fields["password"] = credential.second
                fields["passwordText"] = credential.second
                fields["rememberMe"] = "true"
                if (!fields.containsKey("_eventId")) {
                    fields["_eventId"] = "submit"
                }
                if (!fields.containsKey("cllt")) {
                    fields["cllt"] = "userNameLogin"
                }
                if (!fields.containsKey("dllt")) {
                    fields["dllt"] = "generalLogin"
                }
                if (!fields.containsKey("lt")) {
                    fields["lt"] = ""
                }

                val submitPage = openRequest(
                    url = form.actionUrl,
                    method = "POST",
                    body = fields.entries.joinToString("&") { (key, value) ->
                        "${urlEncode(key)}=${urlEncode(value)}"
                    },
                    referer = loginPage.url,
                    cookieJar = cookieJar,
                    followRedirects = true,
                )
                if (containsInvalidCredentialError(submitPage.body)) {
                    throw InvalidCredentialsException()
                }

                val verifyPage = openRequest(
                    url = INDEX_URL,
                    referer = form.actionUrl,
                    cookieJar = cookieJar,
                    followRedirects = true,
                )
                val verifyUrl = verifyPage.url.lowercase(Locale.ROOT)
                if (containsInvalidCredentialError(verifyPage.body)) {
                    throw InvalidCredentialsException()
                }
                val loginStillRequired =
                    verifyUrl.contains("authserver") ||
                        verifyUrl.contains("login") ||
                        isMultiFactorChallenge(verifyPage.body)
                logd("后台续登校验页: ${verifyPage.url}")
                if (loginStillRequired) {
                    logd("后台续登校验失败，仍停留在登录页")
                    return null
                }

                val mergedCookie = mergeCookieStrings(
                    listOf(
                        cookieJar.entries.joinToString("; ") { (key, value) -> "$key=$value" },
                    ),
                ).ifBlank { null }
                logd("后台续登结束，cookie可用=${!mergedCookie.isNullOrBlank()}")
                mergedCookie
            } catch (t: Throwable) {
                if (t is InvalidCredentialsException) {
                    throw t
                }
                Log.e(TAG, "后台续登失败", t)
                null
            }
        }

        private data class LoginPage(
            val url: String,
            val body: String,
        )

        private data class ScheduleHttpResponse(
            val statusCode: Int,
            val body: String,
        )

        private data class LoginForm(
            val actionUrl: String,
            val hiddenFields: Map<String, String>,
        )

        private fun parseLoginForm(pageUrl: String, html: String): LoginForm? {
            val formRegex = Pattern.compile(
                "<form[^>]*action=[\"']([^\"']+)[\"'][^>]*>([\\s\\S]*?)</form>",
                Pattern.CASE_INSENSITIVE,
            )
            val matcher = formRegex.matcher(html)
            while (matcher.find()) {
                val action = matcher.group(1) ?: continue
                val formHtml = matcher.group(2) ?: continue
                val lower = formHtml.lowercase(Locale.ROOT)
                if (!lower.contains("username") && !lower.contains("password")) {
                    continue
                }

                val hiddenFields = linkedMapOf<String, String>()
                val inputRegex = Pattern.compile("<input[^>]*>", Pattern.CASE_INSENSITIVE)
                val inputMatcher = inputRegex.matcher(formHtml)
                while (inputMatcher.find()) {
                    val tag = inputMatcher.group() ?: continue
                    val name = findAttr(tag, "name") ?: continue
                    val type = findAttr(tag, "type")?.lowercase(Locale.ROOT) ?: ""
                    if (type == "hidden") {
                        hiddenFields[name] = findAttr(tag, "value") ?: ""
                    }
                }

                return LoginForm(
                    actionUrl = resolveUrl(pageUrl, action),
                    hiddenFields = hiddenFields,
                )
            }
            return null
        }

        private fun isMultiFactorChallenge(html: String): Boolean {
            val lower = html.lowercase(Locale.ROOT)
            return lower.contains("多因子认证") ||
                lower.contains("right-header-title") ||
                lower.contains("id=\"dynamiccode\"") ||
                lower.contains("name=\"dynamiccode\"") ||
                lower.contains("id=\"getdynamiccode\"") ||
                lower.contains("id=\"reauthsubmitbtn\"")
        }

        private fun containsInvalidCredentialError(html: String): Boolean {
            if (html.isBlank()) return false
            val lower = html.lowercase(Locale.ROOT)
            return lower.contains("用户名或密码错误") ||
                lower.contains("账号或密码错误") ||
                lower.contains("用户名密码错误") ||
                lower.contains("密码错误") ||
                lower.contains("bad credentials") ||
                lower.contains("invalid credentials")
        }

        private fun findAttr(tag: String, name: String): String? {
            val regex = Pattern.compile("$name\\s*=\\s*[\"']([^\"']*)[\"']", Pattern.CASE_INSENSITIVE)
            val matcher = regex.matcher(tag)
            return if (matcher.find()) matcher.group(1) else null
        }

        private fun resolveUrl(baseUrl: String, action: String): String {
            return URL(URL(baseUrl), action).toString()
        }

        private fun urlEncode(value: String): String {
            return java.net.URLEncoder.encode(value, "UTF-8")
        }

        private fun openRequest(
            url: String,
            method: String = "GET",
            body: String? = null,
            referer: String? = null,
            cookieJar: LinkedHashMap<String, String>,
            followRedirects: Boolean,
        ): LoginPage {
            var currentUrl = url
            var currentMethod = method
            var currentBody = body
            var currentReferer = referer
            repeat(8) {
                val connection = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                    instanceFollowRedirects = false
                    requestMethod = currentMethod
                    connectTimeout = 15000
                    readTimeout = 15000
                    doInput = true
                    doOutput = currentMethod == "POST"
                    setRequestProperty("User-Agent", WEBVIEW_USER_AGENT)
                    setRequestProperty("Accept-Language", "zh-CN,zh;q=0.9")
                    setRequestProperty("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
                    if (!currentReferer.isNullOrBlank()) {
                        setRequestProperty("Referer", currentReferer)
                    }
                    val cookieHeader = cookieJar.entries.joinToString("; ") { (key, value) -> "$key=$value" }
                    if (cookieHeader.isNotBlank()) {
                        setRequestProperty("Cookie", cookieHeader)
                    }
                    if (currentMethod == "POST") {
                        setRequestProperty("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
                    }
                }

                if (currentMethod == "POST" && currentBody != null) {
                    OutputStreamWriter(connection.outputStream, Charsets.UTF_8).use { writer ->
                        writer.write(currentBody)
                        writer.flush()
                    }
                }

                connection.headerFields["Set-Cookie"]?.forEach { raw ->
                    val firstPart = raw.substringBefore(';').trim()
                    val index = firstPart.indexOf('=')
                    if (index > 0) {
                        val key = firstPart.substring(0, index).trim()
                        val value = firstPart.substring(index + 1).trim()
                        if (key.isNotEmpty() && value.isNotEmpty()) {
                            cookieJar[key] = value
                        }
                    }
                }

                val code = connection.responseCode
                if (followRedirects && code in 300..399) {
                    val location = connection.getHeaderField("Location")
                    connection.disconnect()
                    if (!location.isNullOrBlank()) {
                        currentReferer = currentUrl
                        currentUrl = resolveUrl(currentUrl, location)
                        currentMethod = "GET"
                        currentBody = null
                        return@repeat
                    }
                }

                val stream = if (code in 200..399) connection.inputStream else connection.errorStream
                val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
                connection.disconnect()
                return LoginPage(currentUrl, text)
            }
            throw IllegalStateException("登录重定向次数过多")
        }

        private fun mergeCookieStrings(cookies: List<String>): String {
            val pairs = linkedMapOf<String, String>()
            cookies.forEach { raw ->
                raw.split(';').forEach { part ->
                    val segment = part.trim()
                    if (segment.isEmpty()) return@forEach
                    val index = segment.indexOf('=')
                    if (index <= 0) return@forEach
                    val key = segment.substring(0, index).trim()
                    val value = segment.substring(index + 1).trim()
                    if (key.isEmpty() || value.isEmpty()) return@forEach
                    pairs[key] = value
                }
            }
            return pairs.entries.joinToString("; ") { (key, value) -> "$key=$value" }
        }

        private fun fetchSchedulePayload(cookie: String, semester: String): JSONObject {
            var mergedRoot: JSONObject? = null
            for (pageNumber in 1..MAX_PAGES) {
                val response = postScheduleRequest(
                    cookie = cookie,
                    semester = semester,
                    pageNumber = pageNumber,
                    pageSize = PAGE_SIZE,
                )
                if (isLoginExpiredResponse(response.statusCode, response.body)) {
                    return JSONObject().apply {
                        put("code", "401")
                        put("message", "Not login!")
                    }
                }
                if (response.statusCode != 200) {
                    throw IllegalStateException("HTTP ${response.statusCode}")
                }

                val pageJson = try {
                    JSONObject(response.body)
                } catch (_: Throwable) {
                    throw IllegalStateException("课表接口返回非 JSON 响应")
                }
                val code = pageJson.optString("code")
                if (code != "0") {
                    if (pageNumber == 1) {
                        return pageJson
                    }
                    throw IllegalStateException("page=$pageNumber code=$code")
                }

                val pageRows = extractRows(pageJson)
                    ?: throw IllegalStateException("page=$pageNumber missing rows")
                if (mergedRoot == null) {
                    mergedRoot = JSONObject(pageJson.toString())
                } else {
                    appendRows(mergedRoot!!, pageRows)
                }

                if (pageNumber == MAX_PAGES && pageRows.length() >= PAGE_SIZE) {
                    throw IllegalStateException("page overflow")
                }
                if (pageRows.length() < PAGE_SIZE) {
                    break
                }
            }

            return mergedRoot ?: JSONObject().apply { put("code", "0") }
        }

        private fun postScheduleRequest(
            cookie: String,
            semester: String,
            pageNumber: Int,
            pageSize: Int,
        ): ScheduleHttpResponse {
            val requestUrl = "$API_URL?_=${System.currentTimeMillis()}"
            val connection = (URL(requestUrl).openConnection() as HttpsURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 15000
                readTimeout = 15000
                doInput = true
                doOutput = true
                setRequestProperty("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
                setRequestProperty("X-Requested-With", "XMLHttpRequest")
                setRequestProperty("Accept", "application/json, text/javascript, */*; q=0.01")
                setRequestProperty("Origin", BASE_URL)
                setRequestProperty("Referer", INDEX_URL)
                setRequestProperty("User-Agent", WEBVIEW_USER_AGENT)
                setRequestProperty("Accept-Language", "zh-CN,zh;q=0.9")
                setRequestProperty("Cookie", cookie)
            }

            val body = buildString {
                append("XNXQDM=")
                append(urlEncode(semester))
                append("&XH=")
                append(urlEncode(""))
                append("&pageNumber=")
                append(pageNumber)
                append("&pageSize=")
                append(pageSize)
            }
            OutputStreamWriter(connection.outputStream, Charsets.UTF_8).use { writer ->
                writer.write(body)
                writer.flush()
            }

            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
            connection.disconnect()

            return ScheduleHttpResponse(
                statusCode = code,
                body = text,
            )
        }

        private fun isLoginExpiredResponse(statusCode: Int, body: String): Boolean {
            if (statusCode == 401 || statusCode == 403) {
                return true
            }

            val lower = body.lowercase(Locale.ROOT)
            return lower.contains("not login!") || lower.contains("not login")
        }

        private fun notifyBackgroundSyncResult(
            context: Context,
            title: String,
            body: String,
            highPriority: Boolean,
        ) {
            if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return
            ensureNotificationChannel(context)

            val builder = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setAutoCancel(true)
                .setContentIntent(createLaunchIntent(context))
                .setPriority(
                    if (highPriority) {
                        NotificationCompat.PRIORITY_HIGH
                    } else {
                        NotificationCompat.PRIORITY_DEFAULT
                    },
                )

            try {
                NotificationManagerCompat.from(context).notify(
                    RESULT_NOTIFICATION_ID,
                    builder.build(),
                )
            } catch (error: SecurityException) {
                Log.w(TAG, "Notification permission denied while dispatching auto sync status", error)
            }
        }

        private fun createLaunchIntent(context: Context): PendingIntent? {
            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: return null
            launchIntent.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            return PendingIntent.getActivity(
                context,
                RESULT_NOTIFICATION_ID,
                launchIntent,
                pendingIntentFlags(),
            )
        }

        private fun ensureNotificationChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_ID) != null) return
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, CHANNEL_NAME, NotificationManager.IMPORTANCE_DEFAULT)
                    .apply {
                        description = CHANNEL_DESCRIPTION
                    },
            )
        }

        private fun pendingIntentFlags(): Int {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
        }

        private fun persistScheduleArchive(
            context: Context,
            semester: String,
            rawScheduleJson: String,
            courses: List<ParsedCourse>,
            source: String,
        ) {
            val prefs = flutterPrefs(context)
            synchronized(PREFS_WRITE_LOCK) {
                val archiveRaw = prefs.getString(flutterKey(KEY_SCHEDULE_ARCHIVE, source), null)
                val archive = try {
                    if (archiveRaw.isNullOrBlank()) JSONObject() else JSONObject(archiveRaw)
                } catch (_: Throwable) {
                    JSONObject()
                }

                val entry = archive.optJSONObject(semester) ?: JSONObject()
                if (entry.optString("semesterStart").isBlank()) {
                    entry.put("semesterStart", ScheduleProjectionSupport.semesterStartForCode(semester))
                }
                entry.put("rawScheduleJson", rawScheduleJson)
                entry.put(
                    "courses",
                    JSONArray().apply {
                        courses.forEach { put(it.toJson()) }
                    },
                )
                archive.put(semester, entry)

                prefs.edit()
                    .putString(flutterKey(KEY_SCHEDULE_ARCHIVE, source), archive.toString())
                    .commit()
            }
        }

        private fun persistSemesterSyncRecord(
            prefs: SharedPreferences,
            semester: String,
            count: Int,
            lastSyncTimeIso: String,
            source: String,
        ) {
            synchronized(PREFS_WRITE_LOCK) {
                val raw = prefs.getString(flutterKey(KEY_SEMESTER_SYNC_RECORDS, source), null)
                val records = try {
                    if (raw.isNullOrBlank()) JSONObject() else JSONObject(raw)
                } catch (_: Throwable) {
                    JSONObject()
                }
                val entry = records.optJSONObject(semester) ?: JSONObject()
                entry.put("count", count)
                entry.put("lastSyncTime", lastSyncTimeIso)
                records.put(semester, entry)
                prefs.edit()
                    .putString(flutterKey(KEY_SEMESTER_SYNC_RECORDS, source), records.toString())
                    .commit()
            }
        }

        private fun handleInvalidCredentials(
            context: Context,
            prefs: SharedPreferences,
            semester: String,
            message: String?,
            source: String,
        ) {
            Log.w(TAG, "后台续登检测到错误凭据，停止后续自动同步")
            synchronized(PREFS_WRITE_LOCK) {
                prefs.edit()
                    .putBoolean(flutterKey(KEY_SYNC_INVALIDATION_FLAG, source), true)
                    .putLong(flutterKey(KEY_AUTH_GENERATION, source), authGeneration(prefs, source) + 1L)
                    .remove(flutterKey(KEY_NEXT_SYNC, source)).commit()
                NativeCredentialStore.clear(context, source)
                clearPersistedCookieSnapshot(context, prefs, source)
            }
            cancel(context, source = source)
            writeState(
                context = context,
                state = "login_required",
                message = message?.ifBlank { invalidCredentialsMessage }
                    ?: invalidCredentialsMessage,
                error = "invalid_credentials",
                semester = semester,
                source = source,
            )
        }

        private fun persistScheduleArchive(
            context: Context,
            semester: String,
            rawScheduleJson: String,
            source: String,
        ) {
            val courses = try {
                parseCourses(JSONObject(rawScheduleJson))
            } catch (_: Throwable) {
                emptyList()
            }
            persistScheduleArchive(context, semester, rawScheduleJson, courses, source)
        }

        private fun saveProjectionPayload(
            context: Context,
            semester: String,
            courses: List<ParsedCourse>,
            source: String,
        ) {
            val prefs = flutterPrefs(context)
            val archiveStart = runCatching {
                JSONObject(prefs.getString(flutterKey(KEY_SCHEDULE_ARCHIVE, source), null).orEmpty())
                    .optJSONObject(semester)?.optString("semesterStart")
            }.getOrNull()?.takeIf { it.matches(Regex("\\d{4}-\\d{2}-\\d{2}")) }
            val payload = ScheduleProjectionSupport.createPayload(
                generatedAt = toIsoString(System.currentTimeMillis()),
                semesterStart = archiveStart ?: ScheduleProjectionSupport.semesterStartForCode(semester),
                totalWeeks = DEFAULT_TOTAL_WEEKS,
                classTimes = ScheduleProjectionSupport.loadClassTimes(
                    prefs.getString(flutterKey(KEY_SCHOOL_TIME_CONFIG, source), null),
                ),
                slots = buildProjectionSlots(courses),
                overrides = ScheduleProjectionSupport.parseOverrides(
                    prefs.getString(flutterKey(KEY_SCHEDULE_OVERRIDES, source), null),
                    semester,
                ),
            )
            ScheduleProjectionSupport.savePayload(context, payload)
        }

        private fun buildProjectionSlots(
            courses: List<ParsedCourse>,
        ): List<ScheduleProjectionSupport.ProjectionSlot> {
            return buildList {
                courses.forEach { course ->
                    course.slots.forEach { slot ->
                        add(
                            ScheduleProjectionSupport.ProjectionSlot(
                                courseId = slot.courseId,
                                courseName = slot.courseName,
                                teacher = slot.teacher.ifBlank { course.teacher },
                                location = slot.location,
                                weekday = slot.weekday,
                                startSection = slot.startSection,
                                endSection = slot.endSection,
                                activeWeeks = slot.activeWeeks,
                                color = slot.color,
                            ),
                        )
                    }
                }
            }
        }

        private fun parseCourses(root: JSONObject): List<ParsedCourse> {
            return ScheduleNativeParser.parseCourses(root)
        }

        private fun loadArchivedCourses(
            prefs: SharedPreferences,
            semester: String,
            source: String,
        ): List<ParsedCourse> {
            val archiveRaw = prefs.getString(flutterKey(KEY_SCHEDULE_ARCHIVE, source), null)
            val archive = try {
                if (archiveRaw.isNullOrBlank()) JSONObject() else JSONObject(archiveRaw)
            } catch (_: Throwable) {
                return emptyList()
            }
            val entry = archive.optJSONObject(semester) ?: return emptyList()
            val storedCourses = entry.optJSONArray("courses")
            if (storedCourses != null) {
                return parseArchivedCourseArray(storedCourses)
            }
            val rawScheduleJson = entry.optString("rawScheduleJson")
            if (rawScheduleJson.isBlank()) return emptyList()
            return try {
                parseCourses(JSONObject(rawScheduleJson))
            } catch (_: Throwable) {
                emptyList()
            }
        }

        private fun parseArchivedCourseArray(source: JSONArray): List<ParsedCourse> {
            return ScheduleNativeParser.parseArchivedCourses(source)
        }

        private fun buildCourseDiffSummary(
            previous: List<ParsedCourse>,
            current: List<ParsedCourse>,
        ): String {
            val previousMap = previous.associate { it.identity() to it.signature() }
            val currentMap = current.associate { it.identity() to it.signature() }
            val added = currentMap.keys.count { !previousMap.containsKey(it) }
            val removed = previousMap.keys.count { !currentMap.containsKey(it) }
            val changed = currentMap.keys.count {
                previousMap.containsKey(it) && previousMap[it] != currentMap[it]
            }

            if (added == 0 && removed == 0 && changed == 0) {
                return "课表无变化"
            }

            return buildList {
                if (added > 0) add("新增 $added 门")
                if (removed > 0) add("移除 $removed 门")
                if (changed > 0) add("调整 $changed 门")
            }.joinToString("，")
        }

        private fun buildSuccessMessage(courseCount: Int, diffSummary: String): String {
            return "已同步 $courseCount 门课程，$diffSummary"
        }

        private fun extractRows(root: JSONObject): JSONArray? {
            val datas = root.optJSONObject("datas") ?: return null
            val keys = datas.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                val child = datas.optJSONObject(key) ?: continue
                val rows = child.optJSONArray("rows")
                if (rows != null) {
                    return rows
                }
            }
            return null
        }

        private fun appendRows(targetRoot: JSONObject, additionalRows: JSONArray) {
            val targetRows = extractRows(targetRoot) ?: return
            for (i in 0 until additionalRows.length()) {
                val item = additionalRows.opt(i)
                if (item != null) {
                    targetRows.put(item)
                }
            }
        }

        private fun normalizeCustomIntervalMinutes(minutes: Int?): Int {
            val value = minutes ?: DEFAULT_CUSTOM_INTERVAL_MINUTES
            return value.coerceIn(MIN_CUSTOM_INTERVAL_MINUTES, MAX_CUSTOM_INTERVAL_MINUTES)
        }

        private fun computeNextTriggerMillis(
            prefs: SharedPreferences,
            frequency: String,
            customIntervalMinutes: Int?,
            afterSuccessfulSync: Boolean,
            preserveExistingCustomSchedule: Boolean,
            source: String,
        ): Long {
            val now = Calendar.getInstance()
            if (frequency == "custom") {
                val nowMillis = now.timeInMillis
                val intervalMillis =
                    normalizeCustomIntervalMinutes(customIntervalMinutes) * 60_000L
                if (!afterSuccessfulSync && preserveExistingCustomSchedule) {
                    val existingNextMillis = parseIsoString(
                        prefs.getString(flutterKey(KEY_NEXT_SYNC, source), null),
                    )
                    if (existingNextMillis != null && existingNextMillis > nowMillis) {
                        return existingNextMillis
                    }

                    val lastFetchMillis = parseIsoString(
                        prefs.getString(flutterKey(KEY_LAST_FETCH, source), null),
                    )
                    val lastAttemptMillis = parseIsoString(
                        prefs.getString(flutterKey(KEY_LAST_ATTEMPT, source), null),
                    )
                    val anchorMillis =
                        maxOf(lastFetchMillis ?: Long.MIN_VALUE, lastAttemptMillis ?: Long.MIN_VALUE)
                    if (anchorMillis != Long.MIN_VALUE) {
                        val anchoredTriggerMillis = anchorMillis + intervalMillis
                        if (anchoredTriggerMillis > nowMillis) {
                            return anchoredTriggerMillis
                        }
                    }
                }
                return nowMillis + intervalMillis
            }
            val target = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, 6)
                set(Calendar.MINUTE, 30)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }

            when (frequency) {
                "weekly" -> {
                    target.set(Calendar.DAY_OF_WEEK, Calendar.MONDAY)
                    if (afterSuccessfulSync || target.timeInMillis <= now.timeInMillis) {
                        target.add(Calendar.WEEK_OF_YEAR, 1)
                    }
                }
                "monthly" -> {
                    target.set(Calendar.DAY_OF_MONTH, 1)
                    if (afterSuccessfulSync || target.timeInMillis <= now.timeInMillis) {
                        target.add(Calendar.MONTH, 1)
                        target.set(Calendar.DAY_OF_MONTH, 1)
                    }
                }
                else -> {
                    if (afterSuccessfulSync || target.timeInMillis <= now.timeInMillis) {
                        target.add(Calendar.DAY_OF_YEAR, 1)
                    }
                }
            }
            return target.timeInMillis
        }

        private fun createPendingIntent(context: Context): PendingIntent {
            val intent = Intent(context, AutoSyncScheduler::class.java).apply {
                action = ACTION_RUN
            }
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            return PendingIntent.getBroadcast(context, REQUEST_CODE, intent, flags)
        }

        private fun flutterPrefs(context: Context) =
            context.getSharedPreferences(PREFS_FLUTTER, Context.MODE_PRIVATE)

        private fun flutterKey(key: String): String = "flutter.$key"

        private fun toIsoString(timeMillis: Long): String {
            val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
            format.timeZone = TimeZone.getTimeZone("UTC")
            return format.format(Date(timeMillis))
        }

        private fun parseIsoString(value: String?): Long? {
            if (value.isNullOrBlank()) return null
            return try {
                val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
                format.timeZone = TimeZone.getTimeZone("UTC")
                format.parse(value)?.time
            } catch (_: Throwable) {
                null
            }
        }
    }
}
