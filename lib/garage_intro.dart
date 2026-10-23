import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'motion.dart';

// BuyMour's garage mark. One drawing feeds the app icon, the launch screen,
// and the opening animation (tool/render_brand_assets_test.dart renders the
// PNGs), so they always match.

const garageGreen = Color(0xFF3D6B50);
const garageGreenDark = Color(0xFF9FCBAE);
const garageCream = Color(0xFFFFFCF7);
const garageDoor = Color(0xFFD6B27A);
const garageDoorGroove = Color(0xFFB98F55);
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

/// Paints the garage. [doorOpen] runs from 0 (closed) to 1 (fully rolled up).
/// With [cutOutOpening], the doorway is left transparent so whatever sits
/// behind (the Sales page) shows through as the door rises.
class GaragePainter extends CustomPainter {
  const GaragePainter({
    this.doorOpen = 0,
    this.bodyColor = garageGreen,
    this.backgroundColor,
    this.cutOutOpening = false,
  });

  final double doorOpen;
  final Color bodyColor;

  /// Fills the whole canvas behind the garage (used by the intro and icons).
  final Color? backgroundColor;
  final bool cutOutOpening;

  @override
  void paint(Canvas canvas, Size size) {
    final markSize = Size.square(size.shortestSide);
    final opening = garageOpeningRect(markSize);

    final scene = Path()..addRect(Offset.zero & size);
    final body = garageBodyPath(markSize);
    final hole = Path()..addRRect(_openingShape(opening));

    if (backgroundColor != null) {
      final background = cutOutOpening
          ? Path.combine(PathOperation.difference, scene, hole)
          : scene;
      canvas.drawPath(background, Paint()..color = backgroundColor!);
    }

    // Rounded joins soften the roof peak and corners. The outline only runs
    // around the outside; a cut-out doorway is clipped afterwards so no edge
    // lines it (at full zoom even a thin edge becomes a wide band).
    canvas.save();
    if (cutOutOpening) {
      canvas.clipPath(
        Path.combine(
          PathOperation.difference,
          Path()..addRect(Offset.zero & size),
          hole,
        ),
      );
    }
    canvas.drawPath(body, Paint()..color = bodyColor);
    canvas.drawPath(
      body,
      Paint()
        ..color = bodyColor
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = markSize.width * 0.045,
    );
    canvas.restore();

    if (!cutOutOpening) {
      canvas.drawRRect(_openingShape(opening), Paint()..color = garageInterior);
    }

    // The door rolls up into the top of the opening.
    final open = doorOpen.clamp(0.0, 1.0);
    final doorBottom = opening.bottom - opening.height * open;
    if (doorBottom - opening.top > 0.5) {
      final door = Rect.fromLTRB(
        opening.left,
        opening.top,
        opening.right,
        doorBottom,
      );
      canvas.save();
      canvas.clipRRect(_openingShape(opening));
      canvas.drawRect(door, Paint()..color = garageDoor);
      final groove = Paint()
        ..color = garageDoorGroove
        ..strokeWidth = math.max(1, markSize.width * 0.012);
      // Grooves ride with the door, so they slide up as it opens.
      for (var panel = 1; panel < 4; panel++) {
        final y = doorBottom - opening.height * panel / 4;
        if (y <= opening.top) break;
        canvas.drawLine(
          Offset(opening.left, y),
          Offset(opening.right, y),
          groove,
        );
      }
      canvas.restore();
    }
  }

  RRect _openingShape(Rect opening) => RRect.fromRectAndCorners(
    opening,
    topLeft: Radius.circular(opening.width * 0.05),
    topRight: Radius.circular(opening.width * 0.05),
  );

  @override
  bool shouldRepaint(GaragePainter oldDelegate) =>
      oldDelegate.doorOpen != doorOpen ||
      oldDelegate.bodyColor != bodyColor ||
      oldDelegate.backgroundColor != backgroundColor ||
      oldDelegate.cutOutOpening != cutOutOpening;
}

/// Logical size of the garage on launch: matches the native launch screen
/// image (a 768px image shown at 4x), so the hand-off is seamless.
const garageIntroLogoSize = 192.0;

const garageIntroDuration = Duration(milliseconds: 1000);
const garageIntroReducedDuration = Duration(milliseconds: 300);

