import 'dart:ui'
    show DisplayFeature, DisplayFeatureState, DisplayFeatureType, Rect;

import 'package:bilisail/core/platform/fold_state_manager.dart';
import 'package:bilisail/core/platform/fold_state_service.dart';
import 'package:bilisail/domain/app_orientation.dart';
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

    test('a turned device keeps the hold when the posture is re-reported flat', () {
      // Turning a standing device makes some platforms re-derive the posture
      // from the fold's orientation and report flat, while the hinge angle has
      // not moved. The angle is the physical truth; dropping the split over the
      // re-report is what read as "rotating broke the layout".
      final snapshot = resolveFoldSnapshot(
        _media(
          features: [
            _crease(
              bounds: const Rect.fromLTWH(0, 428, 608, 4),
              state: DisplayFeatureState.postureFlat,
            ),
          ],
        ),
        const FoldState(angle: 96, hasHingeSensor: true),
      );

      expect(snapshot.posture, FoldPosture.halfOpen);
      expect(snapshot.axis, CreaseAxis.horizontal);
      expect(snapshot.isLaptop, isTrue);
      expect(snapshot.isPhysicallyHalfOpen, isTrue);
    });

    test('a re-reported flat posture cannot resurrect a vertical crease', () {
      final snapshot = resolveFoldSnapshot(
        _media(
          features: [
            _crease(
              bounds: const Rect.fromLTWH(304, 0, 0, 860),
              state: DisplayFeatureState.postureFlat,
            ),
          ],
        ),
        const FoldState(angle: 96, hasHingeSensor: true),
      );

      expect(snapshot.posture, FoldPosture.halfOpen);
      expect(snapshot.axis, CreaseAxis.vertical);
      expect(snapshot.isLaptop, isFalse);
    });

    test('a flat posture without a hinge angle stays flat', () {
      final snapshot = resolveFoldSnapshot(
        _media(
          features: [
            _crease(
              bounds: const Rect.fromLTWH(0, 428, 608, 4),
              state: DisplayFeatureState.postureFlat,
            ),
          ],
        ),
        FoldState.unknown,
      );

      expect(snapshot.posture, FoldPosture.expanded);
      expect(snapshot.creaseBounds, isNull);
    });

    test('an unreadable posture defers to the hinge angle', () {
      final snapshot = resolveFoldSnapshot(
        _media(
          features: [
            _crease(
              bounds: const Rect.fromLTWH(0, 428, 608, 4),
              state: DisplayFeatureState.unknown,
            ),
          ],
        ),
        const FoldState(angle: 96, hasHingeSensor: true),
      );

      expect(snapshot.posture, FoldPosture.halfOpen);
      expect(snapshot.axis, CreaseAxis.horizontal);
      expect(snapshot.isLaptop, isTrue);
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

  group('holdWindowOrientation', () {
    const portraitWindow = Size(608, 860);
    const landscapeWindow = Size(860, 608);
    const halfOpenHorizontal = FoldSnapshot(
      posture: FoldPosture.halfOpen,
      axis: CreaseAxis.horizontal,
    );
    const halfOpenVertical = FoldSnapshot(
      posture: FoldPosture.halfOpen,
      axis: CreaseAxis.vertical,
    );

    test('a crease across the window keeps the current orientation', () {
      expect(
        holdWindowOrientation(halfOpenHorizontal, portraitWindow),
        FullScreenOrientation.portrait,
      );
      expect(
        holdWindowOrientation(halfOpenHorizontal, landscapeWindow),
        FullScreenOrientation.landscape,
      );
    });

    test('a crease down the window asks for the opposite orientation', () {
      // A landscape video pins the window before the device is folded, so the
      // hold is reached with a vertical crease; the window has to turn first.
      expect(
        holdWindowOrientation(halfOpenVertical, landscapeWindow),
        FullScreenOrientation.portrait,
      );
      expect(
        holdWindowOrientation(halfOpenVertical, portraitWindow),
        FullScreenOrientation.landscape,
      );
    });

    test('a device that is not half opened holds nothing', () {
      const expanded = FoldSnapshot(
        posture: FoldPosture.expanded,
        axis: CreaseAxis.horizontal,
      );
      expect(holdWindowOrientation(expanded, portraitWindow), isNull);
      expect(
        holdWindowOrientation(FoldSnapshot.unknown, portraitWindow),
        isNull,
      );
    });

    test('without a reported window nothing can be held', () {
      expect(holdWindowOrientation(halfOpenHorizontal, Size.zero), isNull);
    });
  });
}
