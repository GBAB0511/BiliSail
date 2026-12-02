import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:bilisail/features/playback/presentation/laptop_playback_layout.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, InkWell;
import 'package:flutter_test/flutter_test.dart';

const _videoKey = ValueKey('fixture-video');
const _deckKey = ValueKey('fixture-deck');

/// Pumps the laptop layout at a real device size with a real crease.
///
/// The surface is pinned to [view] so the layout sees exactly the window the
/// panel reports; anything else would mix two coordinate spaces and hide the
/// bug this file is meant to catch.
Future<void> _pumpLayout(
  WidgetTester tester, {
  required Size view,
  required Rect crease,
  double aspect = 16 / 9,
  EdgeInsets padding = EdgeInsets.zero,
  Widget? video,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = view;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: view,
        padding: padding,
        displayFeatures: [
          DisplayFeature(
            bounds: crease,
            type: DisplayFeatureType.fold,
            state: DisplayFeatureState.postureHalfOpened,
          ),
        ],
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: LaptopPlaybackLayout(
          creaseBounds: crease,
          videoAspect: aspect,
          video:
              video ??
              const ColoredBox(key: _videoKey, color: Color(0xff000000)),
          deck: const SizedBox(key: _deckKey, height: 10),
        ),
      ),
    ),
  );
}

