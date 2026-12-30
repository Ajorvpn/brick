// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:mobile/features/updater/presentation/providers/update_state.dart';
import 'package:mobile/features/updater/presentation/widgets/update_presentation.dart';
import 'package:mobile/features/updater/presentation/widgets/update_sheet.dart';
import 'package:ui_theme/ui_theme.dart';

/// Compact Home banner shown when an update is available or ready to install.
///
/// Tapping the banner opens the update sheet; "Later" dismisses the banner for
/// the current app session without persisting anything or changing state.
class UpdateBanner extends ConsumerStatefulWidget {
  /// Creates the Home update banner.
  const UpdateBanner({super.key});

  @override
  ConsumerState<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends ConsumerState<UpdateBanner> {
  String? _dismissedVersion;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(updateControllerProvider);
    final info = updateInfoOf(state);
    final showable = state is UpdateAvailable || state is UpdateReadyToInstall;
    if (!showable || info == null) return const SizedBox.shrink();
    final controller = ref.read(updateControllerProvider.notifier);
    if (_dismissedVersion == info.version ||
        controller.dismissedVersion == info.version) {
      return const SizedBox.shrink();
    }

    final colors = context.brickColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = colors.brandBrick;
    final accentFg = brickAccentInk(colors, accent, isDark);
    final title = state is UpdateAvailable
        ? 'updater.update_available'.tr()
        : 'updater.ready_to_install'.tr();
    final subtitle = 'updater.version_available'.tr(
      namedArgs: <String, String>{'version': info.version},
    );

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 0),
      child: BrickSurfaceCard(
        key: const ValueKey<String>('home_update_banner'),
        accent: accent,
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            children: <Widget>[
              Expanded(
                child: InkWell(
                  key: const ValueKey<String>('home_update_banner_open'),
                  onTap: () => unawaited(showUpdateSheet(context)),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      14,
                      12,
                      8,
                      12,
                    ),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: accent.withValues(
                              alpha: isDark ? 0.14 : 0.10,
                            ),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: accent.withValues(
                                alpha: isDark ? 0.34 : 0.28,
                              ),
                            ),
                          ),
                          child: Center(
                            child: Icon(
                              BrickIcons.arrowDownward,
                              size: 18,
                              color: accentFg,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BrickTypography.uiStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: colors.textPrimary,
                                  height: 1.3,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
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
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: TextButton(
                  key: const ValueKey<String>(
                    'home_update_banner_later_button',
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.textSecondary,
                    minimumSize: const Size(
                      BrickSpacing.minTouchTarget,
                      BrickSpacing.minTouchTarget,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    textStyle: BrickTypography.uiStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: colors.textSecondary,
                    ),
                  ),
                  onPressed: () {
                    setState(() => _dismissedVersion = info.version);
                    unawaited(controller.later());
                  },
                  child: Text('updater.later'.tr()),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
