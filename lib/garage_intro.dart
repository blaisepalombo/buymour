import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'motion.dart';

// BuyMour's garage mark. One drawing feeds the app icon, the launch screen,
// and the opening animation (tool/render_brand_assets_test.dart renders the
// PNGs), so they always match.

// The garage is the dark-mode tab bar highlight green (the dark theme's
// secondaryContainer), in both light and dark mode.
const garageGreen = Color(0xFF374B3E);
const garageGreenDark = garageGreen;
// The app icon's backdrop: the app's light cream background.
const garageIconBackground = appBackgroundLight;
const garageCream = Color(0xFFFFFCF7);
const garageDoor = Color(0xFFD6B27A);
const garageDoorGroove = Color(0xFFB98F55);
const garageDoorWindow = Color(0xFF6E5A3E);
const garageInterior = Color(0xFF1E1A17);
const appBackgroundLight = Color(0xFFF6F1EA);
const appBackgroundDark = Color(0xFF171512);

/// The door opening, as fractions of the mark's square. Its bottom sits on the
/// outer edge of the rounded wall outline so the door meets the ground.
const garageOpening = Rect.fromLTRB(0.29, 0.53, 0.71, 0.8225);

/// The garage's outline (roof and walls) in a unit square.
Path garageBodyPath(Size size) {
  final w = size.width;
  final h = size.height;
  return Path()
    ..moveTo(w * 0.50, h * 0.20)
    ..lineTo(w * 0.85, h * 0.43)
    ..lineTo(w * 0.85, h * 0.80)
    ..lineTo(w * 0.15, h * 0.80)
    ..lineTo(w * 0.15, h * 0.43)
    ..close();
}

Rect garageOpeningRect(Size size) => Rect.fromLTRB(
  size.width * garageOpening.left,
  size.height * garageOpening.top,
  size.width * garageOpening.right,
  size.height * garageOpening.bottom,
);

RRect garageOpeningShape(Rect opening) => RRect.fromRectAndCorners(
  opening,
  topLeft: Radius.circular(opening.width * 0.05),
  topRight: Radius.circular(opening.width * 0.05),
);

/// Paints the garage. [doorOpen] runs from 0 (closed) to 1 (fully rolled up),
/// revealing [interiorColor] behind the door.
class GaragePainter extends CustomPainter {
  const GaragePainter({
    this.doorOpen = 0,
    this.bodyColor = garageGreen,
    this.interiorColor = garageInterior,
    this.groundBleed = 0,
  });

  final double doorOpen;
  final Color bodyColor;
  final Color interiorColor;

  /// Extends the doorway this many pixels past the bottom of the walls. The
  /// opening ends exactly where the rounded outline does, so anti-aliasing
  /// can leave a hairline of the outline under it; when the interior matches
  /// the background (the intro), a small bleed hides that seam.
  final double groundBleed;

  @override
  void paint(Canvas canvas, Size size) {
    final markSize = Size.square(size.shortestSide);
    final opening = garageOpeningRect(markSize);
    final body = garageBodyPath(markSize);

    // Rounded joins soften the roof peak and corners.
    canvas.drawPath(body, Paint()..color = bodyColor);
    canvas.drawPath(
      body,
      Paint()
        ..color = bodyColor
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = markSize.width * 0.045,
    );

    final floor = opening.bottom + groundBleed;
    final shape = garageOpeningShape(
      Rect.fromLTRB(opening.left, opening.top, opening.right, floor),
    );

    // The door rolls up into the top of the opening; its panels, windows,
    // and handle ride along with it. Only the interior bleeds past the walls;
    // the door itself stops level with them.
    final open = doorOpen.clamp(0.0, 1.0);
    final doorBottom = opening.bottom - opening.height * open;
    final doorShowing = doorBottom - opening.top > 0.5;

    // The interior is only drawn where the door has lifted, so it can't peek
    // out along the door's smoothed side edges.
    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRect(
      Rect.fromLTRB(
        opening.left,
        doorShowing ? doorBottom - 0.5 : opening.top,
        opening.right,
        floor,
      ),
      Paint()..color = interiorColor,
    );
    canvas.restore();
    if (!doorShowing) return;

    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRect(
      Rect.fromLTRB(opening.left, opening.top, opening.right, doorBottom),
      Paint()..color = garageDoor,
    );

    final panelHeight = opening.height / 4;
    final groove = Paint()
      ..color = garageDoorGroove
      ..strokeWidth = math.max(1, markSize.width * 0.010);
    for (var panel = 1; panel < 4; panel++) {
      final y = doorBottom - panelHeight * panel;
      if (y <= opening.top) break;
      canvas.drawLine(
        Offset(opening.left, y),
        Offset(opening.right, y),
        groove,
      );
    }

    // A row of windows across the top panel makes it read as a garage door.
    final windowsTop = doorBottom - panelHeight * 4 + panelHeight * 0.28;
    final windowHeight = panelHeight * 0.44;
    const windowCount = 4;
    final gap = opening.width * 0.05;
    final windowWidth = (opening.width - gap * (windowCount + 1)) / windowCount;
    final windowPaint = Paint()..color = garageDoorWindow;
    for (var i = 0; i < windowCount; i++) {
      final left = opening.left + gap + i * (windowWidth + gap);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, windowsTop, windowWidth, windowHeight),
          Radius.circular(windowHeight * 0.2),
        ),
        windowPaint,
      );
    }

    // Handle on the bottom panel.
    final handleWidth = opening.width * 0.16;
    final handleHeight = math.max(1.5, markSize.width * 0.012);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(opening.center.dx, doorBottom - panelHeight * 0.45),
          width: handleWidth,
          height: handleHeight,
        ),
        Radius.circular(handleHeight / 2),
      ),
      Paint()..color = garageDoorWindow,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(GaragePainter oldDelegate) =>
      oldDelegate.doorOpen != doorOpen ||
      oldDelegate.bodyColor != bodyColor ||
      oldDelegate.interiorColor != interiorColor ||
      oldDelegate.groundBleed != groundBleed;
}

