// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_theme/ui_theme.dart';

Widget _harness({
  required Widget child,
  ThemeMode themeMode = ThemeMode.dark,
  bool reduceMotion = false,
  TextDirection textDirection = TextDirection.ltr,
}) {
  return MaterialApp(
    theme: BrickTheme.light(),
    darkTheme: BrickTheme.dark(),
    themeMode: themeMode,
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: Directionality(
          textDirection: textDirection,
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    ),
  );
}

void main() {
  group('Preview theme tokens and widgets', () {
    test('every BrickOrbState maps to a complete visual token set', () {
      for (final state in BrickOrbState.values) {
        final visual = state.visual;
        expect(visual.accent.a, greaterThan(0));
        expect(visual.gradient.colors, hasLength(3));
        expect(visual.ink.a, greaterThan(0));
        expect(visual.chipBg.a, greaterThan(0));
      }
      expect(BrickOrbState.connected.visual, BrickStateVisual.connected);
      expect(BrickOrbState.disconnected.visual, BrickStateVisual.idle);
      expect(BrickOrbState.killSwitch.visual, BrickStateVisual.danger);
    });

    testWidgets(
      'BrickPowerDial renders all 7 states in dark and light and fires taps',
      (tester) async {
        for (final themeMode in [ThemeMode.dark, ThemeMode.light]) {
          for (final state in BrickOrbState.values) {
            var taps = 0;
            await tester.pumpWidget(
              _harness(
                themeMode: themeMode,
                child: BrickPowerDial(
                  state: state,
                  semanticLabel: 'Power',
                  onTap: () => taps++,
                ),
              ),
            );
            await tester.pump(const Duration(milliseconds: 300));
            expect(tester.takeException(), isNull);
            await tester.tap(find.byType(BrickPowerDial));
            await tester.pump(const Duration(milliseconds: 200));
            expect(taps, 1);
            await tester.pumpWidget(const SizedBox.shrink());
          }
        }
      },
    );

    testWidgets('BrickPowerDial settles under reduced motion', (tester) async {
      await tester.pumpWidget(
        _harness(
          reduceMotion: true,
          child: BrickPowerDial(state: BrickOrbState.connected, onTap: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'BrickLocationCard marks the selected card with a check and taps',
      (tester) async {
        var taps = 0;
        await tester.pumpWidget(
          _harness(
            reduceMotion: true,
            child: SizedBox(
              width: 212,
              height: 212,
              child: BrickLocationCard(
                flagCode: 'SG',
                label: 'Location',
                name: 'Singapore',
                selected: true,
                visual: BrickStateVisual.connected,
                onTap: () => taps++,
              ),
            ),
          ),
        );
        expect(find.text('Singapore'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('location_card_selected_check')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('location_card_chevron')),
          findsNothing,
        );
        await tester.tap(find.byType(BrickLocationCard));
        expect(taps, 1);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          _harness(
            reduceMotion: true,
            child: SizedBox(
              width: 212,
              height: 212,
              child: BrickLocationCard(
                flagCode: 'JP',
                label: 'Location',
                name: 'Tokyo',
                selected: false,
                visual: BrickStateVisual.idle,
                onTap: () {},
              ),
            ),
          ),
        );
        expect(find.text('Tokyo'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('location_card_chevron')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('location_card_selected_check')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('BrickSmartAutoCard exposes selected key and tap target', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        _harness(
          reduceMotion: true,
          child: SizedBox(
            width: 320,
            child: BrickSmartAutoCard(
              title: 'Auto',
              subtitle: 'Picks the best server automatically',
              visual: BrickStateVisual.idle,
              selected: true,
              tapKey: const ValueKey<String>('auto_tap'),
              selectedKey: const ValueKey<String>('auto_selected'),
              onTap: () => taps++,
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey<String>('auto_selected')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey<String>('auto_tap')));
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'BrickLocationRow supports selection, RTL and 48dp touch targets',
      (tester) async {
        var taps = 0;
        await tester.pumpWidget(
          _harness(
            reduceMotion: true,
            textDirection: TextDirection.rtl,
            child: SizedBox(
              width: 320,
              child: BrickLocationRow(
                flagCode: 'DE',
                title: 'Germany',
                hint: 'Available',
                selected: true,
                accentColor: BrickSemanticColors.dark.stateConnected,
                tapKey: const ValueKey<String>('row_tap'),
                selectedKey: const ValueKey<String>('row_selected'),
                onTap: () => taps++,
              ),
            ),
          ),
        );
        expect(
          find.byKey(const ValueKey<String>('row_selected')),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byType(BrickLocationRow)).height,
          greaterThanOrEqualTo(48.0),
        );
        await tester.tap(find.byKey(const ValueKey<String>('row_tap')));
        expect(taps, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('BrickSearchField reports typing and clear actions', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var cleared = 0;
      await tester.pumpWidget(
        _harness(
          child: SizedBox(
            width: 320,
            child: BrickSearchField(
              controller: controller,
              hintText: 'Search location...',
              onChanged: (_) => cleared = 0,
              onClear: () => cleared++,
              clearKey: const ValueKey<String>('search_clear'),
              fieldKey: const ValueKey<String>('search_field'),
            ),
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('search_field')),
        'Germany',
      );
      await tester.pump();
      expect(controller.text, 'Germany');
      await tester.tap(find.byKey(const ValueKey<String>('search_clear')));
      expect(cleared, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('BrickSceneBackground paints a gradient-only state glow', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          reduceMotion: true,
          child: const BrickSceneBackground(
            state: BrickOrbState.connected,
            glowKey: ValueKey<String>('scene_glow'),
            child: SizedBox.expand(),
          ),
        ),
      );
      final glow = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey<String>('scene_glow')),
      );
      final decoration = glow.decoration as BoxDecoration;
      expect(decoration.gradient, isNotNull);
      expect(decoration.color, isNull);
      expect(tester.takeException(), isNull);
    });
  });
}
