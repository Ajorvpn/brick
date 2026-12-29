// SPDX-License-Identifier: GPL-3.0-or-later

// `intl` (re-exported by easy_localization) also defines a `TextDirection`
// whose constants are `LTR`/`RTL`; hide it so this file resolves Flutter's
// `dart:ui` `TextDirection` (with `.ltr`/`.rtl`) instead.
import 'dart:async';

import 'package:core_domain/core_domain.dart' show Connected;
import 'package:core_vpn_engine/core_vpn_engine.dart' show ProxySharingConfig;
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/presentation/utils/app_feedback.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/connection/presentation/providers/proxy_sharing_provider.dart';
import 'package:ui_theme/ui_theme.dart';

/// Snappy ease-out shared by the sheet's entrance transitions (the preview's
/// `cubic-bezier(.2,.85,.25,1)`).
const Curve _sheetCurve = Cubic(0.2, 0.85, 0.25, 1);

/// Borderless text-field decoration: the capsule around each field draws the
/// focus ring, so the theme's default focused outline must stay off.
const InputDecoration _plainInput = InputDecoration(
  isDense: true,
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
  errorBorder: InputBorder.none,
  focusedErrorBorder: InputBorder.none,
  contentPadding: EdgeInsets.zero,
);

/// Opens the Proxy Sharing management sheet.
Future<void> showProxySharingSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const ProxySharingSheet(),
  );
}

/// Management sheet for v2rayNG-style proxy sharing: address + copy, the
/// Share proxy switch, a directly editable port, the Allow LAN switch, and the
/// LAN section with its warning, the authentication switch and the editable
/// username / password.
///
/// The sheet follows the Home "Midnight Ember" language: a gradient surface
/// with a state-tinted glow, a hero address card that shares the carousel
/// cards' tinted gradient and glow, one grouped controls card, and a
/// high-contrast ink capsule for Done. The accent follows the proxy state —
/// green while the listener is live, muted while it is off.
class ProxySharingSheet extends ConsumerStatefulWidget {
  /// Creates the proxy-sharing sheet.
  const ProxySharingSheet({super.key});

  @override
  ConsumerState<ProxySharingSheet> createState() => _ProxySharingSheetState();
}

