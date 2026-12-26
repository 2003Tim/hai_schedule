# Contributing to HaiSchedule / 参与贡献

Thank you for your interest in contributing to **HaiSchedule**!
感谢你对 **HaiSchedule（海大课表）** 的关注与贡献！

---

## Development Setup / 开发环境

This repository commits `pubspec.lock` and verifies builds in CI with **Flutter 3.41.9** (Dart 3.11.5). Please avoid implicitly regenerating `pubspec.lock` unless intentionally updating dependencies.

仓库锁定了 `pubspec.lock`，CI 使用 **Flutter 3.41.9**（Dart 3.11.5）验证。除明确升级依赖外，请避免隐式改动锁文件。

- **Android:** Android SDK + JDK 17
- **Windows:** Visual Studio ("Desktop development with C++") + WebView2 Runtime

```bash
flutter pub get --enforce-lockfile
```

---

## Before Opening a Pull Request / 提交 PR 前检查

Please run the same verification steps enforced by GitHub Actions (`.github/workflows/flutter_checks.yml`):

请在提交 PR 前至少运行与 CI 一致的检查：

```bash
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
```

If your changes touch `android/` (Kotlin schedulers, widgets, Gradle configuration, or native storage), also run the Android JVM unit tests:

如改动涉及 `android/` 目录下的 Kotlin 或 Gradle 代码，请同时运行 Android 单元测试：

```bash
flutter build apk --debug --config-only --no-pub
(cd android && ./gradlew --no-daemon :app:testDebugUnitTest)
```

---

## Guidelines / 提交规范

- **Focused PRs:** Keep each pull request scoped to one clear bug fix, feature, or refactor.
- **Tests:** Add or update unit/widget tests in `test/` for parser, schedule calculation, storage, or UI behavior changes.
- **Privacy & Secrets:** Never commit signing keystores, `android/local/key.properties`, personal student credentials, or live portal cookies.
- **Code Style:** Follow `.editorconfig` (UTF-8, LF line endings) and `analysis_options.yaml`.

---

## Reporting Bugs & Requesting Features / 问题与建议

- Use the [Bug Report](.github/ISSUE_TEMPLATE/bug_report.yml) or [Feature Request](.github/ISSUE_TEMPLATE/feature_request.yml) issue templates.
- Never paste real student IDs, passwords, or session cookies into public issues.
- For security-sensitive issues, please follow [SECURITY.md](SECURITY.md).
