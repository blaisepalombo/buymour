// Renders BuyMour's garage brand images from the same painter the app's
// opening animation uses. Run after changing the garage drawing:
//
//   flutter test tool/render_brand_assets_test.dart
//   dart run flutter_launcher_icons
//   dart run flutter_native_splash:create
import 'dart:io';
import 'dart:ui' as ui;

import 'package:buymour2/garage_intro.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _render(
  WidgetTester tester,
  String path,
  int pixels,
  void Function(Canvas canvas, Size size) paint,
) async {
  await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final size = Size.square(pixels.toDouble());
    paint(Canvas(recorder), size);
    final image = await recorder.endRecording().toImage(pixels, pixels);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(path).writeAsBytes(png!.buffer.asUint8List());
  });
}

/// Paints the garage inside [size], scaled down to [fraction] and centered.
void _paintCentered(
  Canvas canvas,
  Size size,
  double fraction,
  GaragePainter painter,
) {
  final mark = size.width * fraction;
  canvas.save();
  canvas.translate((size.width - mark) / 2, (size.height - mark) / 2);
  painter.paint(canvas, Size.square(mark));
  canvas.restore();
}

void main() {
  testWidgets('render brand assets', (tester) async {
    const dir = 'assets/branding';

    // App icon: the green garage on the app's cream background.
    await _render(tester, '$dir/buymour_icon_1024.png', 1024, (canvas, size) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = garageIconBackground,
      );
      _paintCentered(
        canvas,
        size,
        1.0,
        const GaragePainter(bodyColor: garageGreen),
      );
    });

    // Website favicon: the app icon with rounded corners.
    await _render(tester, 'landing/images/icon.png', 256, (canvas, size) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          Radius.circular(size.width * 0.22),
        ),
        Paint()..color = garageIconBackground,
      );
      _paintCentered(
        canvas,
        size,
        0.9,
        const GaragePainter(bodyColor: garageGreen),
      );
    });

    // Android adaptive icon foreground: kept inside the 66% safe zone.
    await _render(tester, '$dir/buymour_icon_foreground_1024.png', 1024, (
      canvas,
      size,
    ) {
      _paintCentered(
        canvas,
        size,
        0.78,
        const GaragePainter(bodyColor: garageGreen),
      );
    });

    // Launch screens: the closed garage the opening animation starts from.
    await _render(tester, '$dir/garage_splash.png', 768, (canvas, size) {
      const GaragePainter(bodyColor: garageGreen).paint(canvas, size);
    });
    await _render(tester, '$dir/garage_splash_dark.png', 768, (canvas, size) {
      const GaragePainter(bodyColor: garageGreenDark).paint(canvas, size);
    });

    // Android 12+ shows launch icons in a circle, so leave room around it.
    await _render(tester, '$dir/garage_splash_android12.png', 1152, (
      canvas,
      size,
    ) {
      _paintCentered(
        canvas,
        size,
        0.62,
        const GaragePainter(bodyColor: garageGreen),
      );
    });
    await _render(tester, '$dir/garage_splash_android12_dark.png', 1152, (
      canvas,
      size,
    ) {
      _paintCentered(
        canvas,
        size,
        0.62,
        const GaragePainter(bodyColor: garageGreenDark),
      );
    });
  });
}