class _ProxySharingSheetState extends ConsumerState<ProxySharingSheet> {
  late final TextEditingController _portController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  final FocusNode _portFocus = FocusNode();
  final FocusNode _usernameFocus = FocusNode();
  final FocusNode _passwordFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    final sharing = ref.read(proxySharingControllerProvider);
    _portController = TextEditingController(text: '${sharing.port}');
    _usernameController = TextEditingController(text: sharing.username);
    _passwordController = TextEditingController(text: sharing.password);
    _portFocus.addListener(_commitPortOnBlur);
    _usernameFocus.addListener(_commitUsernameOnBlur);
    _passwordFocus.addListener(_commitPasswordOnBlur);
    // The LAN address may have changed since the card last resolved it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.invalidate(lanIpv4AddressProvider);
    });
  }

  @override
  void dispose() {
    _portController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _portFocus.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  void _setText(TextEditingController controller, String text) {
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// Mirrors controller-side changes (engine rejections revert the state,
  /// regenerating swaps the password) back into the text fields.
  void _syncFromState(ProxySharingState? previous, ProxySharingState next) {
    if (previous == null) return;
    if (previous.port != next.port && _portController.text != '${next.port}') {
      _setText(_portController, '${next.port}');
    }
    if (previous.username != next.username &&
        _usernameController.text.trim() != next.username) {
      _setText(_usernameController, next.username);
    }
    if (previous.password != next.password &&
        _passwordController.text.trim() != next.password) {
      _setText(_passwordController, next.password);
    }
  }

  /// Commits the port field on blur (or keyboard Done): valid ports are
  /// applied, anything else snaps back to the accepted port. Applying only on
  /// commit keeps the listener from switching ports while digits are cleared.
  void _commitPortOnBlur() {
    if (_portFocus.hasFocus || !mounted) return;
    final sharing = ref.read(proxySharingControllerProvider);
    final parsed = int.tryParse(_portController.text.trim());
    final inRange =
        parsed != null &&
        parsed >= ProxySharingConfig.minPort &&
        parsed <= ProxySharingConfig.maxPort;
    if (!inRange) {
      _setText(_portController, '${sharing.port}');
      return;
    }
    _setText(_portController, '$parsed');
    if (parsed != sharing.port) {
      unawaited(
        ref.read(proxySharingControllerProvider.notifier).setPort(parsed),
      );
    }
  }

  void _commitUsernameOnBlur() {
    if (_usernameFocus.hasFocus || !mounted) return;
    final sharing = ref.read(proxySharingControllerProvider);
    final value = _usernameController.text.trim();
    if (value.isEmpty) {
      _setText(_usernameController, sharing.username);
      return;
    }
    _setText(_usernameController, value);
    if (value != sharing.username) {
      unawaited(
        ref.read(proxySharingControllerProvider.notifier).setUsername(value),
      );
    }
  }

  void _commitPasswordOnBlur() {
    if (_passwordFocus.hasFocus || !mounted) return;
    final sharing = ref.read(proxySharingControllerProvider);
    final value = _passwordController.text.trim();
    if (value.isEmpty) {
      _setText(_passwordController, sharing.password);
      return;
    }
    _setText(_passwordController, value);
    if (value != sharing.password) {
      unawaited(
        ref.read(proxySharingControllerProvider.notifier).setPassword(value),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    ref.listen<ProxySharingState>(
      proxySharingControllerProvider,
      _syncFromState,
    );
    final connectionState =
        ref.watch(connectionStateProvider).value ??
        ref.watch(initialConnectionStateProvider);
    final isConnected = connectionState is Connected;
    final sharing = ref.watch(proxySharingControllerProvider);
    final controller = ref.read(proxySharingControllerProvider.notifier);
    final lanIp = ref.watch(lanIpv4AddressProvider).value;
    final live = isConnected && sharing.enabled;
    final address = proxySharingAddress(
      connected: isConnected,
      state: sharing,
      lanIp: lanIp,
    );
    final exposesLan = live && sharing.exposesLan;
    final lanAuth = exposesLan && sharing.requireAuth;
    final accent = live ? colors.stateConnected : colors.textMuted;
    final accentFg = brickAccentInk(colors, accent, isDark);
    final errorColor = brickAccentInk(colors, colors.stateError, isDark);
    final status = live
        ? (exposesLan
              ? 'home.proxy_status_lan'.tr()
              : 'home.proxy_status_live'.tr())
        : (isConnected
              ? 'home.proxy_not_sharing'.tr()
              : 'home.proxy_vpn_is_off'.tr());
    final badge = !live
        ? 'home.proxy_badge_off'.tr()
        : (exposesLan
              ? 'home.proxy_badge_lan'.tr()
              : 'home.proxy_badge_on'.tr());
    final applyFailed = sharing.applyError == ProxySharingApplyError.failed;
    final portError =
        sharing.applyError == ProxySharingApplyError.portUnavailable
        ? sharing.applyError
        : null;

    return BrickSheetShell(
      alignKey: const ValueKey<String>('proxy_sharing_sheet'),
      accent: accent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _SheetHeader(
            title: 'home.proxy_sheet_title'.tr(),
            status: status,
            accent: accent,
            accentFg: accentFg,
            live: live,
          ),
          const SizedBox(height: 12),
          _AddressCard(
            address: address,
            live: live,
            isConnected: isConnected,
            lanAuth: lanAuth,
            accent: accent,
            accentFg: accentFg,
            badge: badge,
            onCopy: () => _copy(context, address, withValue: true),
          ),
          const SizedBox(height: 12),
          _ControlsCard(
            isConnected: isConnected,
            shareEnabled: sharing.enabled,
            allowLan: sharing.allowLan,
            portController: _portController,
            portFocus: _portFocus,
            portError: portError,
            accent: accent,
            onShareChanged: isConnected
                ? (value) => _setEnabled(context, controller, value)
                : null,
            onLanChanged: live
                ? (value) => _setAllowLan(context, controller, value)
                : null,
          ),
          if (exposesLan) ...<Widget>[
            const SizedBox(height: 6),
            _LanSection(
              requireAuth: sharing.requireAuth,
              usernameController: _usernameController,
              usernameFocus: _usernameFocus,
              passwordController: _passwordController,
              passwordFocus: _passwordFocus,
              accent: accent,
              onRequireAuthChanged: (value) =>
                  _setRequireAuth(context, controller, value),
              onCopyUsername: () =>
                  _copy(context, sharing.username, withValue: false),
              onCopyPassword: () =>
                  _copy(context, sharing.password, withValue: false),
              onRegenerate: () => _regenerate(context, controller),
            ),
          ],
          if (applyFailed) ...<Widget>[
            const SizedBox(height: 10),
            _InlineError(
              key: const ValueKey<String>('proxy_sharing_apply_error'),
              text: 'home.proxy_apply_failed'.tr(),
              color: errorColor,
            ),
          ],
          const SizedBox(height: 12),
          _SheetNote(
            text: isConnected
                ? 'home.proxy_sheet_note'.tr()
                : 'home.proxy_sheet_note_vpn_off'.tr(),
          ),
          const SizedBox(height: 10),
          _DoneButton(onTap: () => Navigator.of(context).pop()),
        ],
      ),
    );
  }

  Future<void> _setEnabled(
    BuildContext context,
    ProxySharingController controller,
    bool value,
  ) async {
    final ok = await controller.setEnabled(enabled: value);
    if (!ok && context.mounted) {
      AppFeedback.showError(context, 'home.proxy_apply_failed'.tr());
    }
  }

  Future<void> _setAllowLan(
    BuildContext context,
    ProxySharingController controller,
    bool value,
  ) async {
    final ok = await controller.setAllowLan(allowLan: value);
    if (!ok && context.mounted) {
      AppFeedback.showError(context, 'home.proxy_apply_failed'.tr());
    }
  }

  Future<void> _setRequireAuth(
    BuildContext context,
    ProxySharingController controller,
    bool value,
  ) async {
    final ok = await controller.setRequireAuth(requireAuth: value);
    if (!ok && context.mounted) {
      AppFeedback.showError(context, 'home.proxy_apply_failed'.tr());
    }
  }

  Future<void> _regenerate(
    BuildContext context,
    ProxySharingController controller,
  ) async {
    await controller.regeneratePassword();
    if (!mounted) return;
    _setText(
      _passwordController,
      ref.read(proxySharingControllerProvider).password,
    );
    if (!context.mounted) return;
    AppFeedback.showSuccess(context, 'home.proxy_new_password'.tr());
  }

  Future<void> _copy(
    BuildContext context,
    String value, {
    required bool withValue,
  }) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    AppFeedback.showSuccess(
      context,
      withValue
          ? 'home.proxy_copied'.tr(namedArgs: {'address': value})
          : 'home.proxy_copied_generic'.tr(),
    );
  }
}

