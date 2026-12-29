// SPDX-License-Identifier: GPL-3.0-or-later

// `intl` (re-exported by easy_localization) also defines a `TextDirection`
// whose constants are `LTR`/`RTL`; hide it so this file resolves Flutter's
// `dart:ui` `TextDirection` (with `.ltr`/`.rtl`) instead.
import 'package:core_domain/core_domain.dart' show Connected;
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/presentation/utils/app_feedback.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/connection/presentation/providers/proxy_sharing_provider.dart';
import 'package:mobile/features/connection/presentation/widgets/proxy_sharing_sheet.dart';
import 'package:ui_theme/ui_theme.dart';

/// Home carousel card for v2rayNG-style proxy sharing.
///
/// Same 212-pixel square and surface language as the Top Routes and Traffic
/// cards: mono caption header with a status badge, a mono address once the
/// listener is live, and compact action pills. Four states:
///
///  * VPN disconnected — "Connect VPN first" and a muted "VPN off" pill.
///  * Connected, sharing off — "Share this VPN" and a green "Turn on" pill.
///  * Sharing on loopback — `127.0.0.1:<port>` with Copy / Manage.
///  * Sharing on the LAN — `<lan-ip>:<port>` with Copy / Manage.
///
/// The card turns green while the listener is live. Tapping the card opens the
/// management sheet; the pills are shortcuts for the two most common actions
/// (turn on, copy the address).
class BrickProxySharingCard extends ConsumerWidget {
  /// Creates the proxy-sharing card.
  const BrickProxySharingCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final radius = BorderRadius.circular(BrickRadius.carouselCard);
    final connectionState =
        ref.watch(connectionStateProvider).value ??
        ref.watch(initialConnectionStateProvider);
    final isConnected = connectionState is Connected;
    final sharing = ref.watch(proxySharingControllerProvider);
    final lanIp = ref.watch(lanIpv4AddressProvider).value;
    final live = isConnected && sharing.enabled;
    final accent = live ? colors.stateConnected : colors.textMuted;
    final address = proxySharingAddress(
      connected: isConnected,
      state: sharing,
      lanIp: lanIp,
    );
    final badge = !live
        ? 'home.proxy_badge_off'.tr()
        : (sharing.exposesLan
              ? 'home.proxy_badge_lan'.tr()
              : 'home.proxy_badge_on'.tr());

    return SizedBox.expand(
      child: AnimatedContainer(
        key: const ValueKey<String>('home_proxy_sharing_surface'),
        duration: reduceMotion ? Duration.zero : BrickMotion.accent,
        curve: BrickMotion.curveStandard,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(colors.surface, accent, isDark ? 0.14 : 0.10)!,
              colors.surfaceElevated,
            ],
          ),
          border: Border.all(
            color: accent.withValues(alpha: isDark ? 0.34 : 0.28),
          ),
          boxShadow: brickCardShadow(
            colors: colors,
            accent: accent,
            active: live,
            isDark: isDark,
          ),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const ValueKey<String>('home_proxy_sharing_tap'),
              onTap: () => showProxySharingSheet(context),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(13, 13, 13, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _Header(accent: accent, badge: badge),
                    Expanded(
                      child: _Body(
                        isConnected: isConnected,
                        sharing: sharing,
                        address: address,
                        accent: accent,
                      ),
                    ),
                    _Footer(
                      isConnected: isConnected,
                      sharing: sharing,
                      address: address,
                      accent: accent,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `PROXY SHARING` caption plus the ACTIVE / OFF / LAN badge.
class _Header extends StatelessWidget {
  const _Header({required this.accent, required this.badge});

  final Color accent;
  final String badge;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 18,
      child: Row(
        children: <Widget>[
          BrickIcon(BrickGlyphs.rss, size: 12, color: accent),
          const SizedBox(width: 5),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                'home.proxy_sharing_title'.tr(),
                maxLines: 1,
                style: BrickTypography.monoCaption(color: accent).copyWith(
                  fontSize: 10,
                  letterSpacing: 1.15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerEnd,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(BrickRadius.pill),
                  border: Border.all(color: accent.withValues(alpha: 0.26)),
                ),
                child: Text(
                  badge,
                  key: const ValueKey<String>('home_proxy_sharing_badge'),
                  maxLines: 1,
                  style: BrickTypography.monoLog(color: accent)
                      .copyWith(fontSize: 9, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Centered body: guidance copy when idle, the mono address when live.
class _Body extends StatelessWidget {
  const _Body({
    required this.isConnected,
    required this.sharing,
    required this.address,
    required this.accent,
  });

  final bool isConnected;
  final ProxySharingState sharing;
  final String address;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    if (!isConnected) {
      return _Guidance(
        titleKey: 'home.proxy_connect_vpn_first',
        titleColor: colors.textSecondary,
        descKey: 'home.proxy_runs_while_vpn_on',
      );
    }
    if (!sharing.enabled) {
      return _Guidance(
        titleKey: 'home.proxy_share_this_vpn',
        titleColor: colors.textPrimary,
        descKey: 'home.proxy_share_desc',
      );
    }
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.center,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                accent.withValues(alpha: 0.10),
                colors.controlSurface,
              ),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: accent.withValues(alpha: 0.34)),
            ),
            child: Text(
              address,
              key: const ValueKey<String>('home_proxy_sharing_address'),
              maxLines: 1,
              textDirection: TextDirection.ltr,
              style: BrickTypography.monoLog(color: colors.textPrimary)
                  .copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    height: 1.2,
                  ),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          sharing.exposesLanWithAuth
              ? 'home.proxy_protocols_auth'.tr()
              : 'home.proxy_protocols'.tr(),
          key: const ValueKey<String>('home_proxy_sharing_protocols'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
          style: BrickTypography.monoLog(color: colors.textMuted).copyWith(
            fontSize: 8.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
          ),
        ),
      ],
    );
  }
}

/// Title + description pair shown while the listener is not live.
class _Guidance extends StatelessWidget {
  const _Guidance({
    required this.titleKey,
    required this.titleColor,
    required this.descKey,
  });

  final String titleKey;
  final Color titleColor;
  final String descKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          titleKey.tr(),
          key: const ValueKey<String>('home_proxy_sharing_title_text'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: BrickTypography.uiStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: titleColor,
            height: 1.3,
            letterSpacing: -0.1,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          descKey.tr(),
          key: const ValueKey<String>('home_proxy_sharing_desc'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: BrickTypography.uiStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: colors.textMuted,
            height: 1.45,
          ),
        ),
      ],
    );
  }
}

