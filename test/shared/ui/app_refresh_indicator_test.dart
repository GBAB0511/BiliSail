import 'dart:async';

import 'package:bilisail/shared/ui/app_refresh_indicator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Harness {
  _Harness(this.controller, this.refresh);

  final ScrollController controller;

  /// Completes the refresh; the default one finishes immediately.
  final Future<void> Function() refresh;
  int refreshes = 0;
  final haptics = <Object?>[];

  double get offset => controller.offset;
  double get pull => -offset;
}

Future<_Harness> _mount(
  WidgetTester tester, {
  double triggerDistance = 88,
  Future<void> Function()? refresh,
}) async {
  final controller = ScrollController();
  addTearDown(controller.dispose);
  late final _Harness harness;
  harness = _Harness(controller, refresh ?? () async {});
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('bilisail/haptics'),
    (call) async {
      harness.haptics.add(call.method);
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('bilisail/haptics'),
      null,
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Scaffold(
        body: AppRefreshIndicator(
          triggerDistance: triggerDistance,
          onRefresh: () {
            harness.refreshes++;
            return harness.refresh();
          },
          child: ListView.builder(
            key: const ValueKey('list'),
            controller: controller,
            physics: const AlwaysScrollableScrollPhysics(),
            itemExtent: 60,
            itemCount: 30,
            itemBuilder: (context, index) => Text('item $index'),
          ),
        ),
      ),
    ),
  );
  return harness;
}

Future<TestGesture> _startPull(WidgetTester tester, {double by = 0}) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byKey(const ValueKey('list'))),
  );
  if (by > 0) {
    await gesture.moveBy(Offset(0, by));
    await tester.pump();
  }
  return gesture;
}

