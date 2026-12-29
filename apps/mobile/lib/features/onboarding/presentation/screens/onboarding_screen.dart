// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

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

/// First-run onboarding: three short steps with one decision each — language
/// (instant), appearance (theme + optional anonymous server health), and
/// readiness (optional VPN permission and battery shortcut).
///
/// Each step carries its own accent (ember -> amber -> emerald) and the scene
/// morphs between them the same way Home transitions between connection
/// states: the glow follows `BrickMotion.glow` while the accent, progress bar,
/// buttons and cards follow `BrickMotion.tint`. Changing steps fades the old
/// page out and lifts the new page's blocks in one after another, and changing
/// the language fades through the new direction instead of snapping.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen>
    with TickerProviderStateMixin {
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
  static const List<Color> _glows = <Color>[
    Color(0xFFEE8668),
    Color(0xFFF59E0B),
    Color(0xFF10B981),
  ];

  static const double _enterTotalMs = 560;
  static const double _revealStaggerMs = 35;
  static const double _revealStartMs = 70;
  static const double _revealDurationMs = 270;
  static const double _revealOffset = 14;

  static final RegExp _highlightWords = RegExp('brick|آجر');
  static final RegExp _persianScript = RegExp('[\u0600-\u06FF]');

  late final AnimationController _enterController;
  late final AnimationController _exitController;
  late final AnimationController _fadeController;

  int _currentPage = 0;
  int? _outgoingPage;
  bool _isCompleting = false;
  bool _localeSwitching = false;
  bool _vpnGranted = false;
  bool _vpnRequesting = false;

  @override
  void initState() {
    super.initState();
    _enterController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
      value: 1,
    );
    _exitController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
    );
    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 130),
      value: 1,
    );
    _exitController.addStatusListener(_onExitStatus);
  }

  @override
  void dispose() {
    _exitController.removeStatusListener(_onExitStatus);
    _enterController.dispose();
    _exitController.dispose();
    _fadeController.dispose();
    super.dispose();
  }

  void _onExitStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        mounted &&
        _outgoingPage != null) {
      setState(() => _outgoingPage = null);
    }
  }

  Color _accentFor(int step, bool isDark) {
    final accents = isDark ? _darkAccents : _lightAccents;
    return accents[step.clamp(0, _pageCount - 1)];
  }

  Color _glowFor(int step) => _glows[step.clamp(0, _pageCount - 1)];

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

  /// Moves to [index]: the old page fades and lifts away while the new page's
  /// blocks rise in one after another. Reduced motion swaps instantly.
  void _goToPage(int index) {
    final target = index.clamp(0, _pageCount - 1);
    if (target == _currentPage || _isCompleting) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      _exitController.stop();
      setState(() {
        _outgoingPage = null;
        _currentPage = target;
      });
      _enterController.value = 1;
      return;
    }
    setState(() {
      _outgoingPage = _currentPage;
      _currentPage = target;
    });
    _enterController.forward(from: 0);
    _exitController.forward(from: 0);
  }

  /// Switches the locale with a fade-through: the current page fades out in
  /// its own direction, the app flips locale, then the new page fades and
  /// staggers in — no sudden layout jump.
  Future<void> _selectLocale(Locale locale) async {
    if (_localeSwitching) return;
    final activeLocale = ref.read(localeProvider) ?? context.locale;
    if (activeLocale.languageCode == locale.languageCode) return;
    _localeSwitching = true;
    unawaited(HapticFeedback.selectionClick());
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    try {
      if (!reduceMotion) {
        await _fadeController.reverse();
      }
      if (!mounted) return;
      await ref.read(localeProvider.notifier).setLocale(locale);
      if (!mounted) return;
      await context.setLocale(locale);
      if (!mounted) return;
      if (!reduceMotion) {
        _enterController.forward(from: 0);
        _fadeController.forward();
      }
    } finally {
      _localeSwitching = false;
    }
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
    final accent = _accentFor(
      _currentPage,
      Theme.of(context).brightness == Brightness.dark,
    );
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) {
          final sheetColors = sheetContext.brickColors;
          return BrickSheetShell(
            alignKey: const ValueKey<String>('onboarding_privacy_sheet'),
            accent: accent,
            contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    _Squircle(icon: BrickIcons.privacyTip, accent: accent),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        'settings.privacy_policy'.tr(),
                        style: BrickTypography.uiStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: sheetColors.textPrimary,
                          height: 1.25,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    BrickSheetCloseButton(tooltip: 'settings.close'.tr()),
                  ],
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
                    color: sheetColors.textSecondary,
                    height: 1.95,
                  ),
                ),
                const SizedBox(height: 16),
                DecoratedBox(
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
                    key: const ValueKey<String>(
                      'onboarding_privacy_close_button',
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: sheetColors.onAccent,
                      minimumSize: const Size.fromHeight(50),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      textStyle: BrickTypography.uiStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: sheetColors.onAccent,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: Text('settings.close'.tr()),
                  ),
                ),
              ],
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
    final glowTarget = _glowFor(_currentPage);
    final accentDuration = reduceMotion ? Duration.zero : BrickMotion.tint;
    final glowDuration = reduceMotion ? Duration.zero : BrickMotion.glow;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final isLastPage = _currentPage == _pageCount - 1;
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
          return TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: glowTarget),
            duration: glowDuration,
            curve: BrickMotion.curveStandard,
            builder: (context, animatedGlow, _) {
              final glow = animatedGlow ?? glowTarget;
              return Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const <double>[0, 0.42, 1],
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
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(0, 0.9),
                            radius: 0.95,
                            stops: const <double>[0, 0.55, 1],
                            colors: <Color>[
                              glow.withValues(alpha: isDark ? 0.12 : 0.072),
                              glow.withValues(alpha: isDark ? 0.05 : 0.03),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Transform.scale(
                        scaleY: 1.55,
                        alignment: Alignment.topCenter,
                        child: DecoratedBox(
                          key: const ValueKey<String>(
                            'onboarding_atmosphere_glow',
                          ),
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: const Alignment(0, -0.76),
                              radius: 1.11,
                              stops: const <double>[0, 0.48, 1],
                              colors: <Color>[
                                glow.withValues(alpha: isDark ? 0.20 : 0.12),
                                glow.withValues(alpha: isDark ? 0.10 : 0.06),
                                Colors.transparent,
                              ],
                            ),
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
                        child: FadeTransition(
                          opacity: _fadeController,
                          child: Column(
                            children: <Widget>[
                              _topBar(isRtl),
                              _progressRow(tint, accentDuration, colors),
                              Expanded(
                                child: _stepStage(
                                  tint,
                                  accentDuration,
                                  isDark,
                                  reduceMotion,
                                ),
                              ),
                              _footer(
                                tint,
                                colors,
                                isLastPage,
                                actionLabel,
                                isRtl,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Chrome: top bar, progress, footer
  // ---------------------------------------------------------------------------

  Widget _topBar(bool isRtl) {
    final colors = context.brickColors;
    final showBack = _currentPage > 0;
    final button = showBack
        ? AnimatedBuilder(
            animation: _enterController,
            builder: (context, child) {
              final t = _window(
                _enterController.value,
                startMs: 0,
                durationMs: 220,
              );
              if (t >= 1.0) return child!;
              return Opacity(
                opacity: t,
                child: Transform.scale(scale: 0.8 + 0.2 * t, child: child),
              );
            },
            child: Semantics(
              label: 'onboarding.back'.tr(),
              button: true,
              child: ExcludeSemantics(
                child: SizedBox(
                  key: const ValueKey<String>('onboarding_back_button'),
                  width: BrickSpacing.minTouchTarget,
                  height: BrickSpacing.minTouchTarget,
                  child: Tooltip(
                    message: 'onboarding.back'.tr(),
                    child: InkResponse(
                      onTap: _isCompleting
                          ? null
                          : () => _goToPage(_currentPage - 1),
                      radius: 24,
                      child: Center(
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: colors.controlSurface,
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.glassBorder),
                          ),
                          child: Center(
                            child: Icon(
                              isRtl
                                  ? Icons.chevron_right_rounded
                                  : Icons.chevron_left_rounded,
                              size: 18,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          )
        : const SizedBox(
            width: BrickSpacing.minTouchTarget,
            height: BrickSpacing.minTouchTarget,
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
      child: SizedBox(
        height: BrickSpacing.minTouchTarget,
        child: Row(children: <Widget>[button, const Spacer()]),
      ),
    );
  }

  Widget _progressRow(
    Color tint,
    Duration accentDuration,
    BrickSemanticColors colors,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Row(
        children: <Widget>[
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
                        child: _progressBar(i, tint, colors, accentDuration),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'onboarding.step_indicator'.tr(
              namedArgs: <String, String>{
                'current': '${_currentPage + 1}'.padLeft(2, '0'),
                'total': '0$_pageCount',
              },
            ),
            key: const ValueKey<String>('onboarding_step_counter'),
            textDirection: TextDirection.ltr,
            style: BrickTypography.monoLog(color: colors.textMuted).copyWith(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _progressBar(
    int index,
    Color tint,
    BrickSemanticColors colors,
    Duration accentDuration,
  ) {
    final active = index == _currentPage;
    final past = index < _currentPage;
    final bar = AnimatedContainer(
      duration: accentDuration,
      curve: BrickMotion.curveStandard,
      height: 3,
      decoration: BoxDecoration(
        color: active
            ? tint
            : past
            ? tint.withValues(alpha: 0.45)
            : colors.textMuted.withValues(alpha: 0.24),
        borderRadius: BorderRadius.circular(BrickRadius.pill),
      ),
    );
    if (!active) return bar;
    return AnimatedBuilder(
      animation: _enterController,
      child: bar,
      builder: (context, child) {
        final t = _window(_enterController.value, startMs: 0, durationMs: 320);
        if (t >= 1.0) return child!;
        return Transform(
          alignment: AlignmentDirectional.centerStart.resolve(
            Directionality.of(context),
          ),
          transform: Matrix4.diagonal3Values(0.35 + 0.65 * t, 1, 1),
          child: child,
        );
      },
    );
  }

  Widget _footer(
    Color tint,
    BrickSemanticColors colors,
    bool isLastPage,
    String actionLabel,
    bool isRtl,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: tint.withValues(alpha: 0.22),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: SizedBox(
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
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  textStyle: BrickTypography.uiStyle(
                    fontSize: BrickTypography.sizeBody,
                    fontWeight: FontWeight.w700,
                    color: colors.onAccent,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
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
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Flexible(
                      child: AnimatedBuilder(
                        animation: _enterController,
                        builder: (context, _) {
                          final t = _window(
                            _enterController.value,
                            startMs: 0,
                            durationMs: 240,
                          );
                          final label = Text(
                            actionLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BrickTypography.uiStyle(
                              fontSize: BrickTypography.sizeBody,
                              fontWeight: FontWeight.w700,
                              color: colors.onAccent,
                            ),
                          );
                          if (t >= 1.0) return label;
                          return Opacity(
                            opacity: t,
                            child: Transform.translate(
                              offset: Offset(0, 5 * (1 - t)),
                              child: label,
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      isRtl
                          ? Icons.chevron_left_rounded
                          : Icons.chevron_right_rounded,
                      size: 18,
                      color: colors.onAccent,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (!isLastPage)
            SizedBox(
              height: BrickSpacing.minTouchTarget,
              child: TextButton(
                key: const ValueKey<String>('onboarding_skip_button'),
                style: TextButton.styleFrom(
                  foregroundColor: colors.textMuted,
                  minimumSize: const Size(
                    BrickSpacing.minTouchTarget,
                    BrickSpacing.minTouchTarget,
                  ),
                  textStyle: BrickTypography.uiStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: colors.textMuted,
                  ),
                ),
                onPressed: _isCompleting ? null : _completeOnboarding,
                child: Text('onboarding.skip'.tr()),
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Step stage: outgoing page fades/lifts, current page staggers in
  // ---------------------------------------------------------------------------

  Widget _stepStage(
    Color tint,
    Duration accentDuration,
    bool isDark,
    bool reduceMotion,
  ) {
    final outgoing = _outgoingPage;
    final outgoingChild = outgoing == null
        ? null
        : _buildStep(outgoing, tint, accentDuration, reveal: false);
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (outgoingChild != null)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _exitController,
                child: outgoingChild,
                builder: (context, child) {
                  final t = Curves.easeIn.transform(
                    _exitController.value.clamp(0.0, 1.0),
                  );
                  return Opacity(
                    opacity: (1 - t).clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(0, -10 * t),
                      child: Transform.scale(
                        scale: 1 - 0.015 * t,
                        child: child,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        Positioned.fill(
          child: _buildStep(
            _currentPage,
            tint,
            accentDuration,
            reveal: !reduceMotion,
          ),
        ),
      ],
    );
  }

  Widget _buildStep(
    int index,
    Color tint,
    Duration accentDuration, {
    required bool reveal,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(0, constraints.maxHeight - 12),
            ),
            child: switch (index) {
              0 => _buildWelcomePage(tint, accentDuration, reveal),
              1 => _buildAppearancePage(tint, accentDuration, reveal),
              _ => _buildReadyPage(tint, accentDuration, reveal),
            },
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Reveal helpers
  // ---------------------------------------------------------------------------

  double _window(
    double value, {
    required double startMs,
    required double durationMs,
  }) {
    final start = startMs / _enterTotalMs;
    final end = math.min(1, (startMs + durationMs) / _enterTotalMs);
    final x = ((value - start) / (end - start)).clamp(0.0, 1.0);
    return Curves.easeOutCubic.transform(x);
  }

  Widget _reveal(int index, Widget child) {
    return AnimatedBuilder(
      animation: _enterController,
      child: child,
      builder: (context, built) {
        final t = _window(
          _enterController.value,
          startMs: _revealStartMs + index * _revealStaggerMs,
          durationMs: _revealDurationMs,
        );
        if (t >= 1.0) return built!;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, _revealOffset * (1 - t)),
            child: built,
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Step 1 — Welcome + language (ember accent)
  // ---------------------------------------------------------------------------

  Widget _buildWelcomePage(Color tint, Duration accentDuration, bool reveal) {
    Widget r(int i, Widget child) => reveal ? _reveal(i, child) : child;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const SizedBox(height: 4),
            r(
              0,
              _sectionHeader(
                'onboarding.step1_kicker'.tr(),
                BrickIcons.terminal,
                tint,
              ),
            ),
            const SizedBox(height: 8),
            r(1, _displayTitle('onboarding.step1_title_line1'.tr())),
            r(2, _brickTitle('onboarding.step1_title_line2'.tr(), tint)),
            const SizedBox(height: 7),
            r(
              3,
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: _subtitle('onboarding.step1_subtitle'.tr()),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: r(4, _heroOrb(tint)),
            ),
            r(5, _trustPills(tint)),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: r(6, _languageCard(tint, accentDuration)),
        ),
      ],
    );
  }

  Widget _sectionHeader(String title, IconData icon, Color tint) {
    return BrickSectionHeader(
      mono: true,
      icon: icon,
      iconColor: tint,
      title: title,
    );
  }

  Widget _subCaption(String label) {
    final colors = context.brickColors;
    final isPersian = _persianScript.hasMatch(label);
    final style = isPersian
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
          );
    return Row(
      children: <Widget>[
        Text(isPersian ? label : label.toUpperCase(), style: style),
        const SizedBox(width: 10),
        Expanded(child: Container(height: 1, color: colors.glassBorder)),
      ],
    );
  }

  TextStyle _displayStyle(Color color) => BrickTypography.uiStyle(
    fontSize: BrickTypography.sizeDisplay,
    fontWeight: FontWeight.w700,
    color: color,
    height: 1.2,
    letterSpacing: -0.6,
  );

  Widget _displayTitle(String text) {
    final colors = context.brickColors;
    return Text(text, style: _displayStyle(colors.textPrimary));
  }

  /// Colours only the "brick" / "آجر" words of the second title line; the
  /// connecting word and the full stop keep the primary ink.
  Widget _brickTitle(String text, Color tint) {
    final colors = context.brickColors;
    final base = _displayStyle(colors.textPrimary);
    final accent = base.copyWith(color: tint);
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _highlightWords.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      spans.add(TextSpan(text: match.group(0), style: accent));
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return Text.rich(TextSpan(children: spans), style: base);
  }

  Widget _subtitle(String text) {
    final colors = context.brickColors;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 316),
      child: Text(
        text,
        style: BrickTypography.uiStyle(
          fontSize: BrickTypography.sizeBody,
          fontWeight: FontWeight.w400,
          color: colors.textSecondary,
          height: 1.62,
        ),
      ),
    );
  }

  Widget _heroOrb(Color tint) {
    final colors = context.brickColors;
    return Center(
      child: SizedBox(
        width: 216,
        height: 216,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            for (final diameter in const <double>[146, 176, 206])
              Container(
                width: diameter,
                height: diameter,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.ring),
                ),
              ),
            ExcludeSemantics(
              child: Container(
                width: 108,
                height: 108,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: tint.withValues(alpha: 0.45),
                    width: 1.5,
                  ),
                  gradient: RadialGradient(
                    center: const Alignment(-0.3, -0.44),
                    radius: 0.95,
                    colors: <Color>[
                      Color.lerp(colors.surface, tint, 0.40)!,
                      Color.lerp(colors.surface, tint, 0.16)!,
                      colors.surface,
                    ],
                    stops: const <double>[0, 0.55, 1],
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: tint.withValues(alpha: 0.34),
                      blurRadius: 38,
                    ),
                  ],
                ),
                child: Center(
                  child: CustomPaint(
                    size: const Size(52, 52),
                    painter: _ShieldEmblemPainter(color: tint),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _trustPills(Color tint) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        _trustPill(
          BrickIcons.terminal,
          'onboarding.badge_open_source'.tr(),
          tint,
        ),
        _trustPill(BrickIcons.shield, 'onboarding.badge_privacy'.tr(), tint),
        _trustPill(
          BrickIcons.public,
          'onboarding.badge_free_servers'.tr(),
          tint,
        ),
      ],
    );
  }

  Widget _trustPill(IconData icon, String label, Color tint) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isPersian = _persianScript.hasMatch(label);
    final ink = brickAccentInk(colors, tint, isDark);
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(BrickRadius.pill),
        border: Border.all(color: colors.glassBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ExcludeSemantics(child: Icon(icon, size: 14, color: ink)),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              isPersian ? label : label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: isPersian
                  ? BrickTypography.uiStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: colors.textSecondary,
                    )
                  : BrickTypography.monoCaption(color: colors.textSecondary)
                        .copyWith(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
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
    final label = 'onboarding.language_label'.tr();
    final hint = 'onboarding.language_hint'.tr();
    final isPersian = _persianScript.hasMatch(label);
    final capStyle = isPersian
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
          );
    final hintStyle = isPersian
        ? BrickTypography.uiStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: colors.textMuted,
          )
        : BrickTypography.monoCaption(color: colors.textMuted).copyWith(
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
          );

    return BrickSurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ExcludeSemantics(
                    child: Icon(
                      BrickIcons.translate,
                      size: 14,
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    isPersian ? label : label.toUpperCase(),
                    style: capStyle,
                  ),
                ],
              ),
              Text(hint, style: hintStyle),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _languageOption(
                  key: const ValueKey<String>('onboarding_lang_en'),
                  label: 'onboarding.lang_en'.tr(),
                  active: isEn,
                  tint: tint,
                  duration: accentDuration,
                  onTap: () => _selectLocale(const Locale('en')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _languageOption(
                  key: const ValueKey<String>('onboarding_lang_fa'),
                  label: 'onboarding.lang_fa'.tr(),
                  active: !isEn,
                  tint: tint,
                  duration: accentDuration,
                  onTap: () => _selectLocale(const Locale('fa')),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = brickAccentInk(colors, tint, isDark);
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
                ? tint.withValues(alpha: isDark ? 0.14 : 0.10)
                : colors.surfaceElevated.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: active
                  ? tint.withValues(alpha: isDark ? 0.55 : 0.50)
                  : colors.glassBorder,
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
                    color: active ? ink : colors.textSecondary,
                  ),
                ),
              ),
              if (active) ...<Widget>[
                const SizedBox(width: 6),
                ExcludeSemantics(
                  child: Icon(Icons.check_circle_rounded, size: 16, color: ink),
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

  Widget _buildAppearancePage(
    Color tint,
    Duration accentDuration,
    bool reveal,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final activeMode = ref.watch(themeModeProvider);
    final healthEnabled = ref.watch(anonymousProbeReportingEnabledProvider);
    Widget r(int i, Widget child) => reveal ? _reveal(i, child) : child;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 4),
        r(
          0,
          _sectionHeader(
            'onboarding.step2_kicker'.tr(),
            BrickIcons.palette,
            tint,
          ),
        ),
        const SizedBox(height: 8),
        r(1, _displayTitle('onboarding.step2_title'.tr())),
        const SizedBox(height: 7),
        r(
          2,
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _subtitle('onboarding.step2_subtitle'.tr()),
          ),
        ),
        const SizedBox(height: 14),
        r(3, _subCaption('onboarding.theme_label'.tr())),
        const SizedBox(height: 8),
        r(
          4,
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
              const SizedBox(width: 8),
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
              const SizedBox(width: 8),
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
        ),
        const SizedBox(height: 14),
        r(5, _subCaption('onboarding.privacy_label'.tr())),
        const SizedBox(height: 8),
        r(6, _privacyCard(tint, healthEnabled, isDark)),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _privacyCard(Color tint, bool healthEnabled, bool isDark) {
    final colors = context.brickColors;
    final greenInk = isDark ? const Color(0xFF7FE8C4) : colors.stateConnected;
    return BrickSurfaceCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _Squircle(icon: BrickIcons.shield, accent: tint),
              const SizedBox(width: 12),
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
                            height: 1.35,
                          ),
                        ),
                        _PillBadge(label: 'onboarding.optional_badge'.tr()),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              BrickSheetSwitch(
                key: const ValueKey<String>('onboarding_health_switch'),
                value: healthEnabled,
                accent: tint,
                onChanged: (value) {
                  unawaited(HapticFeedback.selectionClick());
                  unawaited(
                    ref
                        .read(anonymousProbeReportingEnabledProvider.notifier)
                        .setEnabled(enabled: value),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'onboarding.privacy_health_body'.tr(),
            style: BrickTypography.uiStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w400,
              color: colors.textSecondary,
              height: 1.65,
            ),
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: colors.glassBorder),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              _privacyLink(tint, isDark),
              _healthState(healthEnabled, greenInk),
            ],
          ),
        ],
      ),
    );
  }

  Widget _privacyLink(Color tint, bool isDark) {
    final colors = context.brickColors;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final ink = brickAccentInk(colors, tint, isDark);
    return TextButton(
      key: const ValueKey<String>('onboarding_privacy_link'),
      style: TextButton.styleFrom(
        foregroundColor: ink,
        minimumSize: const Size(
          BrickSpacing.minTouchTarget,
          BrickSpacing.minTouchTarget,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        textStyle: BrickTypography.uiStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: ink,
        ),
      ),
      onPressed: _showPrivacyPolicySheet,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Flexible(
            child: Text(
              'onboarding.privacy_policy_link'.tr(),
              style: BrickTypography.uiStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
          ),
          Transform.flip(
            flipX: isRtl,
            child: Icon(BrickIcons.chevronRight, size: 15, color: ink),
          ),
        ],
      ),
    );
  }

  Widget _healthState(bool healthEnabled, Color greenInk) {
    final colors = context.brickColors;
    final label =
        (healthEnabled ? 'onboarding.health_on' : 'onboarding.health_off').tr();
    final isPersian = _persianScript.hasMatch(label);
    final color = healthEnabled ? greenInk : colors.textMuted;
    return Text(
      isPersian ? label : label.toUpperCase(),
      key: const ValueKey<String>('onboarding_health_state'),
      style: isPersian
          ? BrickTypography.uiStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            )
          : BrickTypography.monoLog(color: color).copyWith(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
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
    final ink = brickAccentInk(colors, tint, isDark);
    final sheen = isDark
        ? Colors.white.withValues(alpha: 0.035)
        : Colors.transparent;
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
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                gradient: active
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[
                          Color.lerp(
                            colors.surface,
                            tint,
                            isDark ? 0.14 : 0.10,
                          )!,
                          colors.surfaceElevated,
                        ],
                      )
                    : LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const <double>[0, 0.42, 1],
                        colors: <Color>[
                          Color.alphaBlend(sheen, colors.surface),
                          colors.surface,
                          colors.surface,
                        ],
                      ),
                border: Border.all(
                  color: active
                      ? tint.withValues(alpha: isDark ? 0.34 : 0.28)
                      : colors.glassBorder,
                ),
                boxShadow: brickCardShadow(
                  colors: colors,
                  accent: tint,
                  active: active,
                  isDark: isDark,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    height: 74,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF111116)
                          : const Color(0xFFE9EBEF),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: colors.glassBorder),
                    ),
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: _themePreview(mode, tint),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Text(
                      nameKey.tr(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BrickTypography.uiStyle(
                        fontSize: BrickTypography.sizeBody,
                        fontWeight: FontWeight.w700,
                        color: active ? ink : colors.textPrimary,
                        height: 1.3,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(2, 1, 2, 0),
                    child: Text(
                      subKey.tr(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: BrickTypography.uiStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w400,
                        color: colors.textMuted,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (active)
              PositionedDirectional(
                top: -5,
                end: -3,
                child: ExcludeSemantics(
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tint,
                      border: Border.all(color: colors.screenBottom, width: 2),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.25),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Icon(
                      Icons.check_rounded,
                      size: 13,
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
    final height = large ? 66.0 : 52.0;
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

  Widget _buildReadyPage(Color tint, Duration accentDuration, bool reveal) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final batteryIgnored =
        ref.watch(batteryOptimizationIgnoredProvider).value == true;
    Widget r(int i, Widget child) => reveal ? _reveal(i, child) : child;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 4),
        r(
          0,
          _sectionHeader('onboarding.step3_kicker'.tr(), BrickIcons.lock, tint),
        ),
        const SizedBox(height: 8),
        r(
          1,
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _displayTitle('onboarding.step3_title'.tr()),
          ),
        ),
        const SizedBox(height: 7),
        r(
          2,
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _subtitle('onboarding.step3_subtitle'.tr()),
          ),
        ),
        const SizedBox(height: 10),
        r(
          3,
          _permissionCard(
            tint: tint,
            isDark: isDark,
            icon: BrickIcons.lock,
            titleKey: 'onboarding.vpn_title',
            badgeKey: 'onboarding.one_time_badge',
            bodyKey: 'onboarding.vpn_body',
            footKey: 'onboarding.vpn_foot',
            buttonKey: const ValueKey<String>('onboarding_vpn_allow'),
            label:
                (_vpnGranted
                        ? 'onboarding.vpn_allowed'
                        : 'onboarding.vpn_allow')
                    .tr(),
            done: _vpnGranted,
            onPressed: _vpnRequesting ? null : _allowVpn,
          ),
        ),
        const SizedBox(height: 8),
        r(
          4,
          _permissionCard(
            tint: tint,
            isDark: isDark,
            icon: BrickIcons.batterySaver,
            titleKey: 'onboarding.battery_title',
            badgeKey: 'onboarding.optional_badge',
            bodyKey: 'onboarding.battery_body',
            footKey: 'onboarding.battery_foot',
            buttonKey: const ValueKey<String>('onboarding_battery_open'),
            label:
                (batteryIgnored
                        ? 'onboarding.battery_allowed'
                        : 'onboarding.battery_open')
                    .tr(),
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
        ),
        const SizedBox(height: 8),
        r(5, _permNote(tint, isDark)),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _permissionCard({
    required Color tint,
    required bool isDark,
    required IconData icon,
    required String titleKey,
    required String badgeKey,
    required String bodyKey,
    required String footKey,
    required Key buttonKey,
    required String label,
    required bool done,
    required VoidCallback? onPressed,
  }) {
    final colors = context.brickColors;
    final ink = brickAccentInk(colors, tint, isDark);
    final greenInk = isDark ? const Color(0xFF7FE8C4) : colors.stateConnected;
    final footLabel = footKey.tr();
    final isPersianFoot = _persianScript.hasMatch(footLabel);
    final footStyle = isPersianFoot
        ? BrickTypography.uiStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: colors.textMuted,
            height: 1.55,
          )
        : BrickTypography.monoCaption(color: colors.textMuted).copyWith(
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            height: 1.55,
          );
    final buttonFg = done ? greenInk : ink;
    final buttonBg = done
        ? colors.stateConnected.withValues(alpha: isDark ? 0.14 : 0.10)
        : tint.withValues(alpha: isDark ? 0.14 : 0.10);
    final buttonBorder = done
        ? colors.stateConnected.withValues(alpha: isDark ? 0.34 : 0.28)
        : tint.withValues(alpha: isDark ? 0.34 : 0.28);

    return BrickSurfaceCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _Squircle(icon: icon, accent: tint),
              const SizedBox(width: 12),
              Expanded(
                child: Wrap(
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
                        height: 1.35,
                      ),
                    ),
                    _PillBadge(label: badgeKey.tr()),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            bodyKey.tr(),
            style: BrickTypography.uiStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w400,
              color: colors.textSecondary,
              height: 1.65,
            ),
          ),
          const SizedBox(height: 12),
          Container(height: 1, color: colors.glassBorder),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              Text(
                isPersianFoot ? footLabel : footLabel.toUpperCase(),
                style: footStyle,
              ),
              OutlinedButton(
                key: buttonKey,
                style: OutlinedButton.styleFrom(
                  foregroundColor: buttonFg,
                  disabledForegroundColor: buttonFg,
                  backgroundColor: buttonBg,
                  disabledBackgroundColor: buttonBg,
                  minimumSize: const Size(48, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  side: BorderSide(color: buttonBorder),
                  textStyle: BrickTypography.uiStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: buttonFg,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: done ? null : onPressed,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (done) ...<Widget>[
                      ExcludeSemantics(
                        child: Icon(
                          Icons.check_rounded,
                          size: 15,
                          color: buttonFg,
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        style: BrickTypography.uiStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: buttonFg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _permNote(Color tint, bool isDark) {
    final colors = context.brickColors;
    final ink = brickAccentInk(colors, tint, isDark);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: colors.brandBrick.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.brandBrick.withValues(alpha: 0.14)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(BrickIcons.lock, size: 16, color: ink),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: <InlineSpan>[
                  TextSpan(
                    text: 'onboarding.perm_note_bold'.tr(),
                    style: BrickTypography.uiStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: colors.textSecondary,
                      height: 1.6,
                    ),
                  ),
                  const TextSpan(text: ' '),
                  TextSpan(
                    text: 'onboarding.perm_note_body'.tr(),
                    style: BrickTypography.uiStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                      color: colors.textSecondary,
                      height: 1.6,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// State-tinted squircle used as the leading affordance of cards and sheets.
class _Squircle extends StatelessWidget {
  const _Squircle({required this.icon, required this.accent});

  final IconData icon;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.34 : 0.28),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(color: accent.withValues(alpha: 0.07), spreadRadius: 4),
        ],
      ),
      child: Center(
        child: Icon(
          icon,
          size: 20,
          color: brickAccentInk(colors, accent, isDark),
        ),
      ),
    );
  }
}

/// Small mono pill badge (OPTIONAL / ONE-TIME) beside card titles.
class _PillBadge extends StatelessWidget {
  const _PillBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.brickColors;
    final isPersian = RegExp(r'[\u0600-\u06FF]').hasMatch(label);
    return Container(
      height: isPersian ? 21 : 20,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: colors.controlSurface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(BrickRadius.pill),
        border: Border.all(color: colors.glassBorder),
      ),
      child: Center(
        widthFactor: 1,
        child: Text(
          isPersian ? label : label.toUpperCase(),
          style: isPersian
              ? BrickTypography.uiStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: colors.textMuted,
                )
              : BrickTypography.monoCaption(color: colors.textMuted).copyWith(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  height: 1.2,
                ),
        ),
      ),
    );
  }
}

/// Green privacy chip used inside the privacy policy sheet.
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

/// Shield + six-brick emblem (same mark as the launch emblem) drawn in the
/// step accent inside the welcome orb.
class _ShieldEmblemPainter extends CustomPainter {
  const _ShieldEmblemPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 136.0;
    final shield = Path()
      ..moveTo(68 * s, 10 * s)
      ..lineTo(118 * s, 28 * s)
      ..lineTo(118 * s, 64 * s)
      ..cubicTo(118 * s, 94 * s, 96 * s, 116 * s, 68 * s, 128 * s)
      ..cubicTo(40 * s, 116 * s, 18 * s, 94 * s, 18 * s, 64 * s)
      ..lineTo(18 * s, 28 * s)
      ..close();
    final stroke = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.6 * s
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(shield, stroke);
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    const bricks = <List<double>>[
      <double>[40, 38, 22, 13],
      <double>[66, 38, 30, 13],
      <double>[36, 55, 28, 13],
      <double>[68, 55, 32, 13],
      <double>[42, 72, 20, 13],
      <double>[66, 72, 28, 13],
    ];
    for (final brick in bricks) {
      canvas.drawRect(
        Rect.fromLTWH(brick[0] * s, brick[1] * s, brick[2] * s, brick[3] * s),
        fill,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ShieldEmblemPainter oldDelegate) =>
      oldDelegate.color != color;
}
