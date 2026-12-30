// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:core_domain/core_domain.dart' show Connected;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/presentation/utils/error_mapper.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/updater/domain/update_info.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:mobile/features/updater/presentation/providers/update_failure.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';
import 'package:mobile/features/updater/presentation/widgets/update_presentation.dart';
import 'package:ui_theme/ui_theme.dart';

/// Opens the modal update sheet over the current route.
Future<void> showUpdateSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const UpdateSheet(),
  );
}

/// Modal sheet presenting update details, progress, and actions for every
/// [UpdateState].
///
/// Observes app lifecycle resume to re-check the "Install unknown apps"
/// permission after returning from system settings without reopening them.
class UpdateSheet extends ConsumerStatefulWidget {
  /// Creates the update sheet.
  const UpdateSheet({super.key});

  @override
  ConsumerState<UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends ConsumerState<UpdateSheet>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    if (lifecycleState != AppLifecycleState.resumed || !mounted) return;
    final current = ref.read(updateControllerProvider);
    if (current is UpdateAwaitingPermission) {
      unawaited(
        ref
            .read(updateControllerProvider.notifier)
            .install(openSettingsIfMissing: false),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(updateControllerProvider);
    final info = updateInfoOf(state);
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = _accentFor(state, colors);
    final accentFg = brickAccentInk(colors, accent, isDark);
    final icon = _iconFor(state);

    return BrickSheetShell(
      alignKey: const ValueKey<String>('updater_sheet'),
      accent: accent,
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _header(
            context,
            icon: icon,
            title: updateSheetTitle(state),
            accent: accent,
            accentFg: accentFg,
          ),
          const SizedBox(height: 14),
          ..._content(context, state, info, accent, accentFg, isDark),
        ],
      ),
    );
  }

  Color _accentFor(UpdateState state, BrickSemanticColors colors) {
    if (state is UpdateFailed) return colors.stateError;
    if (state is UpdateReadyToInstall ||
        state is UpdateAwaitingPermission ||
        state is UpdateInstalling ||
        state is UpdateAwaitingUserConfirmation ||
        state is UpdateUpToDate) {
      return colors.stateConnected;
    }
    return colors.brandBrick;
  }

  IconData _iconFor(UpdateState state) {
    if (state is UpdateFailed) return BrickIcons.error;
    if (state is UpdateReadyToInstall ||
        state is UpdateAwaitingPermission ||
        state is UpdateInstalling ||
        state is UpdateAwaitingUserConfirmation ||
        state is UpdateUpToDate) {
      return BrickIcons.checkCircle;
    }
    if (state is UpdateIdle || state is UpdateChecking) {
      return BrickIcons.refresh;
    }
    return BrickIcons.arrowDownward;
  }

  Widget _header(
    BuildContext context, {
    required IconData icon,
    required String title,
    required Color accent,
    required Color accentFg,
  }) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: <Widget>[
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isDark ? 0.14 : 0.10),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: accent.withValues(alpha: isDark ? 0.34 : 0.28),
            ),
          ),
          child: Center(child: Icon(icon, size: 20, color: accentFg)),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Text(
            title,
            style: BrickTypography.uiStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
              height: 1.25,
              letterSpacing: -0.2,
            ),
          ),
        ),
        const SizedBox(width: 8),
        BrickSheetCloseButton(
          key: const ValueKey<String>('updater_sheet_close_button'),
          tooltip: 'settings.close'.tr(),
        ),
      ],
    );
  }

  List<Widget> _content(
    BuildContext context,
    UpdateState state,
    UpdateInfo? info,
    Color accent,
    Color accentFg,
    bool isDark,
  ) {
    final colors = context.brickColors;
    final controller = ref.read(updateControllerProvider.notifier);
    final children = <Widget>[];
    if (info != null) {
      children
        ..addAll(_infoSection(context, info))
        ..add(const SizedBox(height: 14));
    }

    switch (state) {
      case UpdateIdle():
        children
          ..add(_messageText(context, 'updater.check_for_updates'.tr()))
          ..add(const SizedBox(height: 14))
          ..add(
            _primaryButton(
              context,
              buttonKey: const ValueKey<String>('updater_check_button'),
              label: 'updater.check_for_updates'.tr(),
              accent: accent,
              accentFg: accentFg,
              onPressed: () => unawaited(controller.check(force: true)),
            ),
          );
      case UpdateChecking():
        children
          ..add(
            LinearProgressIndicator(
              key: const ValueKey<String>('updater_checking_progress'),
              minHeight: 6,
              color: accent,
              backgroundColor: colors.controlSurface,
            ),
          )
          ..add(const SizedBox(height: 12))
          ..add(_messageText(context, 'updater.checking'.tr()));
      case UpdateUpToDate():
        children.add(_messageText(context, 'updater.up_to_date'.tr()));
      case UpdateAvailable():
        children
          ..add(
            _primaryButton(
              context,
              buttonKey: const ValueKey<String>('updater_download_button'),
              label: 'updater.download'.tr(),
              accent: accent,
              accentFg: accentFg,
              onPressed: () => unawaited(controller.download()),
            ),
          )
          ..add(const SizedBox(height: 10))
          ..add(
            Row(
              children: <Widget>[
                Expanded(
                  child: _secondaryButton(
                    context,
                    buttonKey: const ValueKey<String>('updater_later_button'),
                    label: 'updater.later'.tr(),
                    onPressed: () {
                      unawaited(controller.later());
                      Navigator.of(context).pop();
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _secondaryButton(
                    context,
                    buttonKey: const ValueKey<String>('updater_skip_button'),
                    label: 'updater.skip_version'.tr(),
                    onPressed: () {
                      unawaited(controller.skip());
                      Navigator.of(context).pop();
                    },
                  ),
                ),
              ],
            ),
          );
      case UpdateDownloading(:final progress):
        children
          ..add(
            ClipRRect(
              borderRadius: BorderRadius.circular(BrickRadius.pill),
              child: LinearProgressIndicator(
                key: const ValueKey<String>('updater_download_progress'),
                value: progress.fraction,
                minHeight: 8,
                color: accent,
                backgroundColor: colors.controlSurface,
              ),
            ),
          )
          ..add(const SizedBox(height: 8))
          ..add(
            Text(
              'updater.downloading'.tr(
                namedArgs: <String, String>{'percent': '${progress.percent}'},
              ),
              key: const ValueKey<String>('updater_download_percent'),
              style: BrickTypography.uiStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: colors.textSecondary,
                height: 1.4,
              ),
            ),
          );
        if (!_vpnConnected()) {
          children
            ..add(const SizedBox(height: 10))
            ..add(_vpnHint(context));
        }
        children
          ..add(const SizedBox(height: 14))
          ..add(
            _secondaryButton(
              context,
              buttonKey: const ValueKey<String>('updater_cancel_button'),
              label: 'updater.cancel'.tr(),
              onPressed: () => unawaited(controller.cancelDownload()),
            ),
          );
      case UpdateVerifying():
        children
          ..add(
            ClipRRect(
              borderRadius: BorderRadius.circular(BrickRadius.pill),
              child: LinearProgressIndicator(
                key: const ValueKey<String>('updater_verify_progress'),
                minHeight: 8,
                color: accent,
                backgroundColor: colors.controlSurface,
              ),
            ),
          )
          ..add(const SizedBox(height: 8))
          ..add(
            Text(
              'updater.downloading'.tr(
                namedArgs: const <String, String>{'percent': '100'},
              ),
              style: BrickTypography.uiStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: colors.textSecondary,
                height: 1.4,
              ),
            ),
          );
        if (!_vpnConnected()) {
          children
            ..add(const SizedBox(height: 10))
            ..add(_vpnHint(context));
        }
      case UpdateReadyToInstall():
        children
          ..add(
            _primaryButton(
              context,
              buttonKey: const ValueKey<String>('updater_install_button'),
              label: 'updater.install'.tr(),
              accent: accent,
              accentFg: accentFg,
              onPressed: () => unawaited(controller.install()),
            ),
          )
          ..add(const SizedBox(height: 10))
          ..add(
            _secondaryButton(
              context,
              buttonKey: const ValueKey<String>('updater_later_button'),
              label: 'updater.later'.tr(),
              onPressed: () {
                unawaited(controller.later());
                Navigator.of(context).pop();
              },
            ),
          );
      case UpdateAwaitingPermission():
        children
          ..add(
            Text(
              'updater.permission_body'.tr(),
              key: const ValueKey<String>('updater_permission_body'),
              style: BrickTypography.uiStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: colors.textSecondary,
                height: 1.7,
              ),
            ),
          )
          ..add(const SizedBox(height: 14))
          ..add(
            _primaryButton(
              context,
              buttonKey: const ValueKey<String>('updater_open_settings_button'),
              label: 'updater.open_settings'.tr(),
              accent: accent,
              accentFg: accentFg,
              onPressed: () =>
                  unawaited(controller.openInstallPermissionSettings()),
            ),
          )
          ..add(const SizedBox(height: 10))
          ..add(
            _secondaryButton(
              context,
              buttonKey: const ValueKey<String>('updater_later_button'),
              label: 'updater.later'.tr(),
              onPressed: () {
                unawaited(controller.later());
                Navigator.of(context).pop();
              },
            ),
          );
      case UpdateInstalling():
      case UpdateAwaitingUserConfirmation():
        children
          ..add(
            ClipRRect(
              borderRadius: BorderRadius.circular(BrickRadius.pill),
              child: LinearProgressIndicator(
                key: const ValueKey<String>('updater_installing_progress'),
                minHeight: 8,
                color: accent,
                backgroundColor: colors.controlSurface,
              ),
            ),
          )
          ..add(const SizedBox(height: 10))
          ..add(
            Text(
              'updater.installing'.tr(),
              key: const ValueKey<String>('updater_installing_text'),
              style: BrickTypography.uiStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: colors.textSecondary,
                height: 1.6,
              ),
            ),
          );
      case UpdateFailed(:final failure):
        children
          ..add(_errorSection(context, failure, accent, isDark))
          ..add(const SizedBox(height: 14))
          ..add(
            _primaryButton(
              context,
              buttonKey: const ValueKey<String>('updater_retry_button'),
              label: 'updater.retry'.tr(),
              accent: accent,
              accentFg: accentFg,
              onPressed: () => unawaited(_retry(failure)),
            ),
          )
          ..add(const SizedBox(height: 10))
          ..add(
            _secondaryButton(
              context,
              buttonKey: const ValueKey<String>('updater_later_button'),
              label: 'updater.later'.tr(),
              onPressed: () {
                unawaited(controller.later());
                Navigator.of(context).pop();
              },
            ),
          );
    }
    return children;
  }

  List<Widget> _infoSection(BuildContext context, UpdateInfo info) {
    final colors = context.brickColors;
    final children = <Widget>[
      Text(
        'updater.version_available'.tr(
          namedArgs: <String, String>{'version': info.version},
        ),
        key: const ValueKey<String>('updater_sheet_version'),
        style: BrickTypography.uiStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: colors.textPrimary,
          height: 1.35,
        ),
      ),
    ];
    final notes = info.notes.trim();
    if (notes.isNotEmpty) {
      children
        ..add(const SizedBox(height: 12))
        ..add(
          Text(
            'updater.notes_title'.tr(),
            style: BrickTypography.uiStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: colors.textMuted,
              height: 1.3,
              letterSpacing: 0.3,
            ),
          ),
        )
        ..add(const SizedBox(height: 6))
        ..add(
          Container(
            key: const ValueKey<String>('updater_sheet_notes'),
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surfaceElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colors.glassBorder),
            ),
            child: Text(
              notes,
              style: BrickTypography.uiStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w400,
                color: colors.textSecondary,
                height: 1.65,
              ),
            ),
          ),
        );
    }
    children
      ..add(const SizedBox(height: 10))
      ..add(
        Text(
          'updater.size_label'.tr(
            namedArgs: <String, String>{'size': formatApkSize(info.size)},
          ),
          key: const ValueKey<String>('updater_sheet_size'),
          style: BrickTypography.uiStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: colors.textMuted,
            height: 1.4,
          ),
        ),
      );
    return children;
  }

  Widget _errorSection(
    BuildContext context,
    UpdateFailure failure,
    Color accent,
    bool isDark,
  ) {
    final colors = context.brickColors;
    final message = ErrorMapper.mapToUserMessage(failure);
    return Container(
      key: const ValueKey<String>('updater_error_box'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.12 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.34 : 0.28),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(BrickIcons.error, size: 18, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  key: const ValueKey<String>('updater_error_message'),
                  style: BrickTypography.uiStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: colors.textPrimary,
                    height: 1.55,
                  ),
                ),
              ),
            ],
          ),
          if (failure is UpdateBlockedFailure) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              'updater.install_blocked_advanced_protection'.tr(),
              key: const ValueKey<String>('updater_error_hint'),
              style: BrickTypography.uiStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: colors.textMuted,
                height: 1.55,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _vpnHint(BuildContext context) {
    final colors = context.brickColors;
    return Container(
      key: const ValueKey<String>('updater_vpn_hint'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colors.controlSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.glassBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(BrickIcons.info, size: 15, color: colors.textMuted),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              'updater.vpn_hint'.tr(),
              style: BrickTypography.uiStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: colors.textSecondary,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _vpnConnected() {
    final connectionState =
        ref.watch(connectionStateProvider).value ??
        ref.watch(initialConnectionStateProvider);
    return connectionState is Connected;
  }

  Widget _messageText(BuildContext context, String text) {
    final colors = context.brickColors;
    return Text(
      text,
      key: const ValueKey<String>('updater_sheet_message'),
      style: BrickTypography.uiStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: colors.textPrimary,
        height: 1.6,
      ),
    );
  }

  Widget _primaryButton(
    BuildContext context, {
    required Key buttonKey,
    required String label,
    required Color accent,
    required Color accentFg,
    required VoidCallback onPressed,
  }) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: accent.withValues(alpha: 0.20),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: FilledButton(
        key: buttonKey,
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: accentFg,
          minimumSize: const Size.fromHeight(50),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          textStyle: BrickTypography.uiStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: accentFg,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        onPressed: onPressed,
        child: Text(label, textAlign: TextAlign.center),
      ),
    );
  }

  Widget _secondaryButton(
    BuildContext context, {
    required Key buttonKey,
    required String label,
    required VoidCallback onPressed,
  }) {
    final colors = context.brickColors;
    return OutlinedButton(
      key: buttonKey,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, BrickSpacing.minTouchTarget),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        backgroundColor: colors.controlSurface,
        foregroundColor: colors.textSecondary,
        side: BorderSide(color: colors.glassBorder),
        textStyle: BrickTypography.uiStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: colors.textSecondary,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      onPressed: onPressed,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
      ),
    );
  }

  Future<void> _retry(UpdateFailure failure) {
    final controller = ref.read(updateControllerProvider.notifier);
    if (failure is UpdateBlockedFailure ||
        failure is UpdateDeveloperVerificationFailure ||
        failure is UpdateCancelledFailure ||
        failure is UpdateInstallFailure) {
      return controller.install();
    }
    if (failure is UpdateDownloadFailure || failure is UpdateVerifyFailure) {
      return controller.download();
    }
    if (failure is UpdateStorageFailure) {
      return switch (failure.stage) {
        UpdateStorageStage.download => controller.download(),
        UpdateStorageStage.install => controller.install(),
        UpdateStorageStage.check => controller.check(force: true),
      };
    }
    return controller.check(force: true);
  }
}
