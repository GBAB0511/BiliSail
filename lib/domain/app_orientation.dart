enum AppOrientationPreference { automatic, portrait, landscape }

/// The orientation a fullscreen window is pinned to.
///
/// Plain Dart on purpose: fold logic reasons about this value before any
/// window service is involved.
enum FullScreenOrientation { portrait, landscape }
