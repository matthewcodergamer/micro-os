import 'package:flutter/painting.dart';

/// Desktop wallpaper catalogue.
///
/// Every wallpaper ships with a 360 px blurred copy under
/// `assets/wallpapers/blur/`. The shell paints that copy behind the menu bar,
/// Dock, widgets and panels, aligned with the full-size image, which reads as
/// frosted glass without a live BackdropFilter (see `lib/ui/glass.dart`).
/// Sources and licenses are listed in `assets/wallpapers/README.md`.
class MistyWallpaper {
  const MistyWallpaper({
    required this.id,
    required this.name,
    required this.aspect,
    this.focus = Alignment.center,
  });

  final String id;
  final String name;

  /// Width / height of the image, used to decode it at screen size.
  final double aspect;

  /// Focal point kept on screen when the image is cropped to fill a phone.
  final Alignment focus;

  String get asset => 'assets/wallpapers/$id.jpg';
  String get blurAsset => 'assets/wallpapers/blur/$id.jpg';
}

const List<MistyWallpaper> kWallpapers = <MistyWallpaper>[
  MistyWallpaper(id: 'valley', name: 'Valley', aspect: 1.5, focus: Alignment(-0.08, 0)),
  MistyWallpaper(id: 'pier', name: 'Pier', aspect: 1.5),
  MistyWallpaper(id: 'halfdome', name: 'Half Dome', aspect: 1.5, focus: Alignment(0.12, 0)),
  MistyWallpaper(id: 'dolomites', name: 'Dolomites', aspect: 1.5),
  MistyWallpaper(id: 'meadow', name: 'Meadow', aspect: 1.5),
  MistyWallpaper(id: 'misty', name: 'Misty Sky', aspect: 0.45),
  MistyWallpaper(id: 'dusk', name: 'Dusk', aspect: 0.4615),
];

const String kDefaultWallpaperId = 'valley';

MistyWallpaper wallpaperById(String id) {
  for (final wallpaper in kWallpapers) {
    if (wallpaper.id == id) return wallpaper;
  }
  return kWallpapers.first;
}

String wallpaperAssetFor(String id) => wallpaperById(id).asset;
