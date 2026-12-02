import 'package:bilisail/core/platform/fold_state_service.dart';
import 'package:bilisail/features/playback/presentation/fold_state_badge.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

FoldState _state({
  double? angle,
  double widthDp = 673,
  double heightDp = 841,
  int displayId = 0,
  bool hasHingeSensor = true,
}) => FoldState(
  angle: angle,
  widthDp: widthDp,
  heightDp: heightDp,
  displayId: displayId,
  hasHingeSensor: hasHingeSensor,
);

void main() {
  group('FoldState.screen', () {
    test('a tablet sized window is the inner panel', () {
      expect(_state(angle: 180).screen, FoldScreen.inner);
      expect(_state(angle: 180).screenLabel, '内屏');
    });

    test('a phone sized window is the outer panel', () {
      final cover = _state(angle: 90, widthDp: 412, heightDp: 915);
      expect(cover.screen, FoldScreen.outer);
      expect(cover.screenLabel, '外屏');
    });

    test('a shut hinge is the outer panel whatever the window measures', () {
      // The inner panel keeps its size for a moment after the fold closes, so
      // the angle has to win over the measurement.
      final closed = _state(angle: 4, widthDp: 673, heightDp: 841);
      expect(closed.screen, FoldScreen.outer);
    });

    test('a few degrees of sensor noise does not count as shut', () {
      expect(_state(angle: 22).screen, FoldScreen.inner);
    });

    test('rotation does not change the answer', () {
      expect(
        _state(angle: 180, widthDp: 841, heightDp: 673).screen,
        FoldScreen.inner,
      );
      expect(
        _state(angle: 90, widthDp: 915, heightDp: 412).screen,
        FoldScreen.outer,
      );
    });

    test('a missing measurement is unknown, not a guess', () {
      expect(FoldState.unknown.screen, FoldScreen.unknown);
      expect(FoldState.unknown.label, '当前屏幕：未知；当前折叠角度：未知');
    });
  });

  group('FoldState.label', () {
    test('matches the requested wording', () {
      expect(_state(angle: 128).label, '当前屏幕：内屏；当前折叠角度：128度');
    });

    test('rounds the sensor value', () {
      expect(_state(angle: 127.6).angleLabel, '128度');
      expect(_state(angle: 127.4).angleLabel, '127度');
    });

    test('reports a missing angle without inventing one', () {
      final noSensor = _state(angle: null, hasHingeSensor: false);
      expect(noSensor.angleLabel, '未知');
      expect(noSensor.label, '当前屏幕：内屏；当前折叠角度：未知');
    });
  });

  group('FoldStateService', () {
    test('a non Android platform reports unknown without a channel', () async {
      final service = FoldStateService(platform: TargetPlatform.macOS);
      expect(service.isSupported, isFalse);
      expect(await service.read(), FoldState.unknown);
      expect(await service.changes.first, FoldState.unknown);
    });
  });

  testWidgets('the badge shows the label on the player', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: Size(600, 800)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: Colors.black),
              FoldStateBadge(showMetrics: false),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    final label = tester.widget<Text>(
      find.byKey(const ValueKey('fold-state-label')),
    );
    // No platform channel answers in a widget test, so the label degrades to
    // the unknown state instead of throwing.
    expect(label.data, '当前屏幕：未知；当前折叠角度：未知');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
