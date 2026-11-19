import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

// Shared motion tokens. Short, ease-out motion reads as responsive; anything
// longer than ~400ms starts to feel slow for repeated UI actions.
const motionFast = Duration(milliseconds: 120);
const motionMedium = Duration(milliseconds: 220);
const motionNavIcon = Duration(milliseconds: 420);
const motionEntrance = Duration(milliseconds: 280);
const motionCurve = Curves.easeOutCubic;

/// Whether the person asked the OS to minimize motion. iOS reports Reduce
/// Motion separately from Android's "remove animations", so check both.
bool reduceMotionOf(BuildContext context) =>
    (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
    View.maybeOf(
          context,
        )?.platformDispatcher.accessibilityFeatures.reduceMotion ==
        true;

/// Keeps each platform's native page transition, but falls back to a plain
/// fade when Reduce Motion is on.
class ReduceMotionPageTransitionsBuilder extends PageTransitionsBuilder {
  const ReduceMotionPageTransitionsBuilder(this.base);

  final PageTransitionsBuilder base;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduceMotionOf(context)) {
      return FadeTransition(opacity: animation, child: child);
    }
    return base.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

const buymourPageTransitionsTheme = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: ReduceMotionPageTransitionsBuilder(
      PredictiveBackPageTransitionsBuilder(),
    ),
    TargetPlatform.iOS: ReduceMotionPageTransitionsBuilder(
      CupertinoPageTransitionsBuilder(),
    ),
    TargetPlatform.macOS: ReduceMotionPageTransitionsBuilder(
      CupertinoPageTransitionsBuilder(),
    ),
    TargetPlatform.windows: ReduceMotionPageTransitionsBuilder(
      ZoomPageTransitionsBuilder(),
    ),
    TargetPlatform.linux: ReduceMotionPageTransitionsBuilder(
      ZoomPageTransitionsBuilder(),
    ),
  },
);

/// How see-through a newly shown tab starts. Starting at zero showed a blank
/// page for the first frame (only the tab bar), which looked like a flicker
/// when that frame was slow, as on the My sales tab.
const fadeIndexedStackStartOpacity = .4;

/// An [IndexedStack] that fades the newly shown child in. Every child keeps
/// its state.
class FadeIndexedStack extends StatefulWidget {
  const FadeIndexedStack({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  State<FadeIndexedStack> createState() => _FadeIndexedStackState();
}

class _FadeIndexedStackState extends State<FadeIndexedStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: motionMedium,
    value: 1,
  );

  @override
  void didUpdateWidget(FadeIndexedStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index && !reduceMotionOf(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: _controller, curve: motionCurve);
    return FadeTransition(
      opacity: Tween<double>(
        begin: fadeIndexedStackStartOpacity,
        end: 1,
      ).animate(curved),
      child: ScaleTransition(
        scale: Tween<double>(begin: .985, end: 1).animate(curved),
        child: IndexedStack(index: widget.index, children: widget.children),
      ),
    );
  }
}

/// Shrinks its child slightly while pressed, then springs back.
class PressableScale extends StatefulWidget {
  const PressableScale({super.key, required this.child});

  final Widget child;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  var _pressed = false;

  void _setPressed(bool pressed) {
    if (_pressed != pressed) setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    if (reduceMotionOf(context)) return widget.child;
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? .98 : 1,
        duration: motionFast,
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Fades and lifts a list item into place once. Later items wait a little
/// longer, capped so long lists never feel slow.
class EntranceMotion extends StatefulWidget {
  const EntranceMotion({
    super.key,
    required this.animate,
    required this.order,
    required this.child,
  });

  final bool animate;
  final int order;
  final Widget child;

  @override
  State<EntranceMotion> createState() => _EntranceMotionState();
}

class _EntranceMotionState extends State<EntranceMotion>
    with SingleTickerProviderStateMixin {
  static const _stagger = 45;
  static const _maxStaggered = 6;

  AnimationController? _controller;
  Animation<double>? _progress;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null || !widget.animate || reduceMotionOf(context)) {
      return;
    }
    final delay = math.min(widget.order, _maxStaggered) * _stagger;
    final total = delay + motionEntrance.inMilliseconds;
    final controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: total),
    );
    _controller = controller;
    _progress = CurvedAnimation(
      parent: controller,
      curve: Interval(delay / total, 1, curve: motionCurve),
    );
    controller.forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = _progress;
    if (progress == null) return widget.child;
    return FadeTransition(
      opacity: progress,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, .06),
          end: Offset.zero,
        ).animate(progress),
        child: widget.child,
      ),
    );
  }
}

