// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:ui' as ui;

import 'package:core_domain/core_domain.dart' show Connected;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/platform/battery_optimization_service.dart';
import 'package:mobile/core/presentation/utils/app_feedback.dart';
import 'package:mobile/core/presentation/utils/error_mapper.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/features/connection/presentation/providers/active_outbound_country_provider.dart';
import 'package:mobile/features/connection/presentation/providers/connection_state_provider.dart';
import 'package:mobile/features/servers/domain/models/server_location_group.dart';
import 'package:mobile/features/updater/presentation/providers/app_version_provider.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';
import 'package:mobile/features/updater/presentation/widgets/update_presentation.dart';
import 'package:mobile/features/updater/presentation/widgets/update_sheet.dart';
import 'package:ui_theme/ui_theme.dart';

/// The license of the application, shown in the about/license surface.
const String _appLicense =
    'GNU General Public License v3.0 or later (GPL-3.0-or-later)';

/// Header toolbar height: title line plus the connection status line.
const double _headerHeight = 64;

/// Settings screen for configuring non-secret application preferences.
///
/// Rendered in the "Midnight Ember" language: the page accent follows the VPN
/// connection state — ember while the tunnel is off, green while it is
/// connected — using the same tokens as the Home Proxy card and the Proxy
/// Sharing sheet. The screen keeps the four grouped cards (Connection &
/// Resilience, Appearance & Language, Diagnostics, About), the footer mark and
/// every provider binding, dialog and semantic key from the pre-redesign
/// implementation.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appVersion =
        ref.watch(appVersionProvider).value ?? kUnknownAppVersion;
    final updateState = ref.watch(updateControllerProvider);
    final locale = ref.watch(localeProvider) ?? context.locale;
    final themeMode = ref.watch(themeModeProvider);

    final themeSubtitle = switch (themeMode) {
      ThemeMode.system => 'settings.theme_system'.tr(),
      ThemeMode.light => 'settings.theme_light'.tr(),
      ThemeMode.dark => 'settings.theme_dark'.tr(),
    };

    final langSubtitle = locale.languageCode == 'fa'
        ? 'settings.lang_fa'.tr()
        : 'settings.lang_en'.tr();

    final connectionState =
        ref.watch(connectionStateProvider).value ??
        ref.watch(initialConnectionStateProvider);
    final isConnected = connectionState is Connected;
    final accent = _StateAccent.resolve(context, live: isConnected);

    final resolvedCountryCode = ref.watch(resolvedActiveCountryCodeProvider);
    final connectedCountry = isConnected && resolvedCountryCode != null
        ? ServerLocationParser.countryNameForCode(resolvedCountryCode)
        : null;
    final statusText = isConnected
        ? (connectedCountry != null
              ? 'settings.status_connected'.tr(
                  namedArgs: <String, String>{'country': connectedCountry},
                )
              : 'servers.status_connected'.tr())
        : 'home.proxy_vpn_off'.tr();
    final stateBadge = isConnected
        ? 'home.proxy_badge_on'.tr()
        : 'home.proxy_badge_off'.tr();

    final batteryAsync = ref.watch(batteryOptimizationIgnoredProvider);
    final batteryChecking = batteryAsync.isLoading;
    final batteryAllowed = !batteryChecking && batteryAsync.value == true;

    return BrickSceneBackground(
      state: isConnected ? BrickOrbState.connected : BrickOrbState.disconnected,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: _header(
          title: 'settings.title'.tr(),
          status: statusText,
          badge: stateBadge,
          accent: accent,
          isDark: Theme.of(context).brightness == Brightness.dark,
        ),
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: BrickSpacing.maxReadableWidth,
              ),
              child: SingleChildScrollView(
                // The floating dock overlays the body (`extendBody`), so this
                // inset keeps the footer reachable.
                padding: EdgeInsets.fromLTRB(
                  BrickSpacing.md,
                  BrickSpacing.xs,
                  BrickSpacing.md,
                  MediaQuery.paddingOf(context).bottom + BrickSpacing.xl,
                ),
                child: Column(
                  children: <Widget>[
                    _sectionHeader(
                      title: 'settings.section_connection'.tr(),
                      icon: BrickIcons.security,
                      accent: accent,
                      isFirst: true,
                    ),
                    BrickSurfaceCard(
                      accent: accent.accent,
                      child: Column(
                        children: <Widget>[
                          _SwitchRow(
                            key: const ValueKey<String>(
                              'settings_auto_reconnect_tile',
                            ),
                            icon: BrickIcons.autorenew,
                            title: 'settings.auto_reconnect'.tr(),
                            subtitle: 'settings.auto_reconnect_subtitle'.tr(),
                            value: ref.watch(autoReconnectEnabledProvider),
                            accent: accent,
                            onChanged: (value) {
                              // Preference feedback only: the tunnel state
                              // stays owned by the engine.
                              unawaited(HapticFeedback.selectionClick());
                              unawaited(
                                ref
                                    .read(autoReconnectEnabledProvider.notifier)
                                    .setEnabled(enabled: value),
                              );
                            },
                          ),
                          const Divider(height: 1),
                          _SwitchRow(
                            key: const ValueKey<String>(
                              'settings_kill_switch_tile',
                            ),
                            icon: BrickIcons.gppGood,
                            title: 'settings.kill_switch'.tr(),
                            subtitle: 'settings.kill_switch_subtitle'.tr(),
                            value: ref.watch(killSwitchEnabledProvider),
                            accent: accent,
                            onChanged: (value) {
                              unawaited(HapticFeedback.selectionClick());
                              unawaited(
                                ref
                                    .read(killSwitchEnabledProvider.notifier)
                                    .setEnabled(enabled: value),
                              );
                            },
                          ),
                          const Divider(height: 1),
                          _BatteryRow(
                            key: const ValueKey<String>(
                              'settings_battery_optimization_tile',
                            ),
                            checking: batteryChecking,
                            allowed: batteryAllowed,
                            accent: accent,
                            onTap: batteryChecking
                                ? null
                                : () {
                                    unawaited(HapticFeedback.selectionClick());
                                    final notifier = ref.read(
                                      batteryOptimizationIgnoredProvider
                                          .notifier,
                                    );
                                    if (batteryAllowed) {
                                      unawaited(notifier.openSettings());
                                    } else {
                                      unawaited(notifier.requestExemption());
                                    }
                                  },
                          ),
                        ],
                      ),
                    ),
                    _sectionHeader(
                      title: 'settings.section_appearance'.tr(),
                      icon: BrickIcons.palette,
                      accent: accent,
                    ),
                    BrickSurfaceCard(
                      child: Column(
                        children: <Widget>[
                          _SettingsRow(
                            key: const ValueKey<String>('settings_theme_tile'),
                            icon: BrickIcons.contrast,
                            title: 'settings.theme'.tr(),
                            subtitle: themeSubtitle,
                            accent: accent,
                            trailing: const _Chevron(),
                            onTap: () => _showThemeSheet(
                              context,
                              ref,
                              live: isConnected,
                            ),
                          ),
                          const Divider(height: 1),
                          _SettingsRow(
                            key: const ValueKey<String>(
                              'settings_language_tile',
                            ),
                            icon: BrickIcons.translate,
                            title: 'settings.language'.tr(),
                            subtitle: langSubtitle,
                            accent: accent,
                            trailing: const _Chevron(),
                            onTap: () => _showLanguageSheet(
                              context,
                              ref,
                              live: isConnected,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _sectionHeader(
                      title: 'settings.section_diagnostics'.tr(),
                      icon: BrickIcons.insights,
                      accent: accent,
                    ),
                    BrickSurfaceCard(
                      child: Column(
                        children: <Widget>[
                          _SettingsRow(
                            key: const ValueKey<String>(
                              'settings_live_logs_tile',
                            ),
                            icon: BrickIcons.terminal,
                            title: 'settings.live_logs'.tr(),
                            subtitle: 'settings.live_logs_subtitle'.tr(),
                            accent: accent,
                            trailing: const _Chevron(),
                            onTap: () => context.go('/settings/logs'),
                          ),
                          const Divider(height: 1),
                          _SettingsRow(
                            key: const ValueKey<String>(
                              'settings_anonymous_probe_tile',
                            ),
                            icon: BrickIcons.speed,
                            title: 'settings.anonymous_probe'.tr(),
                            subtitle: 'settings.anonymous_probe_short'.tr(),
                            accent: accent,
                            trailing: BrickSheetSwitch(
                              value: ref.watch(
                                anonymousProbeReportingEnabledProvider,
                              ),
                              accent: accent.accent,
                              onChanged: (value) {
                                // Opt-in only: nothing is buffered or sent
                                // until this switch is on and a collector is
                                // compiled in.
                                unawaited(HapticFeedback.selectionClick());
                                final notifier = ref.read(
                                  anonymousProbeReportingEnabledProvider
                                      .notifier,
                                );
                                unawaited(notifier.setEnabled(enabled: value));
                              },
                            ),
                            onTap: () => _showAnonymousProbeSheet(
                              context,
                              live: isConnected,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _sectionHeader(
                      title: 'settings.section_about'.tr(),
                      icon: BrickIcons.info,
                      accent: accent,
                    ),
                    BrickSurfaceCard(
                      child: Column(
                        children: <Widget>[
                          _SettingsRow(
                            key: const ValueKey<String>(
                              'settings_privacy_policy_tile',
                            ),
                            icon: BrickIcons.privacyTip,
                            title: 'settings.privacy_policy'.tr(),
                            subtitle: 'settings.privacy_policy_subtitle'.tr(),
                            accent: accent,
                            trailing: const _Chevron(),
                            onTap: () => _showPrivacyPolicySheet(
                              context,
                              live: isConnected,
                            ),
                          ),
                          const Divider(height: 1),
                          _SettingsRow(
                            key: const ValueKey<String>(
                              'settings_license_tile',
                            ),
                            icon: BrickIcons.gavel,
                            title: 'settings.open_source_license'.tr(),
                            subtitle: 'settings.open_source_license_subtitle'
                                .tr(),
                            accent: accent,
                            trailing: const _Chevron(),
                            onTap: () => _showLicenseDialog(
                              context,
                              live: isConnected,
                              version: appVersion,
                            ),
                          ),
                          const Divider(height: 1),
                          _SettingsRow(
                            key: const ValueKey<String>(
                              'settings_check_for_updates_tile',
                            ),
                            icon: BrickIcons.refresh,
                            title: 'updater.check_for_updates'.tr(),
                            subtitle: updateStateSubtitle(updateState),
                            accent: accent,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                if (updateStateHasBadge(updateState)) ...[
                                  BrickStatusDot(
                                    key: const ValueKey<String>(
                                      'settings_check_for_updates_badge',
                                    ),
                                    color: accent.accent,
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                const _Chevron(),
                              ],
                            ),
                            onTap: () => unawaited(
                              _checkForUpdates(context, ref, updateState),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: BrickSpacing.lg),
                    _FooterMark(version: appVersion, accent: accent),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _checkForUpdates(
    BuildContext context,
    WidgetRef ref,
    UpdateState state,
  ) async {
    if (updateStateOpensSheet(state)) {
      await showUpdateSheet(context);
      return;
    }
    await ref.read(updateControllerProvider.notifier).check(force: true);
    if (!context.mounted) return;
    final next = ref.read(updateControllerProvider);
    if (next is UpdateFailed) {
      AppFeedback.showError(
        context,
        ErrorMapper.mapToUserMessage(next.failure),
      );
    }
  }

  PreferredSizeWidget _header({
    required String title,
    required String status,
    required String badge,
    required _StateAccent accent,
    required bool isDark,
  }) {
    return AppBar(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      // A transparent AppBar makes Flutter estimate the overlay from the
      // transparent (black) fill; pin it to the active theme instead so the
      // status-bar icons stay readable in light mode.
      systemOverlayStyle:
          (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarDividerColor: Colors.transparent,
                systemNavigationBarIconBrightness: isDark
                    ? Brightness.light
                    : Brightness.dark,
              ),
      toolbarHeight: _headerHeight,
      titleSpacing: 20,
      automaticallyImplyLeading: false,
      title: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: _HeaderTitle(title: title, status: status, accent: accent),
      ),
      actions: <Widget>[
        Padding(
          padding: const EdgeInsetsDirectional.only(end: 20),
          child: Center(
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: BrickSheetBadge(
                key: const ValueKey<String>('settings_state_badge'),
                label: badge,
                accent: accent.accent,
                accentFg: accent.accentFg,
                minHeight: 22,
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                letterSpacing: 0.5,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _sectionHeader({
    required String title,
    required IconData icon,
    required _StateAccent accent,
    bool isFirst = false,
  }) {
    return Padding(
      padding: EdgeInsets.only(
        top: isFirst ? BrickSpacing.xs : BrickSpacing.lg,
        bottom: BrickSpacing.xs,
      ),
      child: BrickSectionHeader(
        title: title,
        icon: icon,
        iconColor: accent.accentFg,
        mono: true,
      ),
    );
  }

  void _showThemeSheet(
    BuildContext context,
    WidgetRef ref, {
    required bool live,
  }) {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) {
          final accent = _StateAccent.resolve(sheetContext, live: live);
          final activeMode = ref.read(themeModeProvider);
          void select(ThemeMode mode) {
            unawaited(ref.read(themeModeProvider.notifier).setThemeMode(mode));
            Navigator.of(sheetContext).pop();
          }

          return _SettingsSheet(
            alignKey: const ValueKey<String>('settings_theme_sheet'),
            accent: accent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _SheetHeader(
                  icon: BrickIcons.contrast,
                  title: 'settings.theme'.tr(),
                  accent: accent,
                ),
                const SizedBox(height: 14),
                _SheetGroup(
                  children: <Widget>[
                    _ChoiceOption(
                      key: const ValueKey<String>(
                        'settings_theme_option_system',
                      ),
                      leading: _ThemeSwatch(
                        mode: ThemeMode.system,
                        accent: accent,
                        selected: activeMode == ThemeMode.system,
                      ),
                      title: 'settings.theme_system'.tr(),
                      subtitle: 'settings.theme_sheet_sub_system'.tr(),
                      selected: activeMode == ThemeMode.system,
                      accent: accent,
                      selectedDotKey: const ValueKey<String>(
                        'settings_theme_option_system_selected',
                      ),
                      onTap: () => select(ThemeMode.system),
                    ),
                    const Divider(height: 1),
                    _ChoiceOption(
                      key: const ValueKey<String>(
                        'settings_theme_option_light',
                      ),
                      leading: _ThemeSwatch(
                        mode: ThemeMode.light,
                        accent: accent,
                        selected: activeMode == ThemeMode.light,
                      ),
                      title: 'settings.theme_light'.tr(),
                      subtitle: 'settings.theme_sheet_sub_light'.tr(),
                      selected: activeMode == ThemeMode.light,
                      accent: accent,
                      selectedDotKey: const ValueKey<String>(
                        'settings_theme_option_light_selected',
                      ),
                      onTap: () => select(ThemeMode.light),
                    ),
                    const Divider(height: 1),
                    _ChoiceOption(
                      key: const ValueKey<String>('settings_theme_option_dark'),
                      leading: _ThemeSwatch(
                        mode: ThemeMode.dark,
                        accent: accent,
                        selected: activeMode == ThemeMode.dark,
                      ),
                      title: 'settings.theme_dark'.tr(),
                      subtitle: 'settings.theme_sheet_sub_dark'.tr(),
                      selected: activeMode == ThemeMode.dark,
                      accent: accent,
                      selectedDotKey: const ValueKey<String>(
                        'settings_theme_option_dark_selected',
                      ),
                      onTap: () => select(ThemeMode.dark),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showLanguageSheet(
    BuildContext context,
    WidgetRef ref, {
    required bool live,
  }) {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) {
          final accent = _StateAccent.resolve(sheetContext, live: live);
          final activeLocale = ref.read(localeProvider) ?? sheetContext.locale;
          void select(Locale locale) {
            unawaited(ref.read(localeProvider.notifier).setLocale(locale));
            unawaited(context.setLocale(locale));
            Navigator.of(sheetContext).pop();
          }

          final english = activeLocale.languageCode == 'en';
          final persian = activeLocale.languageCode == 'fa';

          return _SettingsSheet(
            alignKey: const ValueKey<String>('settings_language_sheet'),
            accent: accent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _SheetHeader(
                  icon: BrickIcons.translate,
                  title: 'settings.language'.tr(),
                  accent: accent,
                ),
                const SizedBox(height: 14),
                _SheetGroup(
                  children: <Widget>[
                    _ChoiceOption(
                      key: const ValueKey<String>(
                        'settings_language_option_en',
                      ),
                      leading: _LangBadge(
                        label: 'EN',
                        accent: accent,
                        selected: english,
                      ),
                      title: 'settings.lang_en'.tr(),
                      subtitle: 'settings.lang_en_subtitle'.tr(),
                      selected: english,
                      accent: accent,
                      selectedDotKey: const ValueKey<String>(
                        'settings_language_option_en_selected',
                      ),
                      onTap: () => select(const Locale('en')),
                    ),
                    const Divider(height: 1),
                    _ChoiceOption(
                      key: const ValueKey<String>(
                        'settings_language_option_fa',
                      ),
                      leading: _LangBadge(
                        label: 'فا',
                        isPersian: true,
                        accent: accent,
                        selected: persian,
                      ),
                      title: 'settings.lang_fa'.tr(),
                      subtitle: 'settings.lang_fa_subtitle'.tr(),
                      selected: persian,
                      accent: accent,
                      selectedDotKey: const ValueKey<String>(
                        'settings_language_option_fa_selected',
                      ),
                      onTap: () => select(const Locale('fa')),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showPrivacyPolicySheet(BuildContext context, {required bool live}) {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) {
          final colors = sheetContext.brickColors;
          final accent = _StateAccent.resolve(sheetContext, live: live);

          return _SettingsSheet(
            alignKey: const ValueKey<String>('settings_privacy_policy_sheet'),
            accent: accent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _SheetHeader(
                  icon: BrickIcons.privacyTip,
                  title: 'settings.privacy_policy'.tr(),
                  accent: accent,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    _PrivacyChip(label: 'settings.privacy_chip_no_ads'.tr()),
                    _PrivacyChip(
                      label: 'settings.privacy_chip_no_trackers'.tr(),
                    ),
                    _PrivacyChip(
                      label: 'settings.privacy_chip_no_analytics'.tr(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'settings.privacy_policy_body'.tr(),
                  style: BrickTypography.uiStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    color: colors.textSecondary,
                    height: 1.95,
                  ),
                ),
                const SizedBox(height: 16),
                _AccentButton(
                  buttonKey: const ValueKey<String>(
                    'settings_privacy_policy_close_button',
                  ),
                  label: 'settings.close'.tr(),
                  accent: accent,
                  onPressed: () => Navigator.of(sheetContext).pop(),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showAnonymousProbeSheet(BuildContext context, {required bool live}) {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) {
          final colors = sheetContext.brickColors;
          final isDark = Theme.of(sheetContext).brightness == Brightness.dark;
          final accent = _StateAccent.resolve(sheetContext, live: live);
          final okColor = isDark
              ? const Color(0xFF7FE8C4)
              : colors.stateConnected;
          final badColor = brickAccentInk(colors, colors.stateError, isDark);

          return _SettingsSheet(
            alignKey: const ValueKey<String>('settings_anonymous_probe_sheet'),
            accent: accent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _SheetHeader(
                  icon: BrickIcons.speed,
                  title: 'settings.anonymous_probe'.tr(),
                  accent: accent,
                ),
                const SizedBox(height: 10),
                Text(
                  'settings.anonymous_sheet_lead'.tr(),
                  style: BrickTypography.uiStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    color: colors.textSecondary,
                    height: 1.8,
                  ),
                ),
                _ListCaption(label: 'settings.anonymous_sent_caption'.tr()),
                _InfoItem(
                  icon: BrickIcons.check,
                  color: okColor,
                  label: 'settings.anonymous_sent_reachability'.tr(),
                ),
                _InfoItem(
                  icon: BrickIcons.check,
                  color: okColor,
                  label: 'settings.anonymous_sent_latency'.tr(),
                ),
                _InfoItem(
                  icon: BrickIcons.check,
                  color: okColor,
                  label: 'settings.anonymous_sent_network_class'.tr(),
                ),
                _InfoItem(
                  icon: BrickIcons.check,
                  color: okColor,
                  label: 'settings.anonymous_sent_timestamp'.tr(),
                ),
                _ListCaption(label: 'settings.anonymous_never_caption'.tr()),
                _InfoItem(
                  icon: BrickIcons.close,
                  color: badColor,
                  label: 'settings.anonymous_never_ip'.tr(),
                ),
                _InfoItem(
                  icon: BrickIcons.close,
                  color: badColor,
                  label: 'settings.anonymous_never_browsing'.tr(),
                ),
                _InfoItem(
                  icon: BrickIcons.close,
                  color: badColor,
                  label: 'settings.anonymous_never_device_ids'.tr(),
                ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    'settings.anonymous_sheet_note'.tr(),
                    style: BrickTypography.uiStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: colors.textMuted,
                      height: 1.7,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                _AccentButton(
                  buttonKey: const ValueKey<String>(
                    'settings_anonymous_probe_close_button',
                  ),
                  label: 'settings.close'.tr(),
                  accent: accent,
                  onPressed: () => Navigator.of(sheetContext).pop(),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showLicenseDialog(
    BuildContext context, {
    required bool live,
    required String version,
  }) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (dialogContext) {
          final accent = _StateAccent.resolve(dialogContext, live: live);

          return Dialog(
            key: const ValueKey<String>('settings_license_dialog'),
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            insetPadding: const EdgeInsets.symmetric(horizontal: 26),
            child: _LicenseDialog(
              accent: accent,
              version: version,
              onClose: () => Navigator.of(dialogContext).pop(),
              onViewLicenses: () {
                Navigator.of(dialogContext).pop();
                showLicensePage(
                  context: context,
                  useRootNavigator: true,
                  applicationName: 'app_title'.tr(),
                  applicationVersion: version,
                  applicationLegalese: _appLicense,
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// State-driven accent tokens: ember while the VPN is off, green while it is
/// connected — the same treatment as the Proxy card and Proxy Sharing sheet.
@immutable
class _StateAccent {
  const _StateAccent({
    required this.accent,
    required this.accentFg,
    required this.fillInk,
    required this.live,
  });

  factory _StateAccent.resolve(BuildContext context, {required bool live}) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = live ? colors.stateConnected : colors.brandBrick;
    return _StateAccent(
      accent: accent,
      accentFg: brickAccentInk(colors, accent, isDark),
      fillInk: isDark
          ? (live ? BrickOrbState.connected.visual.ink : colors.onAccent)
          : colors.onAccent,
      live: live,
    );
  }

  /// Dominant accent for icons, dots, switches and primary fills.
  final Color accent;

  /// Contrast-safe accent ink for small accent text and glyphs.
  final Color accentFg;

  /// Ink for text on top of an [accent] fill.
  final Color fillInk;

  /// Whether the VPN is connected.
  final bool live;
}

/// Header title with the connection status line under it.
class _HeaderTitle extends StatelessWidget {
  const _HeaderTitle({
    required this.title,
    required this.status,
    required this.accent,
  });

  final String title;
  final String status;
  final _StateAccent accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final motion = reduceMotion ? Duration.zero : BrickMotion.accent;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: BrickTypography.uiStyle(
            fontSize: 21,
            fontWeight: FontWeight.w700,
            color: colors.textPrimary,
            height: 1.2,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: <Widget>[
            AnimatedContainer(
              duration: motion,
              curve: BrickMotion.curveStandard,
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent.accent,
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: accent.accent.withValues(alpha: 0.20),
                    spreadRadius: 3,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                status,
                key: const ValueKey<String>('settings_connection_status'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BrickTypography.uiStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: accent.live ? accent.accentFg : colors.textMuted,
                  height: 1.25,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// A single settings row: state-tinted squircle icon, title, subtitle and
/// trailing widget.
class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    this.subtitleTrailing,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final _StateAccent accent;

  /// Optional widget rendered under the subtitle inside the text column.
  ///
  /// Used by the Battery Optimization row at large text scales so the status
  /// pill can move below the copy instead of squeezing it off the row.
  final Widget? subtitleTrailing;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;

    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 66),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: <Widget>[
            _SquircleIcon(icon: icon, accent: accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    title,
                    style: BrickTypography.uiStyle(
                      fontSize: BrickTypography.sizeBody,
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                      height: 1.35,
                      letterSpacing: -0.1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: BrickTypography.uiStyle(
                      fontSize: BrickTypography.sizeLabel,
                      fontWeight: FontWeight.w500,
                      color: colors.textMuted,
                      height: 1.55,
                    ),
                  ),
                  if (subtitleTrailing != null) ...<Widget>[
                    const SizedBox(height: 6),
                    subtitleTrailing!,
                  ],
                ],
              ),
            ),
            if (trailing != null) ...<Widget>[
              const SizedBox(width: 12),
              trailing!,
            ],
          ],
        ),
      ),
    );

    if (onTap == null) return content;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(onTap: onTap, child: content),
    );
  }
}

/// A row whose whole surface toggles a switch preference.
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.accent,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final _StateAccent accent;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: _SettingsRow(
        icon: icon,
        title: title,
        subtitle: subtitle,
        accent: accent,
        onTap: () => onChanged(!value),
        trailing: BrickSheetSwitch(
          value: value,
          accent: accent.accent,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// Battery Optimization row: a compact status pill + chevron instead of a
/// switch, because the real state lives in Android's system settings.
class _BatteryRow extends StatelessWidget {
  const _BatteryRow({
    super.key,
    required this.checking,
    required this.allowed,
    required this.accent,
    this.onTap,
  });

  final bool checking;
  final bool allowed;
  final _StateAccent accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final String subtitle;
    final _StatusPill pill;
    if (checking) {
      subtitle = 'settings.battery_optimization_status_checking'.tr();
      pill = _StatusPill(
        label: 'settings.battery_pill_checking'.tr(),
        foreground: colors.textSecondary,
        background: colors.textMuted.withValues(alpha: isDark ? 0.12 : 0.10),
        border: colors.textMuted.withValues(alpha: isDark ? 0.28 : 0.22),
        leading: Icon(BrickIcons.sync, size: 12, color: colors.textSecondary),
      );
    } else if (allowed) {
      final okColor = isDark ? const Color(0xFF7FE8C4) : colors.stateConnected;
      subtitle = 'settings.battery_optimization_unrestricted'.tr();
      pill = _StatusPill(
        label: 'settings.battery_pill_allowed'.tr(),
        foreground: okColor,
        background: colors.stateConnected.withValues(
          alpha: isDark ? 0.15 : 0.10,
        ),
        border: colors.stateConnected.withValues(alpha: isDark ? 0.34 : 0.28),
        leading: Icon(BrickIcons.check, size: 12, color: okColor),
      );
    } else {
      final warnColor = isDark
          ? const Color(0xFFFF9F9F)
          : const Color(0xFFB91C1C);
      subtitle = 'settings.battery_optimization_optimized'.tr();
      pill = _StatusPill(
        label: 'settings.battery_pill_not_allowed'.tr(),
        foreground: warnColor,
        background: colors.stateError.withValues(alpha: isDark ? 0.14 : 0.10),
        border: colors.stateError.withValues(alpha: isDark ? 0.32 : 0.28),
        leading: Container(
          width: 5,
          height: 5,
          decoration: BoxDecoration(shape: BoxShape.circle, color: warnColor),
        ),
      );
    }

    // At large text scales the pill + chevron would squeeze the title column
    // to zero width on narrow phones, so the pill moves under the subtitle.
    final stackPill = MediaQuery.textScalerOf(context).scale(10) > 13;
    final statusPill = stackPill
        ? _StatusPill(
            label: pill.label,
            foreground: pill.foreground,
            background: pill.background,
            border: pill.border,
            leading: pill.leading,
            flexibleLabel: true,
          )
        : pill;

    return _SettingsRow(
      icon: BrickIcons.batterySaver,
      title: 'settings.battery_optimization'.tr(),
      subtitle: subtitle,
      accent: accent,
      subtitleTrailing: stackPill ? statusPill : null,
      trailing: stackPill
          ? const _Chevron()
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                statusPill,
                const SizedBox(width: 8),
                const _Chevron(),
              ],
            ),
      onTap: onTap,
    );
  }
}

/// Compact tinted status pill used by the Battery Optimization row.
class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.foreground,
    required this.background,
    required this.border,
    this.leading,
    this.flexibleLabel = false,
  });

  final String label;
  final Color foreground;
  final Color background;
  final Color border;
  final Widget? leading;

  /// When true the label ellipsizes inside a bounded width (stacked layout).
  final bool flexibleLabel;

  @override
  Widget build(BuildContext context) {
    final labelText = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: BrickTypography.uiStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: foreground,
        height: 1.1,
      ),
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(BrickRadius.pill),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (leading != null) ...<Widget>[leading!, const SizedBox(width: 4)],
          if (flexibleLabel) Flexible(child: labelText) else labelText,
        ],
      ),
    );
  }
}

/// State-tinted squircle used as the leading affordance of rows and sheets.
class _SquircleIcon extends StatelessWidget {
  const _SquircleIcon({required this.icon, required this.accent});

  final IconData icon;
  final _StateAccent accent;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedContainer(
      duration: reduceMotion ? Duration.zero : BrickMotion.accent,
      curve: BrickMotion.curveStandard,
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: accent.accent.withValues(alpha: isDark ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: accent.accent.withValues(alpha: isDark ? 0.34 : 0.28),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: accent.accent.withValues(alpha: 0.07),
            spreadRadius: 4,
          ),
        ],
      ),
      child: Center(child: Icon(icon, size: 20, color: accent.accentFg)),
    );
  }
}

/// Direction-aware trailing chevron.
class _Chevron extends StatelessWidget {
  const _Chevron();

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final icon = Icon(
      BrickIcons.chevronRight,
      size: 18,
      color: colors.textMuted.withValues(alpha: 0.75),
    );
    if (Directionality.of(context) == ui.TextDirection.ltr) return icon;
    return Transform.flip(flipX: true, child: icon);
  }
}

/// Quiet colophon: license mark flanked by state-accent dots, version pill
/// below.
class _FooterMark extends StatelessWidget {
  const _FooterMark({required this.version, required this.accent});

  final String version;
  final _StateAccent accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final dot = Container(
      width: 5,
      height: 5,
      decoration: BoxDecoration(
        color: accent.accent,
        borderRadius: BorderRadius.circular(1.5),
      ),
    );

    return Column(
      children: <Widget>[
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              dot,
              const SizedBox(width: 8),
              Text(
                'settings.footer_mark'.tr(),
                style: BrickTypography.monoCaption(color: colors.textMuted)
                    .copyWith(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 1.4,
                      height: 1.2,
                    ),
              ),
              const SizedBox(width: 8),
              dot,
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          key: const ValueKey<String>('settings_version_tile'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: colors.surfaceElevated,
            borderRadius: BorderRadius.circular(BrickRadius.pill),
            border: Border.all(color: colors.glassBorder),
          ),
          child: Text(
            'v$version',
            style: BrickTypography.monoLog(color: colors.textMuted)
                .copyWith(fontSize: 10, fontWeight: FontWeight.w500, height: 1),
          ),
        ),
      ],
    );
  }
}

/// Shared bottom-sheet shell: the Proxy Sharing sheet surface (rounded top,
/// gradient with a state-tinted glow, handle) with a 18dp bottom inset.
class _SettingsSheet extends StatelessWidget {
  const _SettingsSheet({
    required this.child,
    required this.accent,
    this.alignKey,
  });

  final Widget child;
  final _StateAccent accent;
  final Key? alignKey;

  @override
  Widget build(BuildContext context) {
    return BrickSheetShell(
      alignKey: alignKey,
      accent: accent.accent,
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
      child: child,
    );
  }
}

/// Sheet title row: state-tinted squircle icon, 17pt title and a round close
/// button.
class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.icon,
    required this.title,
    required this.accent,
  });

  final IconData icon;
  final String title;
  final _StateAccent accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    return Row(
      children: <Widget>[
        _SquircleIcon(icon: icon, accent: accent),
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
        BrickSheetCloseButton(tooltip: 'settings.close'.tr()),
      ],
    );
  }
}

/// Grouped card hosting the sheet's selectable rows.
class _SheetGroup extends StatelessWidget {
  const _SheetGroup({required this.children});

  final List<Widget> children;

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
          colors: <Color>[colors.surface, colors.surfaceElevated],
        ),
        border: Border.all(color: colors.glassBorder),
        boxShadow: brickCardShadow(
          colors: colors,
          accent: colors.brandBrick,
          active: false,
          isDark: isDark,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// Selectable sheet row with a visual leading swatch and accent radio ring.
class _ChoiceOption extends StatelessWidget {
  const _ChoiceOption({
    super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.selectedDotKey,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final bool selected;
  final _StateAccent accent;
  final VoidCallback onTap;
  final Key? selectedDotKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final radius = BorderRadius.circular(14);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: <Widget>[
                leading,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title,
                        style: BrickTypography.uiStyle(
                          fontSize: BrickTypography.sizeBody,
                          fontWeight: FontWeight.w700,
                          color: selected
                              ? accent.accentFg
                              : colors.textPrimary,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: BrickTypography.uiStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: colors.textMuted,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _RadioRing(
                  selected: selected,
                  accent: accent,
                  dotKey: selectedDotKey,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Radio ring with an accent halo and filled dot when selected.
class _RadioRing extends StatelessWidget {
  const _RadioRing({required this.selected, required this.accent, this.dotKey});

  final bool selected;
  final _StateAccent accent;
  final Key? dotKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? accent.accent : colors.textMuted,
          width: selected ? 2 : 1.5,
        ),
        boxShadow: selected
            ? <BoxShadow>[
                BoxShadow(
                  color: accent.accent.withValues(alpha: 0.14),
                  spreadRadius: 3,
                ),
              ]
            : null,
      ),
      child: selected
          ? Center(
              child: Container(
                key: dotKey,
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.accent,
                ),
              ),
            )
          : null,
    );
  }
}

/// Miniature theme preview swatch used by the Theme sheet options.
class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({
    required this.mode,
    required this.accent,
    required this.selected,
  });

  final ThemeMode mode;
  final _StateAccent accent;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const darkTop = Color(0xFF25252F);
    const darkBottom = Color(0xFF16161A);
    const lightTop = Color(0xFFFFFFFF);
    const lightBottom = Color(0xFFF4F5F7);

    final Gradient gradient = switch (mode) {
      ThemeMode.dark => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[darkTop, darkBottom],
      ),
      ThemeMode.light => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[lightTop, lightBottom],
      ),
      ThemeMode.system => const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[darkTop, darkTop, lightTop, lightTop],
        stops: <double>[0, 0.5, 0.5, 1],
      ),
    };
    final cardColor = switch (mode) {
      ThemeMode.dark => const Color(0x24FFFFFF),
      ThemeMode.light => const Color(0xFFFFFFFF),
      ThemeMode.system => const Color(0x59FFFFFF),
    };
    final cardShadow = mode == ThemeMode.light;

    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(BrickRadius.md),
        border: Border.all(
          color: selected
              ? accent.accent.withValues(alpha: isDark ? 0.34 : 0.28)
              : colors.glassBorder,
        ),
        boxShadow: selected
            ? <BoxShadow>[
                BoxShadow(
                  color: accent.accent.withValues(alpha: 0.12),
                  spreadRadius: 3,
                ),
              ]
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: DecoratedBox(decoration: BoxDecoration(gradient: gradient)),
          ),
          Positioned(
            left: 8,
            right: 8,
            top: 11,
            child: Container(
              height: 12,
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(4),
                boxShadow: cardShadow
                    ? const <BoxShadow>[
                        BoxShadow(
                          color: Color(0x1F0F172A),
                          blurRadius: 2,
                          offset: Offset(0, 1),
                        ),
                      ]
                    : null,
              ),
            ),
          ),
          Positioned(
            left: 8,
            top: 28,
            child: Container(
              width: 12,
              height: 4,
              decoration: BoxDecoration(
                color: accent.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Language code badge used by the Language sheet options.
class _LangBadge extends StatelessWidget {
  const _LangBadge({
    required this.label,
    required this.accent,
    required this.selected,
    this.isPersian = false,
  });

  final String label;
  final _StateAccent accent;
  final bool selected;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: accent.accent.withValues(alpha: isDark ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(BrickRadius.md),
        border: Border.all(
          color: accent.accent.withValues(alpha: isDark ? 0.34 : 0.28),
        ),
        boxShadow: selected
            ? <BoxShadow>[
                BoxShadow(
                  color: accent.accent.withValues(alpha: 0.12),
                  spreadRadius: 3,
                ),
              ]
            : null,
      ),
      child: Text(
        label,
        style: isPersian
            ? BrickTypography.uiStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: accent.accentFg,
                height: 1.2,
              )
            : BrickTypography.monoLog(color: accent.accentFg)
                  .copyWith(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Small green reassurance chip used at the top of the privacy sheet.
class _PrivacyChip extends StatelessWidget {
  const _PrivacyChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = isDark ? const Color(0xFF7FE8C4) : colors.stateConnected;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: colors.stateConnected.withValues(alpha: isDark ? 0.15 : 0.10),
        borderRadius: BorderRadius.circular(BrickRadius.pill),
        border: Border.all(
          color: colors.stateConnected.withValues(alpha: isDark ? 0.34 : 0.28),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(BrickIcons.check, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: BrickTypography.uiStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: fg,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// Uppercase mono caption above the anonymous-diagnostics lists.
class _ListCaption extends StatelessWidget {
  const _ListCaption({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isFa = context.locale.languageCode == 'fa';
    return Padding(
      padding: const EdgeInsets.only(top: 14, left: 2, right: 2, bottom: 4),
      child: Text(
        isFa ? label : label.toUpperCase(),
        style: isFa
            ? BrickTypography.uiStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: colors.textMuted,
                height: 1.4,
              )
            : BrickTypography.monoCaption(color: colors.textMuted).copyWith(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
      ),
    );
  }
}

/// One row inside the anonymous-diagnostics "sent / never sent" lists.
class _InfoItem extends StatelessWidget {
  const _InfoItem({
    required this.icon,
    required this.color,
    required this.label,
  });

  final IconData icon;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: colors.controlSurface.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.glassBorder),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              label,
              style: BrickTypography.uiStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: colors.textPrimary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Primary sheet capsule: state-accent fill with contrast ink, 50dp tall and
/// 18dp rounded — the Settings counterpart of the Proxy Sharing Done capsule.
class _AccentButton extends StatelessWidget {
  const _AccentButton({
    this.buttonKey,
    required this.label,
    required this.accent,
    required this.onPressed,
  });

  final Key? buttonKey;
  final String label;
  final _StateAccent accent;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: accent.accent.withValues(alpha: 0.20),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: FilledButton(
        key: buttonKey,
        style: FilledButton.styleFrom(
          backgroundColor: accent.accent,
          foregroundColor: accent.fillInk,
          minimumSize: const Size.fromHeight(50),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          textStyle: BrickTypography.uiStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: accent.fillInk,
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
}

/// Open-Source License dialog: gradient card with the app/license group and
/// Close + View Open-Source Notices actions.
class _LicenseDialog extends StatelessWidget {
  const _LicenseDialog({
    required this.accent,
    required this.version,
    required this.onClose,
    required this.onViewLicenses,
  });

  final _StateAccent accent;
  final String version;
  final VoidCallback onClose;
  final VoidCallback onViewLicenses;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return BrickSheetSurface(
      accent: accent.accent,
      borderRadius: BorderRadius.circular(26),
      boxShadow: BrickSheetSurface.dialogShadow(isDark: isDark),
      padding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                _SquircleIcon(icon: BrickIcons.gavel, accent: accent),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    'settings.open_source_license'.tr(),
                    style: BrickTypography.uiStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                      height: 1.25,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[colors.surface, colors.surfaceElevated],
                ),
                border: Border.all(color: colors.glassBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    'app_title'.tr(),
                    style: BrickTypography.uiStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    version,
                    style: BrickTypography.monoLog(color: colors.textMuted)
                        .copyWith(fontWeight: FontWeight.w500, fontSize: 11),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _appLicense,
                    style: BrickTypography.uiStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w400,
                      color: colors.textSecondary,
                      height: 1.75,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 15),
                      backgroundColor: colors.controlSurface,
                      foregroundColor: colors.textSecondary,
                      side: BorderSide(color: colors.glassBorder),
                      textStyle: BrickTypography.uiStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: colors.textSecondary,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: onClose,
                    child: Text('settings.close'.tr()),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey<String>(
                        'settings_view_licenses_button',
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: accent.accent,
                        foregroundColor: accent.fillInk,
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        textStyle: BrickTypography.uiStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: accent.fillInk,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: onViewLicenses,
                      child: Text(
                        'settings.view_licenses'.tr(),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