/// Logical size of the garage on launch: matches the native launch screen
/// image (a 768px image shown at 4x), so the hand-off is seamless.
const garageIntroLogoSize = 192.0;

/// The whole opening, about 2 seconds:
/// - 0–0.6s: the closed garage holds, long enough to see what it is.
/// - 0.6–1.2s: the door rolls up to an interior in the app's background color.
/// - 1.1–1.7s: the view zooms into the interior until it fills the screen.
/// - 1.7–2.0s: the app pops in.
const garageIntroDuration = Duration(milliseconds: 2000);
const garageIntroReducedDuration = Duration(milliseconds: 800);

const _holdEnd = 0.30;
const _doorEnd = 0.60;
const _zoomStart = 0.55;
const _zoomEnd = 0.85;

double _phase(double t, double start, double end) =>
    ((t - start) / (end - start)).clamp(0.0, 1.0);

/// The color you fall into once the door is open: the app's own background,
/// so the app appears without a color jump.
Color garageInteriorFor(Brightness brightness) =>
    brightness == Brightness.dark ? appBackgroundDark : appBackgroundLight;

/// Plays once when the app starts. The app loads underneath meanwhile and
/// pops in at the end. With Reduce Motion, the garage holds and then fades.
class GarageIntro extends StatefulWidget {
  const GarageIntro({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<GarageIntro> createState() => _GarageIntroState();
}

class _GarageIntroState extends State<GarageIntro>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late bool _visible = widget.enabled;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(vsync: this, duration: garageIntroDuration)
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed && mounted) {
              setState(() => _visible = false);
            }
          });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started || !_visible) return;
    _started = true;
    if (reduceMotionOf(context)) {
      _controller.duration = garageIntroReducedDuration;
    }
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return widget.child;
    final brightness = Theme.of(context).brightness;
    final reduced = reduceMotionOf(context);
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, app) {
        final t = _controller.value;
        final reveal = reduced
            ? Curves.easeOut.transform(_phase(t, 0.6, 1))
            : Curves.easeOutCubic.transform(_phase(t, _zoomEnd, 1));
        return Stack(
          fit: StackFit.expand,
          children: [
            // The app pops up from slightly smaller as the intro clears.
            Transform.scale(
              scale: reduced ? 1 : 0.96 + 0.04 * reveal,
              child: app,
            ),
            // Screen readers skip the intro and land on the app; taps wait
            // until it's done.
            ExcludeSemantics(
              key: const Key('garage-intro'),
              child: AbsorbPointer(
                child: Opacity(
                  opacity: 1 - reveal,
                  child: reduced
                      ? _scene(brightness, doorOpen: 0, zoom: 0)
                      : _scene(
                          brightness,
                          doorOpen: Curves.easeInOutCubic.transform(
                            _phase(t, _holdEnd, _doorEnd),
                          ),
                          zoom: Curves.easeInCubic.transform(
                            _phase(t, _zoomStart, _zoomEnd),
                          ),
                        ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _scene(
    Brightness brightness, {
    required double doorOpen,
    required double zoom,
  }) {
    return CustomPaint(
      painter: _IntroScenePainter(
        brightness: brightness,
        doorOpen: doorOpen,
        zoom: zoom,
      ),
      size: Size.infinite,
    );
  }
}

Rect _logoRect(Size screen) => Rect.fromCenter(
  center: screen.center(Offset.zero),
  width: garageIntroLogoSize,
  height: garageIntroLogoSize,
);

/// One frame of the intro: the app background with the garage centered at
/// the launch-screen size, zoomed into its doorway by [zoom] (0 to 1). At 1
/// the interior covers the whole screen.
class _IntroScenePainter extends CustomPainter {
  const _IntroScenePainter({
    required this.brightness,
    required this.doorOpen,
    required this.zoom,
  });

  final Brightness brightness;
  final double doorOpen;
  final double zoom;

  @override
  void paint(Canvas canvas, Size size) {
    final dark = brightness == Brightness.dark;
    final interior = garageInteriorFor(brightness);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = dark ? appBackgroundDark : appBackgroundLight,
    );

    final logo = _logoRect(size);
    final opening = garageOpeningRect(logo.size).shift(logo.topLeft);
    final cover =
        math.max(size.width / opening.width, size.height / opening.height) *
        1.2;
    final scale = 1 + (cover - 1) * zoom;
    // Head for the middle of the screen while zooming, like walking straight
    // in, so the interior covers the screen evenly.
    final focus = Offset.lerp(opening.center, size.center(Offset.zero), zoom)!;

    canvas.save();
    canvas.translate(focus.dx, focus.dy);
    canvas.scale(scale);
    canvas.translate(-opening.center.dx, -opening.center.dy);
    canvas.translate(logo.left, logo.top);
    GaragePainter(
      doorOpen: doorOpen,
      bodyColor: dark ? garageGreenDark : garageGreen,
      interiorColor: interior,
      groundBleed: 2,
    ).paint(canvas, logo.size);
    canvas.restore();

    // Once fully zoomed, the interior fills the screen exactly, with no
    // edges left at any screen shape.
    if (zoom >= 1) {
      canvas.drawRect(Offset.zero & size, Paint()..color = interior);
    }
  }

  @override
  bool shouldRepaint(_IntroScenePainter oldDelegate) =>
      oldDelegate.doorOpen != doorOpen ||
      oldDelegate.zoom != zoom ||
      oldDelegate.brightness != brightness;
}