void main() {
  // A foldable inner panel in portrait, the hold the feature exists for.
  const view = Size(608, 860);

  testWidgets('the picture stops above the crease and the deck below it', (
    tester,
  ) async {
    const crease = Rect.fromLTWH(0, 428, 608, 0);
    await _pumpLayout(tester, view: view, crease: crease);

    final video = tester.getRect(find.byKey(_videoKey));
    final deck = tester.getRect(find.byKey(_deckKey));

    expect(video.bottom, lessThanOrEqualTo(crease.top));
    expect(deck.top, greaterThanOrEqualTo(crease.bottom));
    // The bend radius is left empty on both sides.
    expect(video.bottom, lessThanOrEqualTo(428 - 8));
    expect(deck.top, greaterThanOrEqualTo(428 + 8));
  });

  testWidgets('a 16:9 picture keeps its ratio inside the upper panel', (
    tester,
  ) async {
    await _pumpLayout(
      tester,
      view: view,
      crease: const Rect.fromLTWH(0, 428, 608, 0),
    );

    final video = tester.getRect(find.byKey(_videoKey));

    expect(video.width, closeTo(608, 0.5));
    expect(video.height, closeTo(608 / (16 / 9), 0.5));
    expect(video.width / video.height, closeTo(16 / 9, 0.01));
  });

  testWidgets('the split follows a low crease instead of halving the screen', (
    tester,
  ) async {
    // Crease at 70% of the height: the picture keeps the room, the deck gets
    // the rest. A hard 50:50 would put the picture under the bend.
    const crease = Rect.fromLTWH(0, 600, 608, 0);
    await _pumpLayout(tester, view: view, crease: crease);

    final video = tester.getRect(find.byKey(_videoKey));
    final deck = tester.getRect(find.byKey(_deckKey));

    expect(video.bottom, lessThanOrEqualTo(592));
    expect(deck.top, 608);
  });

  testWidgets('the split follows a high crease as well', (tester) async {
    const crease = Rect.fromLTWH(0, 240, 608, 0);
    await _pumpLayout(tester, view: view, crease: crease);

    final video = tester.getRect(find.byKey(_videoKey));

    // The zone is 232 tall, so a 16:9 picture is limited by height and stops
    // well short of the full width.
    expect(video.height, lessThanOrEqualTo(232));
    expect(video.width, lessThan(608));
    expect(video.width / video.height, closeTo(16 / 9, 0.01));
    expect(video.bottom, lessThanOrEqualTo(232));
  });

  testWidgets('a hinge band leaves the whole band clear', (tester) async {
    const crease = Rect.fromLTWH(0, 420, 608, 16);
    await _pumpLayout(tester, view: view, crease: crease);

    expect(
      tester.getRect(find.byKey(_videoKey)).bottom,
      lessThanOrEqualTo(412),
    );
    expect(tester.getRect(find.byKey(_deckKey)).top, greaterThanOrEqualTo(436));
  });

  testWidgets('a tall picture is limited by width, not pushed across', (
    tester,
  ) async {
    await _pumpLayout(
      tester,
      view: view,
      crease: const Rect.fromLTWH(0, 428, 608, 0),
      aspect: 9 / 16,
    );

    final video = tester.getRect(find.byKey(_videoKey));

    expect(video.height, closeTo(420, 0.5));
    expect(video.width, closeTo(420 * 9 / 16, 0.5));
    expect(video.bottom, lessThanOrEqualTo(420));
  });

  testWidgets('safe insets are honoured on the upper panel', (tester) async {
    await _pumpLayout(
      tester,
      view: view,
      crease: const Rect.fromLTWH(0, 428, 608, 0),
      padding: const EdgeInsets.only(top: 48, bottom: 20, left: 12, right: 12),
    );

    final video = tester.getRect(find.byKey(_videoKey));

    expect(video.top, greaterThanOrEqualTo(48));
    expect(video.left, greaterThanOrEqualTo(12));
    expect(video.right, lessThanOrEqualTo(608 - 12));
  });

  testWidgets('the deck panel fills the width of the lower panel', (
    tester,
  ) async {
    await _pumpLayout(
      tester,
      view: view,
      crease: const Rect.fromLTWH(0, 428, 608, 0),
    );

    final deck = tester.getRect(find.byKey(_deckKey));

    expect(deck.width, 608);
    // From the gap below the crease to the bottom edge.
    expect(deck.top, 436);
    expect(tester.getSize(find.byType(LaptopPlaybackLayout)).height, 860);
  });

  testWidgets('the picture panel swallows every gesture', (tester) async {
    // The upper panel is face up and out of reach while the device stands on a
    // table, so a tap there must not pause, seek or fight the deck.
    var taps = 0;
    await _pumpLayout(
      tester,
      view: view,
      crease: const Rect.fromLTWH(0, 428, 608, 0),
      video: GestureDetector(
        onTap: () => taps++,
        child: const ColoredBox(key: _videoKey, color: Color(0xff000000)),
      ),
    );

    // The tap is expected to miss its target: that is the assertion's point.
    await tester.tap(find.byKey(_videoKey), warnIfMissed: false);
    await tester.pump();

    expect(taps, 0);
  });

  testWidgets('holding an empty spot on the deck starts the rate hold', (
    tester,
  ) async {
    var begins = 0;
    var ends = 0;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = view;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: view),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: view.width,
            height: view.height,
            child: LaptopHoldSurface(
              onHoldPrepare: () {},
              onHoldBegin: () => begins++,
              onHoldMove: (_) {},
              onHoldEnd: () => ends++,
              child: const Align(
                alignment: Alignment.topLeft,
                child: SizedBox(key: _deckKey, width: 80, height: 40),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.longPressAt(const Offset(300, 700));
    await tester.pump();

    expect(begins, 1);
    expect(ends, 1);
  });

  testWidgets('holding a button on the deck does not start the rate hold', (
    tester,
  ) async {
    var begins = 0;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = view;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: view),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: view.width,
            height: view.height,
            child: LaptopHoldSurface(
              onHoldPrepare: () {},
              onHoldBegin: () => begins++,
              onHoldMove: (_) {},
              onHoldEnd: () {},
              child: Center(
                child: SizedBox(
                  width: 120,
                  height: 60,
                  child: Material(
                    child: InkWell(
                      onTap: () {},
                      child: const Center(child: Text('button')),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.longPress(find.text('button'));
    await tester.pump();

    expect(begins, 0);
  });
}