enum NavIconKind { sales, map, myListings }

/// Bottom navigation icon that plays a short animation when its tab is
/// selected: the tag swings, the map folds shut and open, the box lid pops.
class AnimatedNavIcon extends StatefulWidget {
  const AnimatedNavIcon({
    super.key,
    required this.kind,
    required this.selected,
  });

  final NavIconKind kind;
  final bool selected;

  @override
  State<AnimatedNavIcon> createState() => _AnimatedNavIconState();
}

class _AnimatedNavIconState extends State<AnimatedNavIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: motionNavIcon,
  );

  static final _swing = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: 0.0,
        end: -.32,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 22,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: -.32,
        end: .2,
      ).chain(CurveTween(curve: Curves.easeInOut)),
      weight: 28,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: .2,
        end: -.08,
      ).chain(CurveTween(curve: Curves.easeInOut)),
      weight: 25,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: -.08,
        end: 0.0,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 25,
    ),
  ]);

  static final _fold = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: 1.0,
        end: .15,
      ).chain(CurveTween(curve: Curves.easeIn)),
      weight: 40,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: .15,
        end: 1.0,
      ).chain(CurveTween(curve: Curves.easeOutBack)),
      weight: 60,
    ),
  ]);

  static final _lid = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: 0.0,
        end: 1.0,
      ).chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: 40,
    ),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 15),
    TweenSequenceItem(
      tween: Tween(
        begin: 1.0,
        end: 0.0,
      ).chain(CurveTween(curve: Curves.easeInCubic)),
      weight: 45,
    ),
  ]);

  @override
  void didUpdateWidget(AnimatedNavIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected && !oldWidget.selected && !reduceMotionOf(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        switch (widget.kind) {
          case NavIconKind.sales:
            return Transform.rotate(
              key: const Key('nav-icon-sales'),
              angle: _swing.transform(t),
              // Pivot near the tag's hole so it swings like it's hanging.
              alignment: const Alignment(.55, -.55),
              child: Icon(selected ? Icons.sell : Icons.sell_outlined),
            );
          case NavIconKind.map:
            return Transform.scale(
              key: const Key('nav-icon-map'),
              scaleX: _fold.transform(t),
              child: Icon(selected ? Icons.map : Icons.map_outlined),
            );
          case NavIconKind.myListings:
            final iconTheme = IconTheme.of(context);
            final size = iconTheme.size ?? 24;
            return CustomPaint(
              key: const Key('nav-icon-my-sales'),
              size: Size.square(size),
              painter: BoxIconPainter(
                color: iconTheme.color ?? Colors.black,
                filled: selected,
                lidOpen: _lid.transform(t),
              ),
            );
        }
      },
    );
  }
}

/// A storage box drawn on a 24px grid, with a lid that can hinge open.
class BoxIconPainter extends CustomPainter {
  const BoxIconPainter({
    required this.color,
    required this.filled,
    required this.lidOpen,
  });

  final Color color;
  final bool filled;

  /// 0 is closed, 1 is fully open.
  final double lidOpen;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final body = RRect.fromLTRBAndCorners(
      4.5,
      9,
      19.5,
      20.5,
      bottomLeft: const Radius.circular(1.5),
      bottomRight: const Radius.circular(1.5),
    );
    final lid = RRect.fromLTRBR(3, 4, 21, 9, const Radius.circular(1.5));

    if (filled) {
      canvas.saveLayer(const Rect.fromLTWH(0, 0, 24, 24), Paint());
      canvas.drawRRect(body, fill);
      canvas.drawLine(
        const Offset(9.5, 13),
        const Offset(14.5, 13),
        Paint()
          ..blendMode = BlendMode.clear
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();
    } else {
      canvas.drawRRect(body, stroke);
      canvas.drawLine(const Offset(9.5, 13), const Offset(14.5, 13), stroke);
    }

    // The lid hinges on its back-left corner and lifts as it opens.
    canvas.save();
    canvas.translate(3, 9 - 1.5 * lidOpen);
    canvas.rotate(-.6 * lidOpen);
    canvas.translate(-3, -9);
    if (filled) {
      canvas.drawRRect(lid, fill);
    } else {
      canvas.drawRRect(lid.deflate(.5), stroke);
    }
    canvas.restore();

    canvas.restore();
  }

  @override
  bool shouldRepaint(BoxIconPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.filled != filled ||
      oldDelegate.lidOpen != lidOpen;
}
