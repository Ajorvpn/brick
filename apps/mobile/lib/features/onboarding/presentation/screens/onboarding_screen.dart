// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:core_vpn_engine/core_vpn_engine.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/platform/battery_optimization_service.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/core/providers/vpn_engine_provider.dart';
import 'package:ui_theme/ui_theme.dart';

/// First-run "First Light" onboarding: three short steps with one decision
/// each — language (instant), appearance (theme + optional anonymous server
/// health), and readiness (optional VPN permission and battery shortcut).
///
/// Each step carries its own accent (ember -> amber -> emerald); the whole
/// surface, progress bar and primary action animate to the active accent, and
/// changing the theme or language takes effect immediately across the app.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  static const int _pageCount = 3;

  static const List<Color> _darkAccents = <Color>[
    Color(0xFFE67457),
    Color(0xFFF59E0B),
    Color(0xFF10B981),
  ];
  static const List<Color> _lightAccents = <Color>[
    Color(0xFFB5432A),
    Color(0xFFB45309),
    Color(0xFF047857),
  ];

  final PageController _pageController = PageController();
  int _currentPage = 0;
  bool _isCompleting = false;
  bool _vpnGranted = false;
  bool _vpnRequesting = false;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Color _accentFor(int step, bool isDark) {
    final accents = isDark ? _darkAccents : _lightAccents;
    return accents[step.clamp(0, _pageCount - 1)];
  }

  /// Persists completion, then leaves onboarding. Guarded so a double tap can
  /// never write twice or navigate twice.
  Future<void> _completeOnboarding() async {
    if (_isCompleting) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _isCompleting = true);
    try {
      await ref.read(onboardingCompletedProvider.notifier).markCompleted();
    } catch (_) {
      if (mounted) setState(() => _isCompleting = false);
      rethrow;
    }
    if (!mounted) return;
    context.go('/');
  }

  void _goToPage(int index) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(index);
      return;
    }
    _pageController.animateToPage(
      index,
      duration: BrickMotion.standard,
      curve: BrickMotion.curveStandard,
    );
  }

  Future<void> _allowVpn() async {
    if (_vpnRequesting) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _vpnRequesting = true);
    try {
      final result = await ref.read(vpnEngineProvider).prepare();
      if (mounted && result is VpnCommandAccepted) {
        setState(() => _vpnGranted = true);
      }
    } on Exception catch (_) {
      // Consent is optional here; Android asks again on first Connect.
    } finally {
      if (mounted) setState(() => _vpnRequesting = false);
    }
  }

  void _showPrivacyPolicySheet() {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) {
          final sheetColors = sheetContext.brickColors;
          final sheetTheme = Theme.of(sheetContext);
          return Align(
            key: const ValueKey<String>('onboarding_privacy_sheet'),
            alignment: Alignment.bottomCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: BrickSpacing.maxReadableWidth,
              ),
              child: Padding(
                padding: const EdgeInsets.all(BrickSpacing.md),
                child: SafeArea(
                  top: false,
                  child: SingleChildScrollView(
                    child: BrickGlassCard(
                      padding: const EdgeInsets.all(BrickSpacing.lg),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                BrickIcons.privacyTip,
                                size: 20,
                                color: sheetColors.stateConnected,
                              ),
                              const SizedBox(width: BrickSpacing.xs),
                              Expanded(
                                child: Text(
                                  'settings.privacy_policy'.tr(),
                                  style: sheetTheme.textTheme.titleMedium,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: BrickSpacing.sm),
                          Text(
                            'settings.privacy_policy_body'.tr(),
                            style: sheetTheme.textTheme.bodyMedium?.copyWith(
                              color: sheetColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: BrickSpacing.lg),
                          SizedBox(
                            width: double.infinity,
                            height: BrickSpacing.minTouchTarget,
                            child: FilledButton(
                              key: const ValueKey<String>(
                                'onboarding_privacy_close_button',
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: sheetColors.brandBrick,
                                foregroundColor: sheetColors.onAccent,
                              ),
                              onPressed: () => Navigator.of(sheetContext).pop(),
                              child: Text('settings.close'.tr()),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.brickColors;
    final isDark = theme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final accent = _accentFor(_currentPage, isDark);
    final accentDuration = reduceMotion ? Duration.zero : BrickMotion.tint;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final isLastPage = _currentPage == _pageCount - 1;

    final noteKeys = <String>[
      'onboarding.step1_note',
      'onboarding.step2_note',
      'onboarding.step3_note',
    ];
    final actionLabel = isLastPage
        ? 'onboarding.get_started'.tr()
        : 'onboarding.next'.tr();

    return Scaffold(
      key: const ValueKey<String>('onboarding_screen'),
      body: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: accent),
        duration: accentDuration,
        curve: BrickMotion.curveStandard,
        builder: (context, animatedAccent, _) {
          final tint = animatedAccent ?? accent;
          return Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[
                          Color.lerp(
                            colors.screenTop,
                            tint,
                            isDark ? 0.10 : 0.05,
                          )!,
                          colors.screenMid,
                          Color.lerp(
                            colors.screenBottom,
                            tint,
                            isDark ? 0.06 : 0.03,
                          )!,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: const ValueKey<String>('onboarding_atmosphere_glow'),
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0, -0.78),
                        radius: 1,
                        colors: <Color>[
                          tint.withValues(alpha: isDark ? 0.22 : 0.14),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: BrickSpacing.maxReadableWidth,
                    ),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            BrickSpacing.xs,
                            BrickSpacing.xs,
                            BrickSpacing.xs,
                            0,
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: BrickSpacing.minTouchTarget,
                                height: BrickSpacing.minTouchTarget,
                                child: _currentPage > 0
                                    ? Semantics(
                                        label: 'onboarding.back'.tr(),
                                        button: true,
                                        child: ExcludeSemantics(
                                          child: IconButton(
                                            key: const ValueKey<String>(
                                              'onboarding_back_button',
                                            ),
                                            tooltip: 'onboarding.back'.tr(),
                                            color: colors.textPrimary,
                                            icon: Icon(
                                              isRtl
                                                  ? Icons.chevron_right_rounded
                                                  : Icons.chevron_left_rounded,
                                            ),
                                            onPressed: _isCompleting
                                                ? null
                                                : () => _goToPage(
                                                    _currentPage - 1,
                                                  ),
                                          ),
                                        ),
                                      )
                                    : null,
                              ),
                              const Spacer(),
                              TextButton(
                                key: const ValueKey<String>(
                                  'onboarding_skip_button',
                                ),
                                style: TextButton.styleFrom(
                                  foregroundColor: colors.textSecondary,
                                  minimumSize: const Size(
                                    BrickSpacing.minTouchTarget,
                                    BrickSpacing.minTouchTarget,
                                  ),
                                ),
                                onPressed: _isCompleting
                                    ? null
                                    : _completeOnboarding,
                                child: Text('onboarding.skip'.tr()),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          child: Row(
                            children: [
                              Expanded(
                                child: ExcludeSemantics(
                                  child: Row(
                                    children: <Widget>[
                                      for (var i = 0; i < _pageCount; i++)
                                        Expanded(
                                          child: Padding(
                                            padding: EdgeInsetsDirectional.only(
                                              start: i == 0 ? 0 : 3,
                                              end: i == _pageCount - 1 ? 0 : 3,
                                            ),
                                            child: AnimatedContainer(
                                              duration: accentDuration,
                                              curve: BrickMotion.curveStandard,
                                              height: 3,
                                              decoration: BoxDecoration(
                                                color: i == _currentPage
                                                    ? tint
                                                    : i < _currentPage
                                                    ? tint.withValues(
                                                        alpha: 0.45,
                                                      )
                                                    : colors.textMuted
                                                          .withValues(
                                                            alpha: 0.22,
                                                          ),
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      BrickRadius.pill,
                                                    ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: BrickSpacing.xs),
                              Text(
                                'onboarding.step_indicator'.tr(
                                  namedArgs: <String, String>{
                                    'current': '${_currentPage + 1}'.padLeft(
                                      2,
                                      '0',
                                    ),
                                    'total': '0$_pageCount',
                                  },
                                ),
                                key: const ValueKey<String>(
                                  'onboarding_step_counter',
                                ),
                                textDirection: TextDirection.ltr,
                                style: BrickTypography.monoLog(
                                  color: colors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: PageView.builder(
                            controller: _pageController,
                            itemCount: _pageCount,
                            onPageChanged: (index) {
                              setState(() => _currentPage = index);
                            },
                            itemBuilder: (context, index) {
                              return _buildStep(index, tint, accentDuration);
                            },
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: double.infinity,
                                height: 52,
                                child: FilledButton(
                                  key: ValueKey<String>(
                                    isLastPage
                                        ? 'onboarding_finish_button'
                                        : 'onboarding_next_button',
                                  ),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: tint,
                                    foregroundColor: colors.onAccent,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: BrickSpacing.md,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  onPressed: _isCompleting
                                      ? null
                                      : () {
                                          if (isLastPage) {
                                            unawaited(_completeOnboarding());
                                          } else {
                                            _goToPage(_currentPage + 1);
                                          }
                                        },
                                  child: Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          actionLabel,
                                          textAlign: TextAlign.center,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: BrickTypography.uiStyle(
                                            fontSize: BrickTypography.sizeBody,
                                            fontWeight: FontWeight.w700,
                                            color: colors.onAccent,
                                          ),
                                        ),
                                      ),
                                      Icon(
                                        isRtl
                                            ? Icons.arrow_back_rounded
                                            : Icons.arrow_forward_rounded,
                                        size: 18,
                                        color: colors.onAccent,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: BrickSpacing.xs),
                              Text(
                                noteKeys[_currentPage].tr(),
                                textAlign: TextAlign.center,
                                style: BrickTypography.monoLog(
                                  color: colors.textMuted,
                                ).copyWith(letterSpacing: 0.5),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildStep(int index, Color tint, Duration accentDuration) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight - 28),
            child: switch (index) {
              0 => _buildWelcomePage(tint, accentDuration),
              1 => _buildAppearancePage(tint, accentDuration),
              _ => _buildReadyPage(tint, accentDuration),
            },
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Step 1 — Welcome + language (ember accent)
  // ---------------------------------------------------------------------------

  Widget _buildWelcomePage(Color tint, Duration accentDuration) {
    final colors = context.brickColors;
    final theme = Theme.of(context);
    final displayStyle = BrickTypography.uiStyle(
      fontSize: BrickTypography.sizeDisplay,
      fontWeight: FontWeight.w700,
      color: colors.textPrimary,
      height: 1.15,
      letterSpacing: -0.75,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const SizedBox(height: BrickSpacing.md),
            _kicker('onboarding.step1_kicker'.tr(), tint, centered: true),
            const SizedBox(height: BrickSpacing.sm),
            Text(
              'onboarding.step1_title_line1'.tr(),
              textAlign: TextAlign.center,
              style: displayStyle,
            ),
            Text(
              'onboarding.step1_title_line2'.tr(),
              textAlign: TextAlign.center,
              style: displayStyle.copyWith(color: tint),
            ),
            const SizedBox(height: BrickSpacing.sm),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Text(
                  'onboarding.step1_subtitle'.tr(),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.textSecondary,
                    height: 1.5,
                  ),
                ),
              ),
            ),
            const SizedBox(height: BrickSpacing.md),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: BrickSpacing.xs,
              runSpacing: BrickSpacing.xs,
              children: <Widget>[
                _trustChip(
                  BrickIcons.check,
                  'onboarding.badge_open_source'.tr(),
                  tint,
                ),
                _trustChip(
                  BrickIcons.shield,
                  'onboarding.badge_privacy'.tr(),
                  tint,
                ),
                _trustChip(
                  BrickIcons.public,
                  'onboarding.badge_free_servers'.tr(),
                  tint,
                ),
              ],
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: BrickSpacing.lg),
          child: _languageCard(tint, accentDuration),
        ),
      ],
    );
  }

  Widget _trustChip(IconData icon, String label, Color tint) {
    final colors = context.brickColors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: BrickSpacing.sm,
        vertical: BrickSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(BrickRadius.sm),
        border: Border.all(color: colors.glassBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ExcludeSemantics(child: Icon(icon, size: 14, color: tint)),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: BrickTypography.monoFontFamily,
                fontFamilyFallback: BrickTypography.monoFontFallbacks,
                fontSize: BrickTypography.sizeLabel,
                fontWeight: FontWeight.w500,
                letterSpacing: 0.6,
                color: colors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _languageCard(Color tint, Duration accentDuration) {
    final colors = context.brickColors;
    final activeLocale = ref.watch(localeProvider) ?? context.locale;
    final isEn = activeLocale.languageCode != 'fa';

    void selectLocale(Locale locale) {
      unawaited(HapticFeedback.selectionClick());
      unawaited(ref.read(localeProvider.notifier).setLocale(locale));
      unawaited(context.setLocale(locale));
      setState(() {});
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            colors.surfaceElevated.withValues(alpha: 0.92),
            colors.surface.withValues(alpha: 0.94),
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.glassBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: BrickSpacing.xs,
            runSpacing: BrickSpacing.xxs,
            children: <Widget>[
              Text(
                'onboarding.language_label'.tr(),
                style: BrickTypography.uiStyle(
                  fontSize: BrickTypography.sizeBody,
                  fontWeight: FontWeight.w500,
                  color: colors.textPrimary,
                ),
              ),
              Text(
                'onboarding.language_hint'.tr(),
                style: TextStyle(
                  fontFamily: BrickTypography.monoFontFamily,
                  fontFamilyFallback: BrickTypography.monoFontFallbacks,
                  fontSize: BrickTypography.sizeLabel,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.6,
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: BrickSpacing.sm),
          Row(
            children: <Widget>[
              Expanded(
                child: _languageOption(
                  key: const ValueKey<String>('onboarding_lang_en'),
                  label: 'onboarding.lang_en'.tr(),
                  active: isEn,
                  tint: tint,
                  duration: accentDuration,
                  onTap: () => selectLocale(const Locale('en')),
                ),
              ),
              const SizedBox(width: BrickSpacing.xs),
              Expanded(
                child: _languageOption(
                  key: const ValueKey<String>('onboarding_lang_fa'),
                  label: 'onboarding.lang_fa'.tr(),
                  active: !isEn,
                  tint: tint,
                  duration: accentDuration,
                  onTap: () => selectLocale(const Locale('fa')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _languageOption({
    required Key key,
    required String label,
    required bool active,
    required Color tint,
    required Duration duration,
    required VoidCallback onTap,
  }) {
    final colors = context.brickColors;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: BrickMotion.curveStandard,
          height: BrickSpacing.minTouchTarget,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active
                ? tint.withValues(alpha: 0.13)
                : colors.surface.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(BrickRadius.md),
            border: Border.all(
              color: active ? tint.withValues(alpha: 0.5) : colors.glassBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BrickTypography.uiStyle(
                    fontSize: BrickTypography.sizeBody,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? tint : colors.textSecondary,
                  ),
                ),
              ),
              if (active) ...<Widget>[
                const SizedBox(width: 6),
                ExcludeSemantics(
                  child: Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: tint,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Step 2 — Appearance + privacy opt-in (amber accent)
  // ---------------------------------------------------------------------------

  Widget _buildAppearancePage(Color tint, Duration accentDuration) {
    final colors = context.brickColors;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final activeMode = ref.watch(themeModeProvider);
    final healthEnabled = ref.watch(anonymousProbeReportingEnabledProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _kicker('onboarding.step2_kicker'.tr(), tint),
        const SizedBox(height: BrickSpacing.sm),
        _pageTitle('onboarding.step2_title'.tr()),
        const SizedBox(height: BrickSpacing.xs),
        _pageSubtitle('onboarding.step2_subtitle'.tr()),
        const SizedBox(height: BrickSpacing.md),
        _sectionLabel('onboarding.theme_label'.tr()),
        const SizedBox(height: BrickSpacing.xs),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: _themeCard(
                key: const ValueKey<String>('onboarding_theme_system'),
                mode: ThemeMode.system,
                nameKey: 'onboarding.theme_system',
                subKey: 'onboarding.theme_system_sub',
                active: activeMode == ThemeMode.system,
                tint: tint,
                accentDuration: accentDuration,
                reduceMotion: reduceMotion,
                isDark: isDark,
              ),
            ),
            const SizedBox(width: BrickSpacing.xs),
            Expanded(
              child: _themeCard(
                key: const ValueKey<String>('onboarding_theme_dark'),
                mode: ThemeMode.dark,
                nameKey: 'onboarding.theme_dark',
                subKey: 'onboarding.theme_dark_sub',
                active: activeMode == ThemeMode.dark,
                tint: tint,
                accentDuration: accentDuration,
                reduceMotion: reduceMotion,
                isDark: isDark,
              ),
            ),
            const SizedBox(width: BrickSpacing.xs),
            Expanded(
              child: _themeCard(
                key: const ValueKey<String>('onboarding_theme_light'),
                mode: ThemeMode.light,
                nameKey: 'onboarding.theme_light',
                subKey: 'onboarding.theme_light_sub',
                active: activeMode == ThemeMode.light,
                tint: tint,
                accentDuration: accentDuration,
                reduceMotion: reduceMotion,
                isDark: isDark,
              ),
            ),
          ],
        ),
        const SizedBox(height: BrickSpacing.md),
        _sectionLabel('onboarding.privacy_label'.tr()),
        const SizedBox(height: BrickSpacing.xs),
        _glassCard(
          tint: tint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _iconBadge(BrickIcons.shield, colors.stateConnected),
                  const SizedBox(width: BrickSpacing.xs),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          runSpacing: 4,
                          children: <Widget>[
                            Text(
                              'onboarding.privacy_health_title'.tr(),
                              style: BrickTypography.uiStyle(
                                fontSize: BrickTypography.sizeBody,
                                fontWeight: FontWeight.w700,
                                color: colors.textPrimary,
                              ),
                            ),
                            _pill('onboarding.optional_badge'.tr()),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'onboarding.privacy_health_body'.tr(),
                          style: BrickTypography.uiStyle(
                            fontSize: BrickTypography.sizeLabel,
                            fontWeight: FontWeight.w400,
                            color: colors.textSecondary,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: BrickSpacing.xs),
                  Switch(
                    key: const ValueKey<String>('onboarding_health_switch'),
                    value: healthEnabled,
                    onChanged: (value) {
                      unawaited(HapticFeedback.selectionClick());
                      unawaited(
                        ref
                            .read(
                              anonymousProbeReportingEnabledProvider.notifier,
                            )
                            .setEnabled(enabled: value),
                      );
                    },
                    activeThumbColor: colors.onAccent,
                    activeTrackColor: tint,
                    inactiveThumbColor: colors.textMuted,
                    inactiveTrackColor: colors.controlSurface,
                    trackOutlineColor: WidgetStatePropertyAll<Color>(
                      colors.glassBorder,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: BrickSpacing.xs),
              Divider(height: 1, color: colors.glassBorder),
              const SizedBox(height: BrickSpacing.xs),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: BrickSpacing.xs,
                runSpacing: BrickSpacing.xs,
                children: <Widget>[
                  TextButton(
                    key: const ValueKey<String>('onboarding_privacy_link'),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.textSecondary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: BrickSpacing.xs,
                      ),
                      minimumSize: const Size(
                        BrickSpacing.minTouchTarget,
                        BrickSpacing.minTouchTarget,
                      ),
                    ),
                    onPressed: _showPrivacyPolicySheet,
                    child: Text(
                      'onboarding.privacy_policy_link'.tr(),
                      style: BrickTypography.uiStyle(
                        fontSize: BrickTypography.sizeLabel,
                        fontWeight: FontWeight.w500,
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                  Text(
                    (healthEnabled
                            ? 'onboarding.health_on'
                            : 'onboarding.health_off')
                        .tr(),
                    key: const ValueKey<String>('onboarding_health_state'),
                    style: BrickTypography.monoLog(color: colors.textMuted)
                        .copyWith(letterSpacing: 0.4),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: BrickSpacing.lg),
      ],
    );
  }

  Widget _themeCard({
    required Key key,
    required ThemeMode mode,
    required String nameKey,
    required String subKey,
    required bool active,
    required Color tint,
    required Duration accentDuration,
    required bool reduceMotion,
    required bool isDark,
  }) {
    final colors = context.brickColors;
    return Semantics(
      button: true,
      selected: active,
      label: nameKey.tr(),
      excludeSemantics: true,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          unawaited(ref.read(themeModeProvider.notifier).setThemeMode(mode));
        },
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            AnimatedContainer(
              duration: reduceMotion ? Duration.zero : accentDuration,
              curve: BrickMotion.curveStandard,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: active
                      ? <Color>[
                          tint.withValues(alpha: 0.16),
                          colors.surfaceElevated.withValues(alpha: 0.92),
                        ]
                      : <Color>[
                          colors.surfaceElevated.withValues(alpha: 0.72),
                          colors.surface.withValues(alpha: 0.78),
                        ],
                ),
                borderRadius: BorderRadius.circular(BrickRadius.card),
                border: Border.all(
                  color: active
                      ? tint.withValues(alpha: 0.72)
                      : colors.glassBorder,
                  width: active ? 1.4 : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    height: 84,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF111116)
                          : const Color(0xFFE9EBEF),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: colors.glassBorder),
                    ),
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: _themePreview(mode, tint),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Text(
                      nameKey.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BrickTypography.uiStyle(
                        fontSize: BrickTypography.sizeBody,
                        fontWeight: FontWeight.w700,
                        color: active ? tint : colors.textPrimary,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(3, 1, 3, 3),
                    child: Text(
                      subKey.tr(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: BrickTypography.uiStyle(
                        fontSize: BrickTypography.sizeLabel,
                        fontWeight: FontWeight.w400,
                        color: colors.textMuted,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (active)
              Positioned(
                top: -5,
                right: -3,
                child: ExcludeSemantics(
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tint,
                      border: Border.all(color: colors.screenBottom, width: 2),
                    ),
                    child: Icon(
                      Icons.check_rounded,
                      size: 12,
                      color: colors.onAccent,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _themePreview(ThemeMode mode, Color tint) {
    switch (mode) {
      case ThemeMode.dark:
        return <Widget>[_miniPhone(light: false, tint: tint, large: true)];
      case ThemeMode.light:
        return <Widget>[_miniPhone(light: true, tint: tint, large: true)];
      case ThemeMode.system:
        return <Widget>[
          _miniPhone(light: false, tint: tint, large: false),
          const SizedBox(width: 4),
          _miniPhone(light: true, tint: tint, large: false),
        ];
    }
  }

  Widget _miniPhone({
    required bool light,
    required Color tint,
    required bool large,
  }) {
    final bg = light ? const Color(0xFFF7F8FA) : const Color(0xFF1C1C22);
    final edge = light ? const Color(0x1A0F172A) : const Color(0x33FFFFFF);
    final line = light ? const Color(0x240F172A) : const Color(0x2EFFFFFF);
    final width = large ? 30.0 : 24.0;
    final height = large ? 68.0 : 54.0;
    final orb = large ? 15.0 : 12.0;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: edge),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Container(
            width: orb,
            height: orb,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: <Color>[Color.lerp(tint, Colors.white, 0.4)!, tint],
              ),
            ),
          ),
          SizedBox(height: large ? 8 : 5),
          Container(
            width: large ? 16 : 12,
            height: 2,
            decoration: BoxDecoration(
              color: line,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 3),
          Container(
            width: large ? 10 : 8,
            height: 2,
            decoration: BoxDecoration(
              color: line,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Step 3 — Readiness: VPN permission + battery shortcut (emerald accent)
  // ---------------------------------------------------------------------------

  Widget _buildReadyPage(Color tint, Duration accentDuration) {
    final colors = context.brickColors;
    final batteryIgnored =
        ref.watch(batteryOptimizationIgnoredProvider).value == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: BrickSpacing.md),
        _kicker('onboarding.step3_kicker'.tr(), tint),
        const SizedBox(height: BrickSpacing.sm),
        _pageTitle('onboarding.step3_title'.tr()),
        const SizedBox(height: BrickSpacing.xs),
        _pageSubtitle('onboarding.step3_subtitle'.tr()),
        const SizedBox(height: BrickSpacing.md),
        _glassCard(
          tint: tint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _choiceHeader(
                icon: BrickIcons.lock,
                iconColor: colors.brandBrick,
                titleKey: 'onboarding.vpn_title',
                pillKey: 'onboarding.one_time_badge',
                bodyKey: 'onboarding.vpn_body',
              ),
              const SizedBox(height: BrickSpacing.sm),
              _choiceFooter(
                footKey: 'onboarding.vpn_foot',
                buttonKey: const ValueKey<String>('onboarding_vpn_allow'),
                labelKey: _vpnGranted
                    ? 'onboarding.vpn_allowed'
                    : 'onboarding.vpn_allow',
                accent: colors.brandBrick,
                done: _vpnGranted,
                onPressed: _vpnRequesting ? null : _allowVpn,
              ),
            ],
          ),
        ),
        const SizedBox(height: BrickSpacing.sm),
        _glassCard(
          tint: tint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _choiceHeader(
                icon: BrickIcons.batterySaver,
                iconColor: colors.stateConnecting,
                titleKey: 'onboarding.battery_title',
                pillKey: 'onboarding.optional_badge',
                bodyKey: 'onboarding.battery_body',
              ),
              const SizedBox(height: BrickSpacing.sm),
              _choiceFooter(
                footKey: 'onboarding.battery_foot',
                buttonKey: const ValueKey<String>('onboarding_battery_open'),
                labelKey: batteryIgnored
                    ? 'onboarding.battery_allowed'
                    : 'onboarding.battery_open',
                accent: colors.stateConnecting,
                done: batteryIgnored,
                onPressed: () {
                  unawaited(HapticFeedback.selectionClick());
                  unawaited(
                    ref
                        .read(batteryOptimizationIgnoredProvider.notifier)
                        .requestExemption(),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: BrickSpacing.md),
        Container(
          padding: const EdgeInsets.all(BrickSpacing.sm),
          decoration: BoxDecoration(
            color: colors.brandBrick.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(BrickRadius.md),
            border: Border.all(
              color: colors.brandBrick.withValues(alpha: 0.14),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ExcludeSemantics(
                child: Icon(
                  BrickIcons.lock,
                  size: 16,
                  color: colors.brandBrick,
                ),
              ),
              const SizedBox(width: BrickSpacing.xs),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: <InlineSpan>[
                      TextSpan(
                        text: 'onboarding.perm_note_bold'.tr(),
                        style: BrickTypography.uiStyle(
                          fontSize: BrickTypography.sizeLabel,
                          fontWeight: FontWeight.w700,
                          color: colors.textSecondary,
                          height: 1.45,
                        ),
                      ),
                      const TextSpan(text: ' '),
                      TextSpan(
                        text: 'onboarding.perm_note_body'.tr(),
                        style: BrickTypography.uiStyle(
                          fontSize: BrickTypography.sizeLabel,
                          fontWeight: FontWeight.w400,
                          color: colors.textSecondary,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: BrickSpacing.lg),
      ],
    );
  }

  Widget _choiceHeader({
    required IconData icon,
    required Color iconColor,
    required String titleKey,
    required String pillKey,
    required String bodyKey,
  }) {
    final colors = context.brickColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _iconBadge(icon, iconColor),
        const SizedBox(width: BrickSpacing.xs),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 4,
                children: <Widget>[
                  Text(
                    titleKey.tr(),
                    style: BrickTypography.uiStyle(
                      fontSize: BrickTypography.sizeBody,
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  _pill(pillKey.tr()),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                bodyKey.tr(),
                style: BrickTypography.uiStyle(
                  fontSize: BrickTypography.sizeLabel,
                  fontWeight: FontWeight.w400,
                  color: colors.textSecondary,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _choiceFooter({
    required String footKey,
    required Key buttonKey,
    required String labelKey,
    required Color accent,
    required bool done,
    required VoidCallback? onPressed,
  }) {
    final colors = context.brickColors;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: BrickSpacing.xs,
      runSpacing: BrickSpacing.xs,
      children: <Widget>[
        Text(
          footKey.tr(),
          style: BrickTypography.monoLog(color: colors.textMuted)
              .copyWith(letterSpacing: 0.4),
        ),
        OutlinedButton(
          key: buttonKey,
          style: OutlinedButton.styleFrom(
            foregroundColor: accent,
            minimumSize: const Size(48, BrickSpacing.minTouchTarget),
            padding: const EdgeInsets.symmetric(horizontal: BrickSpacing.sm),
            side: BorderSide(color: accent.withValues(alpha: 0.4)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(BrickRadius.sm),
            ),
          ),
          onPressed: done ? null : onPressed,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  labelKey.tr(),
                  style: BrickTypography.uiStyle(
                    fontSize: BrickTypography.sizeLabel,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
                if (done) ...<Widget>[
                  const SizedBox(width: 4),
                  ExcludeSemantics(
                    child: Icon(Icons.check_rounded, size: 14, color: accent),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Shared building blocks
  // ---------------------------------------------------------------------------

  Widget _kicker(String label, Color tint, {bool centered = false}) {
    final line = Container(
      width: 18,
      height: 1,
      color: tint.withValues(alpha: 0.6),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: centered
          ? MainAxisAlignment.center
          : MainAxisAlignment.start,
      children: <Widget>[
        line,
        const SizedBox(width: BrickSpacing.xs),
        Flexible(
          child: Text(
            label,
            textAlign: centered ? TextAlign.center : TextAlign.start,
            style: TextStyle(
              fontFamily: BrickTypography.monoFontFamily,
              fontFamilyFallback: BrickTypography.monoFontFallbacks,
              fontSize: BrickTypography.sizeLabel,
              fontWeight: FontWeight.w500,
              letterSpacing: 1.3,
              color: tint,
            ),
          ),
        ),
        const SizedBox(width: BrickSpacing.xs),
        line,
      ],
    );
  }

  Widget _pageTitle(String text) {
    final colors = context.brickColors;
    return Text(
      text,
      style: BrickTypography.uiStyle(
        fontSize: BrickTypography.sizeDisplay,
        fontWeight: FontWeight.w700,
        color: colors.textPrimary,
        height: 1.15,
        letterSpacing: -0.75,
      ),
    );
  }

  Widget _pageSubtitle(String text) {
    final colors = context.brickColors;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 305),
      child: Text(
        text,
        style: BrickTypography.uiStyle(
          fontSize: BrickTypography.sizeBody,
          fontWeight: FontWeight.w400,
          color: colors.textSecondary,
          height: 1.5,
        ),
      ),
    );
  }

  Widget _sectionLabel(String text) {
    final colors = context.brickColors;
    return Text(
      text,
      style: TextStyle(
        fontFamily: BrickTypography.monoFontFamily,
        fontFamilyFallback: BrickTypography.monoFontFallbacks,
        fontSize: BrickTypography.sizeLabel,
        fontWeight: FontWeight.w500,
        letterSpacing: 1.2,
        color: colors.textMuted,
      ),
    );
  }

  Widget _glassCard({
    required Color tint,
    required Widget child,
    bool highlighted = false,
  }) {
    final colors = context.brickColors;
    return Container(
      padding: const EdgeInsets.all(BrickSpacing.sm),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: highlighted
              ? <Color>[
                  tint.withValues(alpha: 0.10),
                  colors.surface.withValues(alpha: 0.94),
                ]
              : <Color>[
                  colors.surfaceElevated.withValues(alpha: 0.88),
                  colors.surface.withValues(alpha: 0.94),
                ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: highlighted
              ? tint.withValues(alpha: 0.55)
              : colors.glassBorder,
        ),
      ),
      child: child,
    );
  }

  Widget _iconBadge(IconData icon, Color accent) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(BrickRadius.md),
        border: Border.all(color: accent.withValues(alpha: 0.18)),
      ),
      child: Icon(icon, size: 18, color: accent),
    );
  }

  Widget _pill(String label) {
    final colors = context.brickColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(BrickRadius.xs),
        border: Border.all(color: colors.glassBorder),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: BrickTypography.monoFontFamily,
          fontFamilyFallback: BrickTypography.monoFontFallbacks,
          fontSize: 11,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.5,
          color: colors.textMuted,
        ),
      ),
    );
  }
}
