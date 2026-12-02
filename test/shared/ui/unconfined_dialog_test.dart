import 'dart:async';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:bilisail/shared/ui/app_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// A half-folded panel: the crease runs across the middle of the window.
const _crease = DisplayFeature(
  bounds: Rect.fromLTWH(0, 430, 608, 0),
  type: DisplayFeatureType.fold,
  state: DisplayFeatureState.postureHalfOpened,
);

Future<void> _pumpHost(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(608, 860);
  // Reported at the view, so the route's own MediaQuery sees the fold. A
  // MediaQuery inside `home` would sit below the Navigator and be invisible to
  // the route.
  tester.view.displayFeatures = const [_crease];
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Center(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(
              showUnconfinedDialog<void>(
                context: context,
                barrierLabel: '测试弹窗',
                builder: (_) => const Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(
                    key: ValueKey('card'),
                    width: 300,
                    height: 200,
                    child: Text('card'),
                  ),
                ),
              ),
            ),
            child: const SizedBox(key: ValueKey('host'), width: 80, height: 40),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('the unconfined dialog is not pushed into one sub-screen', (
    tester,
  ) async {
    // A DialogRoute lands in the upper sub-screen here, which is exactly why the
    // danmaku composer ended up over the picture instead of on the deck panel.
    await _pumpHost(tester);
    await tester.tap(find.byKey(const ValueKey('host')), warnIfMissed: false);
    await tester.pumpAndSettle();

    final card = tester.getRect(find.byKey(const ValueKey('card')));

    expect(card.bottom, 860);
    expect(card.top, greaterThan(430));
  });

  testWidgets('the unconfined dialog dims nothing', (tester) async {
    await _pumpHost(tester);
    await tester.tap(find.byKey(const ValueKey('host')), warnIfMissed: false);
    await tester.pumpAndSettle();

    final barriers = tester
        .widgetList<ModalBarrier>(find.byType(ModalBarrier))
        .toList();

    expect(barriers, isNotEmpty);
    for (final barrier in barriers) {
      expect(barrier.color, anyOf(isNull, const Color(0x00000000)));
    }
  });
}