/// Sheet title row: state-tinted squircle icon, title with the live status
/// line under it, and a round close button.
class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.title,
    required this.status,
    required this.accent,
    required this.accentFg,
    required this.live,
  });

  final String title;
  final String status;
  final Color accent;
  final Color accentFg;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final motion = reduceMotion ? Duration.zero : BrickMotion.accent;

    return Row(
      children: <Widget>[
        AnimatedContainer(
          duration: motion,
          curve: BrickMotion.curveStandard,
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isDark ? 0.14 : 0.10),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: accent.withValues(alpha: isDark ? 0.34 : 0.28),
            ),
            boxShadow: [
              BoxShadow(color: accent.withValues(alpha: 0.07), spreadRadius: 4),
            ],
          ),
          child: Center(
            child: Icon(
              BrickIcons.rssFeed,
              size: 20,
              color: live ? accentFg : colors.textMuted,
            ),
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BrickTypography.uiStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: colors.textPrimary,
                  height: 1.25,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 3),
              Row(
                children: <Widget>[
                  AnimatedContainer(
                    duration: motion,
                    curve: BrickMotion.curveStandard,
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: accent,
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.20),
                          spreadRadius: 3,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      status,
                      key: const ValueKey<String>('proxy_sharing_status'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BrickTypography.uiStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: live ? accentFg : colors.textMuted,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        BrickSheetCloseButton(
          key: const ValueKey<String>('proxy_sharing_close'),
          tooltip: 'home.proxy_close'.tr(),
        ),
      ],
    );
  }
}

