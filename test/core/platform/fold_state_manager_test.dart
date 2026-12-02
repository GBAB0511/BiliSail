import 'dart:ui'
    show DisplayFeature, DisplayFeatureState, DisplayFeatureType, Rect;

import 'package:bilisail/core/platform/fold_state_manager.dart';
import 'package:bilisail/core/platform/fold_state_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a media query the way Flutter reports a folded panel: posture and
/// crease geometry travel together in `displayFeatures`.
MediaQueryData _media({
  Size size = const Size(608, 860),
  List<DisplayFeature> features = const [],
  EdgeInsets padding = EdgeInsets.zero,
}) => MediaQueryData(size: size, padding: padding, displayFeatures: features);

DisplayFeature _crease({
  required Rect bounds,
  DisplayFeatureType type = DisplayFeatureType.hinge,
  DisplayFeatureState state = DisplayFeatureState.postureHalfOpened,
}) => DisplayFeature(bounds: bounds, type: type, state: state);

void main() {
  group('resolveFoldSnapshot', () {
    test('a device without a foldable panel stays unknown', () {
      final snapshot = resolveFoldSnapshot(_media(), FoldState.unknown);

      expect(snapshot.posture, FoldPosture.unknown);
      expect(snapshot.axis, CreaseAxis.none);
      expect(snapshot.isLaptop, isFalse);
      expect(snapshot.creaseBounds, isNull);
    });

    test('a half-opened horizontal hinge is the laptop hold', () {
      final snapshot = resolveFoldSnapshot(
        _media(
          features: [_crease(bounds: const Rect.fromLTWH(0, 428, 608, 4))],
        ),
        const FoldState(angle: 96, hasHingeSensor: true),
      );

      expect(snapshot.posture, FoldPosture.halfOpen);
      expect(snapshot.axis, CreaseAxis.horizontal);
      expect(snapshot.isLaptop, isTrue);
      expect(snapshot.creaseBounds, const Rect.fromLTWH(0, 428, 608, 4));
      expect(snapshot.angle, 96);
    });

    test('a zero-thickness fold line still counts as a crease', () {
      // Most panels report a fold as a line rather than a band. Rejecting a
      // zero-height box would drop the only reading the device gives.
      final snapshot = resolveFoldSnapshot(
        _media(
          features: [
            _crease(
              bounds: const Rect.fromLTWH(0, 430, 608, 0),
              type: DisplayFeatureType.fold,
            ),
          ],
        ),
        const FoldState(angle: 105, hasHingeSensor: true),
      );

      expect(snapshot.posture, FoldPosture.halfOpen);
      expect(snapshot.axis, CreaseAxis.horizontal);
      expect(snapshot.isLaptop, isTrue);
    });

    test('a vertical crease is half opened but not the laptop hold', () {
      final snapshot = resolveFoldSnapshot(
        _media(
          features: [_crease(bounds: const Rect.fromLTWH(304, 0, 0, 860))],
        ),
        const FoldState(angle: 90, hasHingeSensor: true),
      );

      expect(snapshot.posture, FoldPosture.halfOpen);
      expect(snapshot.axis, CreaseAxis.vertical);
      expect(snapshot.isLaptop, isFalse);
    });

    test('a flat hinge is not half opened even though it is reported', () {
      final snapshot = resolveFoldSnapshot(
        _media(
          features: [
            _crease(
              bounds: const Rect.fromLTWH(0, 430, 608, 4),
              state: DisplayFeatureState.postureFlat,
            ),
          ],
        ),
        const FoldState(angle: 178, hasHingeSensor: true),
      );

      expect(snapshot.posture, FoldPosture.expanded);
      expect(snapshot.creaseBounds, isNull);
      expect(snapshot.isLaptop, isFalse);
    });

    test('a crease pinned to an edge is treated as a glitch', () {
      final snapshot = resolveFoldSnapshot(
        _media(features: [_crease(bounds: const Rect.fromLTWH(0, 6, 608, 2))]),
        const FoldState(angle: 90, hasHingeSensor: true),
      );

      expect(snapshot.posture, FoldPosture.expanded);
      expect(snapshot.creaseBounds, isNull);
    });

    test('cutouts are not creases', () {
      final snapshot = resolveFoldSnapshot(
        _media(
          features: [
            // A cutout has no posture; it is a notch, not a bend.
            _crease(
              bounds: const Rect.fromLTWH(300, 0, 8, 30),
              type: DisplayFeatureType.cutout,
              state: DisplayFeatureState.unknown,
            ),
          ],
        ),
        FoldState.unknown,
      );

      expect(snapshot.posture, FoldPosture.unknown);
    });

    test('a shut panel reads as folded from the cover-screen window', () {
      final native = FoldState(
        angle: 0,
        hasHingeSensor: true,
        widthDp: 420,
        heightDp: 900,
      );
      final snapshot = resolveFoldSnapshot(
        _media(size: const Size(420, 900)),
        native,
      );

      expect(snapshot.posture, FoldPosture.folded);
      expect(native.screen, FoldScreen.outer);
    });

    test('a hinge sensor alone proves the panel exists', () {
      // No display feature at all, but the sensor answered: the device is open
      // flat rather than a phone.
      final snapshot = resolveFoldSnapshot(
        _media(size: const Size(900, 1000)),
        const FoldState(angle: 179, hasHingeSensor: true),
      );

      expect(snapshot.posture, FoldPosture.expanded);
    });
  });

  group('FoldStateManager', () {
    test('merges the reported window with the native reading', () async {
      // A non-Android platform answers nothing, which is exactly the shape of
      // the merge test: only the window contributes the posture.
      final manager = FoldStateManager(
        service: FoldStateService(platform: TargetPlatform.macOS),
        laptopSettleDelay: Duration.zero,
      );
      addTearDown(manager.dispose);
      manager.start();
      await Future<void>.delayed(Duration.zero);

      expect(manager.snapshot.posture, FoldPosture.unknown);

      manager.reportDisplay(
        _media(
          features: [_crease(bounds: const Rect.fromLTWH(0, 430, 608, 0))],
        ),
      );

      expect(manager.snapshot.posture, FoldPosture.halfOpen);
      expect(manager.snapshot.isLaptop, isTrue);
    });

    test('a hold re-announces itself when the window changes shape', () async {
      // The snapshot describes the crease, not the window, but the orientation
      // pin a consumer takes from windowSize must never describe a window that
      // no longer exists.
      final manager = FoldStateManager(
        service: FoldStateService(platform: TargetPlatform.macOS),
        laptopSettleDelay: Duration.zero,
      );
      addTearDown(manager.dispose);
      manager.start();
      await Future<void>.delayed(Duration.zero);

      final crease = _crease(bounds: const Rect.fromLTWH(0, 430, 608, 0));
      manager.reportDisplay(_media(features: [crease]));

      var notifications = 0;
      manager.addListener(() => notifications++);

      manager.reportDisplay(
        _media(size: const Size(700, 900), features: [crease]),
      );

      expect(notifications, 1);
      expect(manager.windowSize, const Size(700, 900));
      expect(manager.snapshot.isLaptop, isTrue);

      // Same size: nothing a pin could use has changed, so an unrelated report
      // must stay quiet.
      manager.reportDisplay(
        _media(
          size: const Size(700, 900),
          features: [crease],
          padding: const EdgeInsets.only(top: 24),
        ),
      );

      expect(notifications, 1);
    });

    test('notifies only when the reading changes', () async {
      final manager = FoldStateManager(
        service: FoldStateService(platform: TargetPlatform.macOS),
        laptopSettleDelay: Duration.zero,
      );
      addTearDown(manager.dispose);
      manager.start();
      await Future<void>.delayed(Duration.zero);

      var notifications = 0;
      manager.addListener(() => notifications++);

      final media = _media(
        features: [_crease(bounds: const Rect.fromLTWH(0, 430, 608, 0))],
      );
      manager.reportDisplay(media);
      // Same window geometry again, as happens on every unrelated rebuild.
      manager.reportDisplay(media);

      expect(notifications, 1);
    });
  });

  group('laptop hold confirmation', () {
    /// Settle window short enough to wait out in a test, long enough to observe.
    const settle = Duration(milliseconds: 40);

    FoldStateManager build() {
      final manager = FoldStateManager(
        service: FoldStateService(platform: TargetPlatform.macOS),
        laptopSettleDelay: settle,
      );
      addTearDown(manager.dispose);
      manager.start();
      return manager;
    }

    MediaQueryData hold() => _media(
      features: [_crease(bounds: const Rect.fromLTWH(0, 430, 608, 0))],
    );

    test('a hold is withheld until it has settled', () async {
      final manager = build();
      await Future<void>.delayed(Duration.zero);

      manager.reportDisplay(hold());

      // Reported, but not published: the device may still be mid-gesture.
      expect(manager.snapshot.isLaptop, isFalse);
      expect(manager.isSettlingLaptop, isTrue);

      await Future<void>.delayed(settle * 2);

      expect(manager.snapshot.isLaptop, isTrue);
      expect(manager.isSettlingLaptop, isFalse);
    });

    test(
      'a hold abandoned during the settle window is never published',
      () async {
        final manager = build();
        await Future<void>.delayed(Duration.zero);

        manager.reportDisplay(hold());
        // The fold continued into a flat or shut posture before the deadline.
        manager.reportDisplay(_media());

        expect(manager.isSettlingLaptop, isFalse);

        await Future<void>.delayed(settle * 2);

        expect(manager.snapshot.isLaptop, isFalse);
      },
    );

    test('window reports during the settle do not push the deadline out', () async {
      final manager = build();
      await Future<void>.delayed(Duration.zero);

      manager.reportDisplay(hold());
      // Folding reports every step; restarting the clock on each one would keep
      // postponing the layout for as long as the user keeps moving.
      await Future<void>.delayed(settle ~/ 2);
      manager.reportDisplay(hold());
      await Future<void>.delayed(settle ~/ 2 + settle ~/ 4);

      expect(manager.snapshot.isLaptop, isTrue);
    });

    test('leaving the hold is published at once', () async {
      final manager = build();
      await Future<void>.delayed(Duration.zero);

      manager.reportDisplay(hold());
      await Future<void>.delayed(settle * 2);
      expect(manager.snapshot.isLaptop, isTrue);

      var notifications = 0;
      manager.addListener(() => notifications++);
      manager.reportDisplay(_media());

      // Not delayed: unfolding is exactly what the user is watching.
      expect(manager.snapshot.isLaptop, isFalse);
      expect(notifications, 1);
    });
  });
}