/// Action pills: VPN off (disabled), Turn on (green accent), or Copy + Manage.
class _Footer extends ConsumerWidget {
  const _Footer({
    required this.isConnected,
    required this.sharing,
    required this.address,
    required this.accent,
  });

  final bool isConnected;
  final ProxySharingState sharing;
  final String address;
  final Color accent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.brickColors;
    final green = colors.stateConnected;
    if (!isConnected) {
      return Row(
        children: <Widget>[
          _Pill(
            key: const ValueKey<String>('home_proxy_sharing_vpn_off'),
            label: 'home.proxy_vpn_off'.tr(),
            icon: BrickIcons.powerSettingsNew,
            background: colors.controlSurface,
            border: colors.glassBorder,
            foreground: colors.textMuted,
          ),
        ],
      );
    }
    if (!sharing.enabled) {
      return Row(
        children: <Widget>[
          _Pill(
            key: const ValueKey<String>('home_proxy_sharing_turn_on'),
            label: 'home.proxy_turn_on'.tr(),
            icon: BrickIcons.powerSettingsNew,
            background: green.withValues(alpha: 0.14),
            border: green.withValues(alpha: 0.34),
            foreground: green,
            onTap: () => _turnOn(context, ref),
          ),
        ],
      );
    }
    return Row(
      children: <Widget>[
        Flexible(
          child: _Pill(
            key: const ValueKey<String>('home_proxy_sharing_copy'),
            label: 'home.proxy_copy'.tr(),
            icon: BrickIcons.contentCopy,
            background: colors.controlSurface,
            border: colors.glassBorder,
            foreground: colors.textSecondary,
            onTap: () => _copyAddress(context),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: _Pill(
            key: const ValueKey<String>('home_proxy_sharing_manage'),
            label: 'home.proxy_manage'.tr(),
            trailingIcon: BrickIcons.chevronRight,
            background: green.withValues(alpha: 0.14),
            border: green.withValues(alpha: 0.34),
            foreground: green,
            onTap: () => showProxySharingSheet(context),
          ),
        ),
      ],
    );
  }

  Future<void> _turnOn(BuildContext context, WidgetRef ref) async {
    final ok = await ref
        .read(proxySharingControllerProvider.notifier)
        .setEnabled(enabled: true);
    if (!ok && context.mounted) {
      AppFeedback.showError(context, 'home.proxy_apply_failed'.tr());
    }
  }

  Future<void> _copyAddress(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (!context.mounted) return;
    AppFeedback.showSuccess(
      context,
      'home.proxy_copied'.tr(namedArgs: {'address': address}),
    );
  }
}

/// Compact rounded action pill used in the card footer.
class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.label,
    required this.background,
    required this.border,
    required this.foreground,
    this.icon,
    this.trailingIcon,
    this.onTap,
  });

  final String label;
  final Color background;
  final Color border;
  final Color foreground;
  final IconData? icon;
  final IconData? trailingIcon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(BrickRadius.pill),
        border: Border.all(color: border),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              Icon(icon, size: 12, color: foreground),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              maxLines: 1,
              style: BrickTypography.uiStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
            if (trailingIcon != null) ...<Widget>[
              const SizedBox(width: 3),
              Icon(trailingIcon, size: 13, color: foreground),
            ],
          ],
        ),
      ),
    );
    if (onTap == null) return content;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(BrickRadius.pill),
        onTap: onTap,
        child: content,
      ),
    );
  }
}
