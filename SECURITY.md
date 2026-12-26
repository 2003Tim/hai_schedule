# Security Policy / 安全策略

## Supported Versions / 支持版本

| Version | Supported |
| --- | :---: |
| `1.1.x` | Yes |
| `< 1.1.0` | No |

---

## Credential & Privacy Model / 凭据与隐私说明

- Portal credentials are stored **locally on the user's device only** via `FlutterSecureStorage`.
- On Android, when background auto-sync is enabled, credentials are mirrored to Android's native `EncryptedSharedPreferences` (`NativeCredentialStore.kt`) solely for local session renewal.
- HaiSchedule does **not** run a backend server and never transmits credentials or timetable data to third-party servers.

---

## Reporting a Vulnerability / 漏洞报告方式

Please **do not** report security vulnerabilities through public GitHub issues.

请勿在公开 Issue 中披露安全漏洞、凭据泄露路径或可被滥用的细节。

Instead, please report them privately via [GitHub Security Advisories](https://github.com/2003Tim/hai_schedule/security/advisories/new) with:

- Affected version and platform (`Android` / `Windows`)
- Steps to reproduce or proof of concept
- Potential impact and suggested remediation (if any)

We will acknowledge receipt and investigate as promptly as possible.