/// Plays once when the app starts: the garage door rolls up and the view
/// moves through the doorway into the app, which loads underneath meanwhile.
/// With Reduce Motion, the garage simply fades away.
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduced = reduceMotionOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        // Screen readers skip the intro and land on the app; taps wait the
        // one second it takes.
        ExcludeSemantics(
          key: const Key('garage-intro'),
          child: AbsorbPointer(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) =>
                  reduced ? _fadeOut(dark) : _throughTheDoor(dark),
            ),
          ),
        ),
      ],
    );
  }

  Widget _garage({
    required bool dark,
    required double doorOpen,
    required bool cutOut,
  }) {
    return CustomPaint(
      painter: _IntroScenePainter(
        doorOpen: doorOpen,
        dark: dark,
        cutOutOpening: cutOut,
      ),
      size: Size.infinite,
    );
  }

  Widget _fadeOut(bool dark) => Opacity(
    opacity: 1 - Curves.easeOut.transform(_controller.value),
    child: _garage(dark: dark, doorOpen: 0, cutOut: false),
  );

  Widget _throughTheDoor(bool dark) {
    final t = _controller.value;
    // 0–55%: the door rolls up. 35–100%: glide through the doorway, easing
    // in and out so the walls slide off the screen edges without a jump.
    final door = Curves.easeInOutCubic.transform((t / 0.55).clamp(0.0, 1.0));
    final zoom = Curves.easeInOutCubic.transform(
      ((t - 0.35) / 0.65).clamp(0.0, 1.0),
    );
    return _garage(
      dark: dark,
      doorOpen: door,
      cutOut: true,
    )._zoomedThroughDoor(zoom);
  }
}

extension on Widget {
  /// Scales the scene around the doorway until the doorway covers the screen.
  Widget _zoomedThroughDoor(double progress) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final logo = _logoRect(size);
        final opening = garageOpeningRect(logo.size).shift(logo.topLeft);
        final cover =
            math.max(size.width / opening.width, size.height / opening.height) *
            1.15;
        final scale = 1 + (cover - 1) * progress;
        // Drift the doorway to the middle of the screen while zooming, like
        // walking straight in, so it covers the screen evenly.
        final focus = Offset.lerp(
          opening.center,
          size.center(Offset.zero),
          progress,
        )!;
        return Transform(
          transform: Matrix4.identity()
            ..translateByDouble(focus.dx, focus.dy, 0, 1)
            ..scaleByDouble(scale, scale, 1, 1)
            ..translateByDouble(-opening.center.dx, -opening.center.dy, 0, 1),
          child: this,
        );
      },
    );
  }
}

Rect _logoRect(Size screen) => Rect.fromCenter(
  center: screen.center(Offset.zero),
  width: garageIntroLogoSize,
  height: garageIntroLogoSize,
);

/// The full-screen intro frame: app background with the garage centered at
/// the launch-screen size.
class _IntroScenePainter extends CustomPainter {
  const _IntroScenePainter({
    required this.doorOpen,
    required this.dark,
    required this.cutOutOpening,
  });

  final double doorOpen;
  final bool dark;
  final bool cutOutOpening;

  @override
  void paint(Canvas canvas, Size size) {
    final logo = _logoRect(size);
    final background = dark ? appBackgroundDark : appBackgroundLight;
    final hole = Path()
      ..addRRect(
        RRect.fromRectAndCorners(
          garageOpeningRect(logo.size).shift(logo.topLeft),
          topLeft: Radius.circular(logo.width * 0.42 * 0.05),
          topRight: Radius.circular(logo.width * 0.42 * 0.05),
        ),
      );
    final screen = Path()..addRect(Offset.zero & size);
    canvas.drawPath(
      cutOutOpening
          ? Path.combine(PathOperation.difference, screen, hole)
          : screen,
      Paint()..color = background,
    );
    canvas.save();
    canvas.translate(logo.left, logo.top);
    GaragePainter(
      doorOpen: doorOpen,
      bodyColor: dark ? garageGreenDark : garageGreen,
      cutOutOpening: cutOutOpening,
    ).paint(canvas, logo.size);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_IntroScenePainter oldDelegate) =>
      oldDelegate.doorOpen != doorOpen ||
      oldDelegate.dark != dark ||
      oldDelegate.cutOutOpening != cutOutOpening;
}
