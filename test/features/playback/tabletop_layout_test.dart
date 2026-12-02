import 'package:bilisail/features/playback/presentation/tabletop_playback_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pumps the split layout and returns the box each zone received.
Future<Map<String, Rect>> _pump(
  WidgetTester tester, {
  required Size size,
  required double creaseTop,
  required double creaseBottom,
  double videoAspect = 16 / 9,
  double safeTop = 0,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: size,
        padding: EdgeInsets.only(top: safeTop),
      ),
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox.fromSize(
          size: size,
          child: TabletopPlaybackLayout(
            creaseTop: creaseTop,
            creaseBottom: creaseBottom,
            videoAspect: videoAspect,
            video: const ColoredBox(
              key: ValueKey('video'),
              color: Colors.black,
            ),
            deck: const ColoredBox(key: ValueKey('deck'), color: Colors.black),
          ),
        ),
      ),
    ),
  );
  Rect boxOf(String key) {
    final box = tester.renderObject<RenderBox>(find.byKey(ValueKey(key)));
    return box.localToGlobal(Offset.zero) & box.size;
  }

  return {'video': boxOf('video'), 'deck': boxOf('deck')};
}

void main() {
  testWidgets('picture stops above the crease and the deck starts below it', (
    tester,
  ) async {
    const size = Size(1414, 1000);
    final zones = await _pump(
      tester,
      size: size,
      creaseTop: 0.496,
      creaseBottom: 0.504,
    );
    expect(zones['video']!.top, 0);
    expect(zones['video']!.bottom, lessThanOrEqualTo(size.height * 0.496));
    expect(zones['deck']!.top, greaterThanOrEqualTo(size.height * 0.504));
    expect(zones['deck']!.bottom, closeTo(size.height, 0.5));
  });

  testWidgets('the picture keeps every pixel the crease allows', (
    tester,
  ) async {
    const size = Size(1414, 1000);
    final zones = await _pump(
      tester,
      size: size,
      creaseTop: 0.496,
      creaseBottom: 0.504,
    );
    // 496 minus the 8dp crease gap; a hard 50:50 split would have stopped at
    // 500 and left the picture clipped by the bend instead.
    expect(zones['video']!.height, closeTo(488, 0.5));
  });

  testWidgets('a low crease still leaves a usable deck', (tester) async {
    const size = Size(1414, 1000);
    final zones = await _pump(
      tester,
      size: size,
      creaseTop: 0.3,
      creaseBottom: 0.31,
    );
    expect(zones['video']!.height, closeTo(292, 0.5));
    expect(zones['deck']!.height, greaterThanOrEqualTo(132));
  });

  testWidgets('a wide picture keeps the crease as its limit', (tester) async {
    const size = Size(1414, 1000);
    final zones = await _pump(
      tester,
      size: size,
      creaseTop: 0.496,
      creaseBottom: 0.504,
      videoAspect: 2.4,
    );
    // Natural height 1414 / 2.4 = 589 exceeds the allowance, so the crease wins.
    expect(zones['video']!.height, closeTo(488, 0.5));
  });

  testWidgets('a safe-area inset is deducted from the picture zone', (
    tester,
  ) async {
    const size = Size(1414, 1000);
    final zones = await _pump(
      tester,
      size: size,
      creaseTop: 0.496,
      creaseBottom: 0.504,
      safeTop: 30,
    );
    expect(zones['video']!.height, closeTo(496 - 30 - 8, 0.5));
  });
}