void main() {
  testWidgets('the list follows the finger and springs back below threshold', (
    tester,
  ) async {
    final harness = await _mount(tester);
    final gesture = await _startPull(tester, by: 40);
    expect(harness.pull, greaterThan(20));
    expect(harness.pull, lessThan(40));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(harness.refreshes, 0);
    expect(harness.offset, closeTo(0, 0.5));
  });

  testWidgets('each further step of the finger moves the list less', (
    tester,
  ) async {
    final harness = await _mount(tester);
    final gesture = await _startPull(tester);
    var previous = 0.0;
    final steps = <double>[];
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      steps.add(harness.pull - previous);
      previous = harness.pull;
    }
    // The first step is close to one to one, later steps decay logarithmically.
    expect(steps.first, greaterThan(17));
    for (var i = 1; i < steps.length; i++) {
      expect(steps[i], lessThan(steps[i - 1]));
    }
    expect(steps.last, lessThan(steps.first * 0.8));
    // Every stage paints without throwing.
    expect(tester.takeException(), isNull);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(harness.offset, closeTo(0, 0.5));
  });

  testWidgets('the pull saturates instead of hitting a wall', (tester) async {
    final harness = await _mount(tester);
    final gesture = await _startPull(tester, by: 600);
    final settled = harness.pull;
    // Approaching the asymptote, never crossing it.
    expect(settled, greaterThan(180));
    expect(settled, lessThan(88 * 2.4));

    await gesture.moveBy(const Offset(0, 120));
    await tester.pump();
    final extra = harness.pull - settled;
    // Still gives way — no cliff — but a full 120 px of finger buys very little.
    expect(extra, greaterThan(0));
    expect(extra, lessThan(12));
    expect(tester.takeException(), isNull);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('releasing past the trigger refreshes once and holds the gap', (
    tester,
  ) async {
    final done = Completer<void>();
    final harness = await _mount(tester, refresh: () => done.future);
    final gesture = await _startPull(tester, by: 200);
    expect(harness.pull, greaterThan(88));

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(harness.refreshes, 1);
    // Parked a little below the threshold while the refresh runs. The spring
    // settles within the scroll tolerance rather than exactly on the target.
    expect(harness.pull, closeTo(88 * 0.88, 7));
    // The loading state is painted, never a Material spinner.
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pump(const Duration(milliseconds: 600));
    expect(harness.pull, closeTo(88 * 0.88, 7));

    done.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(harness.offset, closeTo(0, 0.5));
  });

  testWidgets('a fling that runs into the top neither refreshes nor parks', (
    tester,
  ) async {
    final harness = await _mount(tester);
    harness.controller.jumpTo(600);
    await tester.pumpAndSettle();

    // The drag ends well above the top; momentum carries the list the rest of
    // the way, so nothing may be armed by the ballistic.
    await tester.fling(
      find.byKey(const ValueKey('list')),
      const Offset(0, 320),
      2600,
    );
    await tester.pumpAndSettle();
    expect(harness.offset, closeTo(0, 0.5));
    expect(harness.refreshes, 0);
  });

  testWidgets('a list that is already scrolled does not pull', (tester) async {
    final harness = await _mount(tester);
    harness.controller.jumpTo(400);
    await tester.pumpAndSettle();
    final gesture = await _startPull(tester, by: 200);
    expect(harness.offset, greaterThan(0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(harness.refreshes, 0);
  });

  testWidgets('the threshold crossing fires one click haptic', (tester) async {
    final harness = await _mount(tester);
    final gesture = await _startPull(tester);
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
    }
    expect(harness.pull, greaterThan(88));
    expect(harness.haptics, hasLength(1));

    // Wobbling around the threshold must not buzz again.
    await gesture.moveBy(const Offset(0, -8));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 12));
    await tester.pump();
    expect(harness.haptics, hasLength(1));

    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a custom trigger distance shifts the release threshold', (
    tester,
  ) async {
    final harness = await _mount(tester, triggerDistance: 120);
    var gesture = await _startPull(tester, by: 100);
    expect(harness.pull, lessThan(120));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(harness.refreshes, 0);

    gesture = await _startPull(tester, by: 260);
    expect(harness.pull, greaterThan(120));
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(harness.refreshes, 1);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a refresh that ends off stage does not stay parked', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    var refreshes = 0;
    final first = Completer<void>();
    final visible = ValueNotifier<bool>(true);
    addTearDown(visible.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (context, shown, child) =>
                TickerMode(enabled: shown, child: child!),
            child: AppRefreshIndicator(
              onRefresh: () {
                refreshes++;
                return refreshes == 1 ? first.future : Future<void>.value();
              },
              child: ListView.builder(
                key: const ValueKey('list'),
                controller: controller,
                physics: const AlwaysScrollableScrollPhysics(),
                itemExtent: 60,
                itemCount: 30,
                itemBuilder: (context, index) => Text('item $index'),
              ),
            ),
          ),
        ),
      ),
    );

    var gesture = await _startPull(tester, by: 200);
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(refreshes, 1);

    // The page is covered while the refresh is still running, so the retraction
    // never reports back: the banner must still let go on its own.
    visible.value = false;
    await tester.pump();
    first.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    visible.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    gesture = await _startPull(tester, by: 200);
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(refreshes, 2);
    await tester.pump(const Duration(seconds: 1));
  });

  test('the capsule lengthens along its axis instead of widening', () {
    final early = capsuleGauge(pull: 44, trigger: 88);
    final armed = capsuleGauge(pull: 88, trigger: 88);
    final limit = capsuleGauge(pull: 198, trigger: 88);

    // A capsule, not a swelling blob: the outline barely gains any width.
    expect(armed.width - early.width, lessThan(1));
    expect(limit.width, lessThanOrEqualTo(10.5));
    expect(armed.height, greaterThan(early.height));
    expect(limit.height, greaterThan(armed.height));
    // Past the threshold the outline is a long vertical pill.
    expect(limit.height / limit.width, greaterThan(5));
    expect(armed.height / armed.width, greaterThan(2));
  });

  test('the gauge and its label stay inside the exposed pull', () {
    // The capsule always sits in the gap it has uncovered.
    for (final pull in <double>[26.4, 44, 65.1, 88, 130, 198]) {
      final gauge = capsuleGauge(pull: pull, trigger: 88);
      expect(gauge.top, greaterThanOrEqualTo(0));
      expect(gauge.top + gauge.height, lessThanOrEqualTo(pull));
    }
    // From the moment the label fades in, it too must fit below the capsule.
    for (final pull in <double>[59.8, 65.1, 77.4, 88, 130, 198]) {
      final gauge = capsuleGauge(pull: pull, trigger: 88);
      expect(gauge.labelTop + 14, lessThanOrEqualTo(pull + 0.01));
    }
  });
}
