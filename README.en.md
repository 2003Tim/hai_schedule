# HaiSchedule

[![Flutter checks](https://github.com/2003Tim/hai_schedule/actions/workflows/flutter_checks.yml/badge.svg)](https://github.com/2003Tim/hai_schedule/actions/workflows/flutter_checks.yml)
[![Latest Release](https://img.shields.io/github/v/release/2003Tim/hai_schedule?display_name=tag)](https://github.com/2003Tim/hai_schedule/releases/latest)
[![License: MIT](https://img.shields.io/github/license/2003Tim/hai_schedule)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Android%20%7C%20Windows-blue)](#platform-support)
[![Flutter](https://img.shields.io/badge/Flutter-3.41.9-02569B?logo=flutter)](pubspec.yaml)

[简体中文](README.md) | **English**

HaiSchedule is an open-source, cross-platform Flutter timetable application built for **Hainan University** undergraduate and graduate students on **Android** and **Windows**.

---

## Download

Prebuilt release binaries are published on [GitHub Releases](https://github.com/2003Tim/hai_schedule/releases/latest):

- **Android:** Download `arm64-v8a` APK for most modern devices (`armeabi-v7a` for older 32-bit devices, `x86_64` for emulators).
- **Windows:** Download `windows-x64.zip`, extract it, and run `hai_schedule.exe`.

---

## Key Features

### Core Timetable
- **Multi-semester archiving & switching**, including manual semester creation.
- **Undergraduate & graduate portal sync** via WebView login (`ehall.hainanu.edu.cn`).
- **Weekly and daily schedule views** with horizontal swipe navigation, 5-day / 7-day column toggles, and dimmed/hidden out-of-week classes.
- **Semester-scoped temporary overrides** for added, canceled, and rescheduled classes, with orphan override detection.
- **Next-lesson home banner** focused on upcoming classes within today and tomorrow, paired with a semester progress ring.

### Android-Specific (Kotlin + Flutter)
- **Pre-class local notifications** (5 / 10 / 15 / 30 min lead time, 7-day rolling schedule window).
- **Automatic class silence / Do Not Disturb** scheduled via `AlarmManager`.
- **Daily background auto-sync** via `AlarmManager` + `BroadcastReceiver`, with session renewal and schedule diff summaries.
- **Sync Center** for sync history, manual refresh, and frequency settings.
- **4x2 Today Schedule Home Widget** (`AppWidgetProvider`) with previous/today/next day navigation.

### Windows-Specific
- **Reminder policy & 7-day desktop preview** (without emitting OS push notifications).
- **Foreground auto-sync** triggered on launch/resume according to configured intervals.
- **Always-on-top floating mini overlay** with drag positioning and adjustable opacity.

### Customization & Privacy
- Multiple theme presets with system light/dark mode support, custom blurred glassmorphic backgrounds, and customizable 11-period bell schedules.
- **Local-only credential storage:** Credentials never leave the device (`FlutterSecureStorage`, mirrored to Android `EncryptedSharedPreferences` strictly for background re-authentication).

---

## Platform Support

| Feature | Android | Windows |
|---|:---:|:---:|
| Timetable viewing & portal sync | Yes | Yes |
| Temporary schedule overrides | Yes | Yes |
| Themes & custom backgrounds | Yes | Yes |
| Home next-lesson card | Yes | Yes |
| Pre-class reminder notifications | Yes | No |
| Reminder rules & 7-day preview | Yes | Yes |
| Automatic class silence | Yes | No |
| Auto-sync | Yes (background) | Yes (foreground) |
| Home screen widget | Yes | No |
| Floating mini overlay | No | Yes |

---

## Architecture & Tech Stack

- **Framework:** Flutter `3.41.9` / Dart `3.11.5` (lockfile-pinned via `pubspec.lock`).
- **State Management:** `Provider` (`ScheduleProvider`, `ThemeProvider`), with `ScheduleDerivedOutputCoordinator` fanning out updates to widgets, reminders, and silence schedules.
- **Storage Layer:** `Screen / Service -> Repository -> AppStorage` (`SharedPreferences` + `FlutterSecureStorage`), resettable for isolated unit testing.
- **Login & Fetch Pipeline:** `LoginRouter -> Platform LoginScreen -> LoginFetchCoordinator -> LoginWebviewAdapter -> ScheduleLoginFetchService`.
- **Android Native (`android/app/src/main/kotlin/com/hainanu/hai_schedule/`):** `MainActivity.kt`, `AutoSyncScheduler.kt`, `ClassSilenceScheduler.kt`, `TodayScheduleWidgetProvider.kt`, `WidgetRefreshScheduler.kt`, and `NativeCredentialStore.kt`.
- **CI & Verification:** GitHub Actions runs Flutter static analysis, Dart unit/widget tests, Android Kotlin JVM unit tests, signed split-ABI APK verification + Android emulator upgrade tests, and Windows portable release smoke tests.

---

## Getting Started

Prerequisites:
- Flutter `3.41.9` (pinned to `pubspec.lock`)
- **Android:** Android SDK + JDK 17
- **Windows:** Visual Studio "Desktop development with C++" workload + WebView2 Runtime

```bash
flutter --version
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
```

Run on Android or Windows:

```bash
flutter run -d windows
# or
flutter run -d <android-device-id>
```

Run Android Kotlin unit tests:

```bash
flutter build apk --debug --config-only --no-pub
(cd android && ./gradlew --no-daemon :app:testDebugUnitTest)
```

---

## Contributing, Releases & Security

- **Contributing:** See [CONTRIBUTING.md](CONTRIBUTING.md) for development setup, verification checks, and pull request guidelines.
- **Release Workflow:** See [docs/release_workflow.md](docs/release_workflow.md) for versioning, build commands, and asset verification rules.
- **Security Policy:** See [SECURITY.md](SECURITY.md) for credential handling details and responsible disclosure.

## License

Licensed under the [MIT License](LICENSE).