/// Hero address card: state-tinted gradient, glow and border, the mono
/// address with its copy pill, protocol chips and the off-state hint.
class _AddressCard extends StatelessWidget {
  const _AddressCard({
    required this.address,
    required this.live,
    required this.isConnected,
    required this.lanAuth,
    required this.accent,
    required this.accentFg,
    required this.badge,
    required this.onCopy,
  });

  final String address;
  final bool live;
  final bool isConnected;
  final bool lanAuth;
  final Color accent;
  final Color accentFg;
  final String badge;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final motion = reduceMotion ? Duration.zero : BrickMotion.accent;

    return AnimatedContainer(
      duration: motion,
      curve: BrickMotion.curveStandard,
      padding: const EdgeInsets.fromLTRB(15, 11, 13, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: live
              ? [
                  Color.lerp(colors.surface, accent, isDark ? 0.14 : 0.10)!,
                  colors.surfaceElevated,
                ]
              : [colors.surface, colors.surfaceElevated],
        ),
        border: Border.all(
          color: live
              ? accent.withValues(alpha: isDark ? 0.34 : 0.28)
              : colors.glassBorder,
        ),
        boxShadow: brickCardShadow(
          colors: colors,
          accent: accent,
          active: live,
          isDark: isDark,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'home.proxy_addr_caption'.tr(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      BrickTypography.monoCaption(
                        color: live ? accentFg : colors.textMuted,
                      ).copyWith(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                      ),
                ),
              ),
              const SizedBox(width: 8),
              BrickSheetBadge(label: badge, accent: accent, accentFg: accentFg),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  address,
                  key: const ValueKey<String>('proxy_sharing_sheet_address'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style:
                      BrickTypography.monoLog(
                        color: live ? colors.textPrimary : colors.textMuted,
                      ).copyWith(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        height: 1.25,
                      ),
                ),
              ),
              const SizedBox(width: 10),
              _CopyPill(
                key: const ValueKey<String>('proxy_sharing_copy_address'),
                live: live,
                accent: accent,
                accentFg: accentFg,
                onTap: onCopy,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              _ProtocolChip(label: 'home.proxy_socks'.tr()),
              const SizedBox(width: 6),
              _ProtocolChip(label: 'home.proxy_http'.tr()),
              if (lanAuth) ...<Widget>[
                const SizedBox(width: 6),
                _ProtocolChip(label: 'home.proxy_auth'.tr(), amber: true),
              ],
              if (isConnected && !live) ...<Widget>[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'home.proxy_not_sharing'.tr(),
                    key: const ValueKey<String>('proxy_sharing_off_note'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BrickTypography.uiStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: colors.textMuted,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Capsule copy button inside the address card.
class _CopyPill extends StatelessWidget {
  const _CopyPill({
    super.key,
    required this.live,
    required this.accent,
    required this.accentFg,
    required this.onTap,
  });

  final bool live;
  final Color accent;
  final Color accentFg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final motion = reduceMotion ? Duration.zero : BrickMotion.accent;
    final foreground = live ? accentFg : colors.textMuted;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(BrickRadius.pill),
        child: AnimatedContainer(
          duration: motion,
          curve: BrickMotion.curveStandard,
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: live
                ? accent.withValues(alpha: 0.14)
                : colors.controlSurface,
            borderRadius: BorderRadius.circular(BrickRadius.pill),
            border: Border.all(
              color: live
                  ? accent.withValues(alpha: isDark ? 0.34 : 0.28)
                  : colors.glassBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(BrickIcons.contentCopy, size: 16, color: foreground),
              const SizedBox(width: 6),
              Text(
                'home.proxy_copy'.tr(),
                style: BrickTypography.uiStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: foreground,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small mono protocol chip (SOCKS5 / HTTP / AUTH).
class _ProtocolChip extends StatelessWidget {
  const _ProtocolChip({required this.label, this.amber = false});

  final String label;
  final bool amber;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tone = amber ? colors.stateConnecting : colors.textSecondary;
    return Container(
      height: 20,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: amber
            ? colors.stateConnecting.withValues(alpha: isDark ? 0.14 : 0.10)
            : colors.controlSurface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: amber
              ? colors.stateConnecting.withValues(alpha: isDark ? 0.32 : 0.28)
              : colors.glassBorder,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        style:
            BrickTypography.monoLog(
              color: amber ? brickAccentInk(colors, tone, isDark) : tone,
            ).copyWith(
              fontSize: 8.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              height: 1.2,
            ),
      ),
    );
  }
}

/// Grouped controls card: Share proxy, Port and Allow LAN rows on one surface
/// with hairline dividers.
class _ControlsCard extends StatelessWidget {
  const _ControlsCard({
    required this.isConnected,
    required this.shareEnabled,
    required this.allowLan,
    required this.portController,
    required this.portFocus,
    required this.portError,
    required this.accent,
    required this.onShareChanged,
    required this.onLanChanged,
  });

  final bool isConnected;
  final bool shareEnabled;
  final bool allowLan;
  final TextEditingController portController;
  final FocusNode portFocus;
  final ProxySharingApplyError? portError;
  final Color accent;
  final ValueChanged<bool>? onShareChanged;
  final ValueChanged<bool>? onLanChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [colors.surface, colors.surfaceElevated],
        ),
        border: Border.all(color: colors.glassBorder),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.20)
                : const Color(0xFF0F172A).withValues(alpha: 0.10),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _ToggleRow(
            key: const ValueKey<String>('proxy_sharing_share_row'),
            title: 'home.proxy_share_proxy'.tr(),
            subtitle: isConnected
                ? 'home.proxy_share_proxy_sub'.tr()
                : 'home.proxy_share_proxy_sub_off'.tr(),
            value: shareEnabled,
            accent: accent,
            onChanged: onShareChanged,
          ),
          Container(height: 1, color: colors.glassBorder),
          _PortRow(
            controller: portController,
            focusNode: portFocus,
            error: portError,
            accent: accent,
          ),
          Container(height: 1, color: colors.glassBorder),
          _ToggleRow(
            key: const ValueKey<String>('proxy_sharing_lan_row'),
            title: 'home.proxy_allow_lan'.tr(),
            subtitle: 'home.proxy_allow_lan_sub'.tr(),
            value: allowLan,
            accent: accent,
            onChanged: onLanChanged,
          ),
        ],
      ),
    );
  }
}

