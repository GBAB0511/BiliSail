import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:bilisail/core/presentation/fold_posture.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

DisplayFeature _hinge(Rect bounds, {bool halfOpen = true}) => DisplayFeature(
  bounds: bounds,
  type: DisplayFeatureType.hinge,
  state: halfOpen
      ? DisplayFeatureState.postureHalfOpened
      : DisplayFeatureState.postureFlat,
);

/// Xiaomi 18 Fold inner panel in landscape: 1.414:1 with a centred crease.
const _innerLandscape = Size(1414, 1000);

MediaQueryData _media(Size size, {List<DisplayFeature> features = const []}) =>
    MediaQueryData(size: size, displayFeatures: features);

void main() {
  group('resolveFoldPosture', () {
    test('half-open horizontal hinge on the inner panel is tabletop', () {
      final posture = resolveFoldPosture(
        _media(
          _innerLandscape,
          features: [_hinge(const Rect.fromLTRB(0, 496, 1414, 504))],
        ),
      );
      expect(posture.isTabletop, isTrue);
      expect(posture.isInnerDisplay, isTrue);
      expect(posture.hingeBounds, const Rect.fromLTRB(0, 496, 1414, 504));
    });

    test('a flat crease keeps the default layout', () {
      final posture = resolveFoldPosture(
        _media(
          _innerLandscape,
          features: [
            _hinge(const Rect.fromLTRB(0, 496, 1414, 504), halfOpen: false),
          ],
        ),
      );
      expect(posture.isTabletop, isFalse);
      expect(posture.isInnerDisplay, isTrue);
    });

    test('a continuously folding crease is accepted when half-open', () {
      final posture = resolveFoldPosture(
        _media(
          _innerLandscape,
          features: [
            DisplayFeature(
              bounds: const Rect.fromLTRB(0, 500, 1414, 500),
              type: DisplayFeatureType.fold,
              state: DisplayFeatureState.postureHalfOpened,
            ),
          ],
        ),
      );
      expect(posture.isTabletop, isTrue);
    });

    test('a vertical crease is book posture, not tabletop', () {
      final posture = resolveFoldPosture(
        _media(
          const Size(1000, 1414),
          features: [_hinge(const Rect.fromLTRB(496, 0, 504, 1414))],
        ),
      );
      expect(posture.isTabletop, isFalse);
    });

    test('cutouts never create a split', () {
      final posture = resolveFoldPosture(
        _media(
          _innerLandscape,
          features: [
            DisplayFeature(
              bounds: const Rect.fromLTRB(600, 0, 660, 30),
              type: DisplayFeatureType.cutout,
              state: DisplayFeatureState.unknown,
            ),
          ],
        ),
      );
      expect(posture.isTabletop, isFalse);
      expect(posture.isInnerDisplay, isFalse);
    });

    test('a crease pinned to the top leaves no room for a split', () {
      final posture = resolveFoldPosture(
        _media(
          _innerLandscape,
          features: [_hinge(const Rect.fromLTRB(0, 80, 1414, 88))],
        ),
      );
      expect(posture.isTabletop, isFalse);
    });

    test('a phone-sized view with a reported hinge is not an inner panel', () {
      final posture = resolveFoldPosture(
        _media(
          const Size(420, 900),
          features: [_hinge(const Rect.fromLTRB(0, 448, 420, 452))],
        ),
      );
      expect(posture.isInnerDisplay, isFalse);
      expect(posture.isTabletop, isFalse);
    });

    test('no display features keeps the default layout', () {
      final posture = resolveFoldPosture(_media(const Size(412, 915)));
      expect(posture, FoldPosture.unfolded);
      expect(posture.hingeBounds, isNull);
    });
  });

  testWidgets('detector publishes posture after metrics settle', (
    tester,
  ) async {
    FoldPosture seen = FoldPosture.unfolded;
    await tester.pumpWidget(
      MediaQuery(
        data: _media(
          _innerLandscape,
          features: [_hinge(const Rect.fromLTRB(0, 496, 1414, 504))],
        ),
        child: FoldPostureDetector(
          child: Builder(
            builder: (context) {
              seen = FoldPostureDetector.of(context);
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(seen.isTabletop, isTrue);
    expect(
      FoldPostureDetector.of(tester.element(find.byType(SizedBox))).isTabletop,
      isTrue,
    );
  });

  test('suppression survives folding but clears when unfolded', () {
    final controller = FoldPostureController();
    addTearDown(controller.dispose);
    const tabletop = FoldPosture(
      isTabletop: true,
      isInnerDisplay: true,
      hingeBounds: Rect.fromLTRB(0, 496, 1414, 504),
    );
    controller
      ..apply(tabletop)
      ..suppressTabletop();
    expect(controller.isTabletopVisible, isFalse);
    // The layout reads `effective`, so the opt-out has to reach it too.
    expect(controller.effective.isTabletop, isFalse);
    expect(controller.effective.hingeBounds, tabletop.hingeBounds);
    // A crease moved by a few pixels must not re-arm the opt-out.
    controller.apply(
      const FoldPosture(
        isTabletop: true,
        isInnerDisplay: true,
        hingeBounds: Rect.fromLTRB(0, 500, 1414, 508),
      ),
    );
    expect(controller.isTabletopVisible, isFalse);
    controller.apply(FoldPosture.unfolded);
    controller.apply(tabletop);
    expect(controller.isTabletopVisible, isTrue);
  });
}
