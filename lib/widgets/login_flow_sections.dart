import 'dart:async';

import 'package:flutter/material.dart';

import 'package:hai_schedule/services/auth_credentials_service.dart';
import 'package:hai_schedule/utils/schedule_ui_tokens.dart';

typedef AsyncBoolCallback = Future<void> Function(bool value);
typedef AsyncVoidCallback = Future<void> Function();

class LoginCredentialDialogResult {
  const LoginCredentialDialogResult({
    required this.rememberPassword,
    required this.username,
    required this.password,
  });

  final bool rememberPassword;
  final String username;
  final String password;
}

class LoginSemesterSelection {
  const LoginSemesterSelection(this.semesterCode);

  final String? semesterCode;
}

class LoginRememberPasswordTile extends StatelessWidget {
  const LoginRememberPasswordTile({
    super.key,
    required this.isFetching,
    required this.rememberPassword,
    required this.activeCredential,
    required this.hasSavedCredential,
    required this.onRememberPasswordChanged,
    required this.onManageCredential,
  });

  final bool isFetching;
  final bool rememberPassword;
  final SavedPortalCredential? activeCredential;
  final bool hasSavedCredential;
  final AsyncBoolCallback onRememberPasswordChanged;
  final AsyncVoidCallback onManageCredential;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summaryText =
        activeCredential == null
            ? '输入账号后可直接登录并同步；勾选后会安全保存到本机。'
            : hasSavedCredential
            ? '当前已保存账号：${activeCredential!.maskedUsername}'
            : '当前临时账号：${activeCredential!.maskedUsername}，仅本次会话有效。';

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Container(
        decoration: ScheduleUiTokens.glassCardDecoration(
          theme,
          borderRadius: BorderRadius.circular(18),
          fillColor: ScheduleUiTokens.glassFillFor(
            theme,
            alpha: theme.brightness == Brightness.dark ? 0.78 : 0.68,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Checkbox(
                      value: rememberPassword,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onChanged:
                          isFetching
                              ? null
                              : (value) {
                                if (value == null) return;
                                unawaited(onRememberPasswordChanged(value));
                              },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '记住密码',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '勾选后会保存登录凭据，后续可直接续登同步。',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.66,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: activeCredential == null ? '输入账号' : '切换账号',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 40,
                      height: 40,
                    ),
                    onPressed:
                        isFetching
                            ? null
                            : () => unawaited(onManageCredential()),
                    icon: Icon(
                      activeCredential == null
                          ? Icons.badge_outlined
                          : Icons.manage_accounts_outlined,
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(left: 46, right: 6),
                child: Divider(
                  height: 14,
                  thickness: 0.8,
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.45,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 46, right: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 14,
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.55,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        summaryText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          height: 1.35,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.68,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class LoginStatusBanner extends StatelessWidget {
  const LoginStatusBanner({
    super.key,
    required this.isFetching,
    required this.statusText,
    required this.selectedSemesterCode,
    required this.selectedSemesterLabel,
    this.activeBackgroundColor,
    this.idleBackgroundColor,
    this.textStyle,
  });

  final bool isFetching;
  final String statusText;
  final String? selectedSemesterCode;
  final String? selectedSemesterLabel;
  final Color? activeBackgroundColor;
  final Color? idleBackgroundColor;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color:
          isFetching
              ? (activeBackgroundColor ??
                  Theme.of(context).colorScheme.primary.withValues(alpha: 0.08))
              : (idleBackgroundColor ?? Colors.transparent),
      child: Row(
        children: [
          if (isFetching)
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          Expanded(
            child: Text(
              selectedSemesterCode == null
                  ? statusText
                  : '目标学期 ${selectedSemesterLabel ?? selectedSemesterCode} · $statusText',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style:
                  textStyle ??
                  TextStyle(
                    fontSize: 12,
                    color: Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.60),
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class LoginFlowScaffold extends StatelessWidget {
  const LoginFlowScaffold({
    super.key,
    required this.isFetching,
    required this.canManualFetch,
    required this.rememberPassword,
    required this.activeCredential,
    required this.hasSavedCredential,
    required this.selectedSemesterCode,
    required this.selectedSemesterLabel,
    required this.statusText,
    required this.onOpenCredentialEditor,
    required this.onClearSavedCredential,
    required this.onPickTargetSemester,
    required this.onAutoFetch,
    required this.onRememberPasswordChanged,
    required this.content,
    this.activeBackgroundColor,
    this.idleBackgroundColor,
    this.statusTextStyle,
  });

  final bool isFetching;
  final bool canManualFetch;
  final bool rememberPassword;
  final SavedPortalCredential? activeCredential;
  final bool hasSavedCredential;
  final String? selectedSemesterCode;
  final String? selectedSemesterLabel;
  final String statusText;
  final AsyncVoidCallback onOpenCredentialEditor;
  final AsyncVoidCallback onClearSavedCredential;
  final AsyncVoidCallback onPickTargetSemester;
  final AsyncVoidCallback onAutoFetch;
  final AsyncBoolCallback onRememberPasswordChanged;
  final Widget content;
  final Color? activeBackgroundColor;
  final Color? idleBackgroundColor;
  final TextStyle? statusTextStyle;

  PreferredSizeWidget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final semesterTooltip =
        selectedSemesterCode == null
            ? '选择目标学期'
            : '切换目标学期：${selectedSemesterLabel ?? selectedSemesterCode}';

    return AppBar(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: ScheduleUiTokens.glassFillFor(
        theme,
        alpha: theme.brightness == Brightness.dark ? 0.84 : 0.90,
      ),
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      leadingWidth: 44,
      titleSpacing: 4,
      leading: IconButton(
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
        onPressed: () => Navigator.maybePop(context),
        icon: const Icon(Icons.arrow_back_rounded),
      ),
      title: const Row(
        children: [
          Expanded(
            child: Text('同步课表', maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      actions: [
        if (!isFetching)
          IconButton(
            tooltip: semesterTooltip,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            onPressed:
                isFetching ? null : () => unawaited(onPickTargetSemester()),
            icon: const Icon(Icons.school_outlined),
          ),
        if (!isFetching)
          IconButton(
            tooltip: activeCredential == null ? '输入账号' : '切换账号',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            onPressed: () => unawaited(onOpenCredentialEditor()),
            icon: const Icon(Icons.manage_accounts_outlined),
          ),
        if (!isFetching && activeCredential != null)
          IconButton(
            tooltip: '清除凭据',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            onPressed: () => unawaited(onClearSavedCredential()),
            icon: const Icon(Icons.logout_rounded),
          ),
        if (canManualFetch && !isFetching)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: IconButton(
              tooltip: '手动抓取',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              onPressed: () => unawaited(onAutoFetch()),
              icon: const Icon(Icons.download_rounded),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _buildHeader(context),
      body: Column(
        children: [
          LoginRememberPasswordTile(
            isFetching: isFetching,
            rememberPassword: rememberPassword,
            activeCredential: activeCredential,
            hasSavedCredential: hasSavedCredential,
            onRememberPasswordChanged: onRememberPasswordChanged,
            onManageCredential: onOpenCredentialEditor,
          ),
          LoginStatusBanner(
            isFetching: isFetching,
            statusText: statusText,
            selectedSemesterCode: selectedSemesterCode,
            selectedSemesterLabel: selectedSemesterLabel,
            activeBackgroundColor: activeBackgroundColor,
            idleBackgroundColor: idleBackgroundColor,
            textStyle: statusTextStyle,
          ),
          Expanded(child: content),
        ],
      ),
    );
  }
}

Future<LoginCredentialDialogResult?> showLoginCredentialEditorDialog({
  required BuildContext context,
  required SavedPortalCredential? currentCredential,
  required bool rememberPassword,
  bool force = false,
}) async {
  final usernameController = TextEditingController(
    text: currentCredential?.username ?? '',
  );
  final passwordController = TextEditingController(
    text: currentCredential?.password ?? '',
  );
  bool remember = rememberPassword || force;
  bool obscure = true;

  return showDialog<LoginCredentialDialogResult>(
    context: context,
    barrierDismissible: !force,
    builder: (dialogContext) {
      String? errorText;
      return StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: Text(force ? '输入登录账号' : '登录账号'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: usernameController,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: '账号',
                    errorText: errorText,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: passwordController,
                  obscureText: obscure,
                  decoration: InputDecoration(
                    labelText: '密码',
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => obscure = !obscure),
                      icon: Icon(
                        obscure
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: remember,
                  title: const Text('记住密码'),
                  subtitle: const Text('勾选后会安全保存到本机，下次可自动续登'),
                  onChanged: (value) => setState(() => remember = value),
                ),
              ],
            ),
            actions: [
              if (!force)
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('取消'),
                ),
              FilledButton(
                onPressed: () {
                  final username = usernameController.text.trim();
                  final password = passwordController.text;
                  if (username.isEmpty || password.isEmpty) {
                    setState(() => errorText = '请输入完整账号和密码');
                    return;
                  }
                  Navigator.of(dialogContext).pop(
                    LoginCredentialDialogResult(
                      rememberPassword: remember,
                      username: username,
                      password: password,
                    ),
                  );
                },
                child: Text(remember ? '保存并登录' : '登录并同步'),
              ),
            ],
          );
        },
      );
    },
  );
}

Future<LoginSemesterSelection?> showLoginSemesterPicker({
  required BuildContext context,
  required String? selectedSemesterCode,
  required List<String> optionLabels,
  required List<String> optionCodes,
  String title = '目标学期',
  String? recommendedSemesterCode,
  bool allowAutomatic = true,
}) {
  final selectedIndex = optionCodes.indexOf(selectedSemesterCode ?? '');
  return showModalBottomSheet<LoginSemesterSelection>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: allowAutomatic ? const Text('默认会自动选择教务系统里最新的学期') : null,
            ),
            RadioGroup<int>(
              groupValue:
                  selectedIndex >= 0 || allowAutomatic ? selectedIndex : null,
              onChanged: (index) {
                if (index == null) return;
                Navigator.of(sheetContext).pop(
                  LoginSemesterSelection(index < 0 ? null : optionCodes[index]),
                );
              },
              child: Column(
                children: [
                  if (allowAutomatic)
                    const RadioListTile<int>(
                      value: -1,
                      title: Text('自动选择最新学期'),
                    ),
                  ...optionCodes.asMap().entries.map(
                    (entry) => RadioListTile<int>(
                      value: entry.key,
                      title: Text(optionLabels[entry.key]),
                      subtitle: Text(
                        entry.value == recommendedSemesterCode
                            ? '${entry.value} · 教务默认/推荐'
                            : entry.value,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

enum EmptySemesterAction { pickAnother, save, stay }

Future<EmptySemesterAction?> showEmptySemesterDialog({
  required BuildContext context,
  required String semesterLabel,
  required bool canPickAnother,
}) {
  return showDialog<EmptySemesterAction>(
    context: context,
    builder:
        (dialogContext) => AlertDialog(
          title: const Text('所选学期暂无课程'),
          content: Text('当前所选学期（$semesterLabel）暂无课程数据。'),
          actions: [
            TextButton(
              onPressed:
                  () =>
                      Navigator.of(dialogContext).pop(EmptySemesterAction.stay),
              child: const Text('留在同步页'),
            ),
            if (canPickAnother)
              TextButton(
                onPressed:
                    () => Navigator.of(
                      dialogContext,
                    ).pop(EmptySemesterAction.pickAnother),
                child: const Text('切换其他学期并重新拉取'),
              ),
            TextButton(
              onPressed:
                  () =>
                      Navigator.of(dialogContext).pop(EmptySemesterAction.save),
              child: const Text('保存为空学期并进入课表页'),
            ),
          ],
        ),
  );
}