/// Title + subtitle + switch row; dimmed and non-interactive when [onChanged]
/// is `null`.
class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.accent,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final Color accent;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final enabled = onChanged != null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: AnimatedOpacity(
              duration: reduceMotion ? Duration.zero : BrickMotion.standard,
              opacity: enabled ? 1 : 0.45,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: BrickTypography.uiStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                      height: 1.3,
                      letterSpacing: -0.1,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: BrickTypography.uiStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: colors.textMuted,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          BrickSheetSwitch(value: value, accent: accent, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// Port row: title, subtitle and the directly editable port capsule with an
/// inline error when the text or the engine rejects the port.
class _PortRow extends StatelessWidget {
  const _PortRow({
    required this.controller,
    required this.focusNode,
    required this.error,
    required this.accent,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ProxySharingApplyError? error;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final errorColor = brickAccentInk(colors, colors.stateError, isDark);
    final engineErrorText = error == ProxySharingApplyError.portUnavailable
        ? 'home.proxy_port_in_use'.tr()
        : null;

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final parsed = int.tryParse(value.text.trim());
        final inRange =
            parsed != null &&
            parsed >= ProxySharingConfig.minPort &&
            parsed <= ProxySharingConfig.maxPort;
        final invalid = !inRange || engineErrorText != null;
        final errorText = inRange
            ? engineErrorText
            : 'home.proxy_port_range'.tr();

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'home.proxy_port'.tr(),
                          style: BrickTypography.uiStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                            height: 1.3,
                            letterSpacing: -0.1,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'home.proxy_port_sub'.tr(),
                          style: BrickTypography.uiStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: colors.textMuted,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  _PortField(
                    controller: controller,
                    focusNode: focusNode,
                    invalid: invalid,
                    errorColor: errorColor,
                    accent: accent,
                  ),
                ],
              ),
              if (errorText != null) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  errorText,
                  key: const ValueKey<String>('proxy_sharing_port_error'),
                  style: BrickTypography.uiStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: errorColor,
                    height: 1.5,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Capsule around the mono port number: a text field so the user types any
/// port directly instead of stepping one at a time.
class _PortField extends StatelessWidget {
  const _PortField({
    required this.controller,
    required this.focusNode,
    required this.invalid,
    required this.errorColor,
    required this.accent,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool invalid;
  final Color errorColor;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final motion = reduceMotion ? Duration.zero : BrickMotion.standard;

    return ListenableBuilder(
      listenable: focusNode,
      builder: (context, _) {
        final focused = focusNode.hasFocus;
        return AnimatedContainer(
          duration: motion,
          curve: BrickMotion.curveStandard,
          height: 36,
          padding: const EdgeInsetsDirectional.only(start: 4, end: 9),
          decoration: BoxDecoration(
            color: colors.controlSurface,
            borderRadius: BorderRadius.circular(BrickRadius.pill),
            border: Border.all(
              color: invalid
                  ? errorColor.withValues(alpha: 0.6)
                  : focused
                  ? accent.withValues(alpha: 0.55)
                  : colors.glassBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                width: 54,
                child: TextField(
                  key: const ValueKey<String>('proxy_sharing_port_value'),
                  controller: controller,
                  focusNode: focusNode,
                  onSubmitted: (_) => focusNode.unfocus(),
                  onTapOutside: (_) => focusNode.unfocus(),
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(5),
                  ],
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                  style:
                      BrickTypography.monoLog(
                        color: invalid ? errorColor : colors.textPrimary,
                      ).copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        height: 1.1,
                        letterSpacing: -0.2,
                      ),
                  decoration: _plainInput,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                BrickIcons.edit,
                size: 12,
                color: focused ? accent : colors.textMuted,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Amber warning plus the LAN credentials card, rising in when LAN exposure
/// turns on. The card holds the authentication switch and, while it is on,
/// the editable username and password.
class _LanSection extends StatelessWidget {
  const _LanSection({
    required this.requireAuth,
    required this.usernameController,
    required this.usernameFocus,
    required this.passwordController,
    required this.passwordFocus,
    required this.accent,
    required this.onRequireAuthChanged,
    required this.onCopyUsername,
    required this.onCopyPassword,
    required this.onRegenerate,
  });

  final bool requireAuth;
  final TextEditingController usernameController;
  final TextEditingController passwordController;
  final FocusNode usernameFocus;
  final FocusNode passwordFocus;
  final Color accent;
  final ValueChanged<bool> onRequireAuthChanged;
  final VoidCallback onCopyUsername;
  final VoidCallback onCopyPassword;
  final VoidCallback onRegenerate;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final amber = colors.stateConnecting;
    final amberFg = brickAccentInk(colors, amber, isDark);
    final errorColor = brickAccentInk(colors, colors.stateError, isDark);

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 340),
      curve: _sheetCurve,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - t)),
          child: child,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            key: const ValueKey<String>('proxy_sharing_lan_warning'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: amber.withValues(alpha: isDark ? 0.14 : 0.10),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: amber.withValues(alpha: isDark ? 0.32 : 0.28),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(BrickIcons.warning, size: 16, color: amber),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    requireAuth
                        ? 'home.proxy_lan_warning'.tr()
                        : 'home.proxy_lan_warning_open'.tr(),
                    style: BrickTypography.uiStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: amberFg,
                      height: 1.65,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Container(
            key: const ValueKey<String>('proxy_sharing_credentials'),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: colors.controlSurface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: colors.glassBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _ToggleRow(
                  key: const ValueKey<String>('proxy_sharing_auth_row'),
                  title: 'home.proxy_require_auth'.tr(),
                  subtitle: 'home.proxy_require_auth_sub'.tr(),
                  value: requireAuth,
                  accent: accent,
                  onChanged: onRequireAuthChanged,
                ),
                if (requireAuth) ...<Widget>[
                  Container(height: 1, color: colors.glassBorder),
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 2),
                    child: Text(
                      'home.proxy_credentials_caption'.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          BrickTypography.monoCaption(color: colors.textMuted)
                              .copyWith(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.1,
                              ),
                    ),
                  ),
                  _CredentialField(
                    label: 'home.proxy_username'.tr(),
                    fieldKey: const ValueKey<String>('proxy_sharing_username'),
                    copyKey: const ValueKey<String>(
                      'proxy_sharing_copy_username',
                    ),
                    controller: usernameController,
                    focusNode: usernameFocus,
                    accent: accent,
                    maxLength: 32,
                    onCopy: onCopyUsername,
                  ),
                  Container(height: 1, color: colors.glassBorder),
                  _CredentialField(
                    label: 'home.proxy_password'.tr(),
                    fieldKey: const ValueKey<String>('proxy_sharing_password'),
                    copyKey: const ValueKey<String>(
                      'proxy_sharing_copy_password',
                    ),
                    controller: passwordController,
                    focusNode: passwordFocus,
                    accent: accent,
                    maxLength: 64,
                    keyboardType: TextInputType.visiblePassword,
                    onCopy: onCopyPassword,
                    trailing: _IconButton(
                      key: const ValueKey<String>('proxy_sharing_regenerate'),
                      icon: BrickIcons.refresh,
                      tooltip: 'home.proxy_regenerate'.tr(),
                      onTap: onRegenerate,
                    ),
                  ),
                  AnimatedBuilder(
                    animation: Listenable.merge(<Listenable>[
                      usernameController,
                      passwordController,
                    ]),
                    builder: (context, _) {
                      final empty =
                          usernameController.text.trim().isEmpty ||
                          passwordController.text.trim().isEmpty;
                      if (!empty) return const SizedBox(height: 8);
                      return Padding(
                        padding: const EdgeInsets.only(top: 2, bottom: 10),
                        child: Text(
                          'home.proxy_credentials_required'.tr(),
                          key: const ValueKey<String>(
                            'proxy_sharing_credentials_error',
                          ),
                          style: BrickTypography.uiStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: errorColor,
                            height: 1.5,
                          ),
                        ),
                      );
                    },
                  ),
                ] else
                  const SizedBox(height: 2),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Editable credential row: label, right-aligned mono text field, copy button
/// and an optional trailing action (regenerate).
class _CredentialField extends StatelessWidget {
  const _CredentialField({
    required this.label,
    required this.fieldKey,
    required this.copyKey,
    required this.controller,
    required this.focusNode,
    required this.accent,
    required this.maxLength,
    required this.onCopy,
    this.keyboardType = TextInputType.text,
    this.trailing,
  });

  final String label;
  final Key fieldKey;
  final Key copyKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final Color accent;
  final int maxLength;
  final TextInputType keyboardType;
  final VoidCallback onCopy;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final motion = reduceMotion ? Duration.zero : BrickMotion.standard;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 38),
        child: Row(
          children: <Widget>[
            Text(
              label,
              style: BrickTypography.uiStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: colors.textMuted,
                height: 1.3,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ListenableBuilder(
                listenable: focusNode,
                builder: (context, _) {
                  final focused = focusNode.hasFocus;
                  return AnimatedContainer(
                    duration: motion,
                    curve: BrickMotion.curveStandard,
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: colors.textPrimary.withValues(
                        alpha: isDark ? 0.06 : 0.04,
                      ),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: focused
                            ? accent.withValues(alpha: 0.55)
                            : colors.glassBorder,
                      ),
                    ),
                    child: Center(
                      child: SizedBox(
                        width: double.infinity,
                        child: TextField(
                          key: fieldKey,
                          controller: controller,
                          focusNode: focusNode,
                          onSubmitted: (_) => focusNode.unfocus(),
                          onTapOutside: (_) => focusNode.unfocus(),
                          keyboardType: keyboardType,
                          textInputAction: TextInputAction.done,
                          autocorrect: false,
                          enableSuggestions: false,
                          inputFormatters: <TextInputFormatter>[
                            FilteringTextInputFormatter.deny(RegExp(r'\s')),
                            LengthLimitingTextInputFormatter(maxLength),
                          ],
                          textAlign: TextAlign.end,
                          textDirection: TextDirection.ltr,
                          style:
                              BrickTypography.monoLog(color: colors.textPrimary)
                                  .copyWith(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.1,
                                    height: 1.2,
                                  ),
                          decoration: _plainInput,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 8),
            _IconButton(
              key: copyKey,
              icon: BrickIcons.contentCopy,
              tooltip: 'home.proxy_copy'.tr(),
              onTap: onCopy,
            ),
            if (trailing != null) ...<Widget>[
              const SizedBox(width: 8),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Small inline error line with the error glyph (sheet-level apply failure).
class _InlineError extends StatelessWidget {
  const _InlineError({super.key, required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(BrickIcons.error, size: 14, color: color),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              text,
              style: BrickTypography.uiStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: color,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Small 30dp circular action button (copy / regenerate).
class _IconButton extends StatelessWidget {
  const _IconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 20,
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: colors.textPrimary.withValues(alpha: 0.08),
            shape: BoxShape.circle,
          ),
          child: Center(child: Icon(icon, size: 15, color: colors.textMuted)),
        ),
      ),
    );
  }
}

/// Footnote under the controls: an info glyph and the session note.
class _SheetNote extends StatelessWidget {
  const _SheetNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              BrickIcons.info,
              size: 14,
              color: colors.textMuted.withValues(alpha: 0.8),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              text,
              key: const ValueKey<String>('proxy_sharing_note'),
              style: BrickTypography.uiStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: colors.textMuted,
                height: 1.55,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// High-contrast Done capsule: the dock's active capsule ink (white in dark
/// mode, near-black in light mode) instead of the brand orange fill.
class _DoneButton extends StatelessWidget {
  const _DoneButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(18);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.35)
                : const Color(0xFF0F172A).withValues(alpha: 0.18),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Material(
        color: colors.dockActive,
        borderRadius: radius,
        child: InkWell(
          key: const ValueKey<String>('proxy_sharing_done'),
          onTap: onTap,
          borderRadius: radius,
          child: SizedBox(
            height: 50,
            child: Center(
              child: Text(
                'home.proxy_done'.tr(),
                style: BrickTypography.uiStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: colors.dockActiveInk,
                  letterSpacing: -0.1,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
