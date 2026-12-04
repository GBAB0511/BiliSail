import 'package:material_ui/material_ui.dart';

/// Colour and radius roles for the video cards shared by feed, search, history
/// and profile grids.
///
/// The card establishes its reading order with tone alone: the title keeps full
/// emphasis, the UP name drops to a secondary neutral and the viewing counts to
/// a tertiary one. Registering those roles here keeps the values out of the
/// widget, lets both brightnesses be tuned in one place, and lets the card
/// interpolate cleanly when the app switches theme.
///
/// The accent stays `ColorScheme.primary`: the product's identity colour is the
/// Bilibili pink used by the rest of the app, so a second accent on the card
/// would read as a different product rather than as emphasis.
@immutable
final class FeedCardTheme extends ThemeExtension<FeedCardTheme> {
  const FeedCardTheme({
    required this.title,
    required this.secondaryText,
    required this.tertiaryText,
    required this.divider,
    required this.coverRadius,
    required this.durationScrim,
    required this.coverHighlight,
    required this.progressTrack,
    required this.progressFill,
  });

  /// Title colour, the strongest tone on the card.
  final Color title;

  /// UP name and other supporting copy.
  final Color secondaryText;

  /// Viewing counts and publish time.
  final Color tertiaryText;

  final Color divider;

  /// Cover corner radius in logical pixels.
  final double coverRadius;

  /// Backdrop of the duration label.
  ///
  /// A translucent scrim rather than a blurred glass layer: a feed shows a
  /// screenful of covers at once, and one backdrop filter per card would cost
  /// far more GPU time than a 40 px label is worth. The tone matches the glass
  /// material so the label still reads as part of the same language.
  final Color durationScrim;

  /// Hairline highlight along the cover's top edge; the glass edge without a
  /// material layer.
  final Color coverHighlight;

  final Color progressTrack;
  final Color progressFill;

  static const light = FeedCardTheme(
    title: Color(0xFF20242B),
    // One step darker than the reference ramp: measured against the app's
    // canvas, #858D99/#A6ADB7 land at 3.0:1 and 2.0:1, which is too faint for
    // 11.5-12 sp copy. These values keep the same neutral hue at 4.2:1 and
    // 3.1:1 while still reading as background information.
    secondaryText: Color(0xFF6E7681),
    tertiaryText: Color(0xFF838C97),
    divider: Color(0xFFEDEFF2),
    coverRadius: 12,
    durationScrim: Color(0x99101418),
    coverHighlight: Color(0x1FFFFFFF),
    progressTrack: Color(0x40000000),
    progressFill: Color(0xFFFFFFFF),
  );

  static const dark = FeedCardTheme(
    title: Color(0xFFF0F1F3),
    secondaryText: Color(0xFF969DA8),
    tertiaryText: Color(0xFF707783),
    divider: Color(0xFF30343C),
    coverRadius: 12,
    // Slightly deeper than the light scrim so white text keeps its contrast on
    // bright covers without turning the label into a solid block.
    durationScrim: Color(0xB30A0D11),
    coverHighlight: Color(0x1AFFFFFF),
    progressTrack: Color(0x59000000),
    progressFill: Color(0xFFFFFFFF),
  );

  static FeedCardTheme of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  /// Reads the registered extension, falling back to the brightness ramp in
  /// hosts that build a bare [ThemeData] (dialogs, tests).
  static FeedCardTheme resolve(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<FeedCardTheme>() ?? of(theme.brightness);
  }

  @override
  FeedCardTheme copyWith({
    Color? title,
    Color? secondaryText,
    Color? tertiaryText,
    Color? divider,
    double? coverRadius,
    Color? durationScrim,
    Color? coverHighlight,
    Color? progressTrack,
    Color? progressFill,
  }) => FeedCardTheme(
    title: title ?? this.title,
    secondaryText: secondaryText ?? this.secondaryText,
    tertiaryText: tertiaryText ?? this.tertiaryText,
    divider: divider ?? this.divider,
    coverRadius: coverRadius ?? this.coverRadius,
    durationScrim: durationScrim ?? this.durationScrim,
    coverHighlight: coverHighlight ?? this.coverHighlight,
    progressTrack: progressTrack ?? this.progressTrack,
    progressFill: progressFill ?? this.progressFill,
  );

  @override
  FeedCardTheme lerp(FeedCardTheme? other, double t) {
    if (other == null) return this;
    return FeedCardTheme(
      title: Color.lerp(title, other.title, t)!,
      secondaryText: Color.lerp(secondaryText, other.secondaryText, t)!,
      tertiaryText: Color.lerp(tertiaryText, other.tertiaryText, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      coverRadius: coverRadius + (other.coverRadius - coverRadius) * t,
      durationScrim: Color.lerp(durationScrim, other.durationScrim, t)!,
      coverHighlight: Color.lerp(coverHighlight, other.coverHighlight, t)!,
      progressTrack: Color.lerp(progressTrack, other.progressTrack, t)!,
      progressFill: Color.lerp(progressFill, other.progressFill, t)!,
    );
  }
}
