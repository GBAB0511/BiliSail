import 'package:flutter/animation.dart';

/// Timing for the motion a person actually feels on content cards.
///
/// These durations are deliberately short and shared: a feed shows dozens of
/// cards, so an entrance or press that takes longer than a scroll gesture reads
/// as lag. Keeping the numbers here avoids every surface inventing its own feel.
abstract final class AppMotion {
  /// Card press-in. The release uses the same duration so the card does not
  /// "stick" under the finger.
  static const press = Duration(milliseconds: 120);

  /// How far a pressed card shrinks. Under 2% stays below the threshold where
  /// text visibly reflows.
  static const pressScale = 0.988;

  /// Fade and rise applied when a card first enters the viewport.
  static const entrance = Duration(milliseconds: 240);

  /// Extra delay per card in the first visible row, capped by
  /// [maxStaggerSteps] so a large screenful never feels slow to settle.
  static const stagger = Duration(milliseconds: 28);
  static const maxStaggerSteps = 4;

  /// How far a card rises during its entrance, as a fraction of its height.
  static const entranceOffset = 0.018;

  /// Sensor deflection is already filtered; this only widens the visual
  /// response so a small hand movement still reads as depth.
  static const tiltSettle = Duration(milliseconds: 260);

  static const enterCurve = Curves.easeOutCubic;
}
