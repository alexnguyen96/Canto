import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';

/// Where the small player lies on the screen, and its cover and title in it.
class BarSpot {
  const BarSpot(this.bar, this.cover, this.title);
  final Rect bar, cover, title;

  static const radius = 14.0;
}

/// Tells what is in a card how far up it is, and which bar it grew out of.
/// Without one above it, everything simply stands where it belongs.
class CardFlight extends InheritedWidget {
  const CardFlight({
    super.key,
    required this.at,
    required this.spot,
    required this.frame,
    required this.top,
    required super.child,
  });

  /// 0 as the bar, 1 all the way up.
  final Animation<double> at;

  /// Null when there is no bar to come from: then the card only slides.
  final BarSpot? Function() spot;

  /// What moves with the card, to measure from. It is as large as the screen,
  /// and the card's upper edge is at [top] in it.
  final GlobalKey frame;
  final double top;

  static CardFlight? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CardFlight>();

  /// How far it is between two points of the way.
  double part(double from, double to) => spot() == null
      ? 1
      : ((at.value - from) / (to - from)).clamp(0, 1).toDouble();

  /// The same as something that moves.
  Animation<double> parts(double from, double to) =>
      at.drive(Animatable.fromCallback((_) => part(from, to)));

  @override
  bool updateShouldNotify(CardFlight old) =>
      at != old.at || spot != old.spot || frame != old.frame || top != old.top;
}

/// What fades in as the card grows, as it would lie on what the bar has.
class Arrives extends StatelessWidget {
  const Arrives({super.key, this.from = .3, this.to = .8, required this.child});
  final double from;
  final double to;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final flight = CardFlight.of(context);
    if (flight == null) return child;
    return FadeTransition(
      opacity: flight.parts(from, to),
      child: RepaintBoundary(child: child),
    );
  }
}

/// What only the bar has: it goes as the card grows, and is not there after.
class Leaves extends StatelessWidget {
  const Leaves({super.key, required this.to, required this.builder});
  final double to;
  final Widget Function(BuildContext context, BarSpot spot) builder;

  @override
  Widget build(BuildContext context) {
    final flight = CardFlight.of(context);
    if (flight == null) return const SizedBox();
    return AnimatedBuilder(
      animation: flight.at,
      builder: (context, _) {
        final gone = flight.part(0, to), spot = flight.spot();
        return gone >= 1 || spot == null
            ? const SizedBox()
            : Opacity(
                opacity: 1 - gone,
                child: IgnorePointer(
                  child: ExcludeSemantics(child: builder(context, spot)),
                ),
              );
      },
    );
  }
}

/// The cover and the title, which the bar has too. They lie there first, and go
/// to their own place as the card comes up, growing on the way.
class Flies extends StatelessWidget {
  const Flies({
    super.key,
    required this.from,
    required this.scale,
    this.anchor = Alignment.center,
    this.curve = Curves.linear,
    required this.child,
  });

  /// Its place in the bar.
  final Rect Function(BarSpot) from;

  /// The point of it that is led.
  final Alignment anchor;

  /// Of the way down, which may be ahead of the rest.
  final Curve curve;

  /// Its size there, as a part of its own.
  final double Function(BarSpot, Size own) scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final flight = CardFlight.of(context);
    return flight == null ? child : _Flies(this, flight, child: child);
  }
}

class _Flies extends SingleChildRenderObjectWidget {
  const _Flies(this.how, this.flight, {required super.child});
  final Flies how;
  final CardFlight flight;

  @override
  _RenderFlies createRenderObject(BuildContext context) =>
      _RenderFlies(how, flight);

  @override
  void updateRenderObject(BuildContext context, _RenderFlies object) => object
    ..how = how
    ..flight = flight;
}

class _RenderFlies extends RenderProxyBox {
  _RenderFlies(this._how, this._flight);

  Flies _how;
  set how(Flies v) {
    _how = v;
    markNeedsPaint();
  }

  CardFlight _flight;
  set flight(CardFlight v) {
    if (attached && v.at != _flight.at) {
      _flight.at.removeListener(markNeedsPaint);
      v.at.addListener(markNeedsPaint);
    }
    _flight = v;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _flight.at.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _flight.at.removeListener(markNeedsPaint);
    super.detach();
  }

  /// Null where it belongs.
  Matrix4? get _way {
    final t = _flight.at.value, spot = _flight.spot();
    final card = _flight.frame.currentContext?.findRenderObject();
    if (t >= 1 || spot == null || card == null || !hasSize) return null;
    final own = _how.anchor.alongSize(size);
    // Both as seen from the card, whose upper edge is the bar's at first.
    final there = MatrixUtils.transformPoint(getTransformTo(card), own);
    final from = _how.from(spot).shift(Offset(0, _flight.top - spot.bar.top));
    final far = _how.anchor.withinRect(from) - there;
    final by = Offset(
      far.dx * (1 - t),
      far.dy * (1 - _how.curve.transform(math.max(0, t))),
    );
    final s = _how.scale(spot, size);
    final now = s + (1 - s) * t;
    return Matrix4.translationValues(own.dx + by.dx, own.dy + by.dy, 0)
      ..scaleByDouble(now, now, 1, 1)
      ..translateByDouble(-own.dx, -own.dy, 0, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final way = _way;
    if (way == null) {
      layer = null;
      return super.paint(context, offset);
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      way,
      super.paint,
      oldLayer: layer is TransformLayer ? layer! as TransformLayer : null,
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (_way case final way?) transform.multiply(way);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(
        transform: _way,
        position: position,
        hitTest: (result, at) => super.hitTestChildren(result, position: at),
      );
}

/// The outline of a card on its way: the bar's at first, then its own.
class FlightShape extends CustomClipper<RRect> {
  const FlightShape(this.t, this.spot, this.top, {this.own = 12});
  final double t;
  final BarSpot? spot;

  /// Where the card's upper edge comes to rest.
  final double top;
  final double own;

  RRect on(Size screen) {
    final all = Rect.fromLTRB(0, top, screen.width, screen.height);
    final round = BorderRadius.vertical(top: Radius.circular(own));
    final from = spot;
    if (from == null) {
      return round.toRRect(
        all.shift(Offset(0, (1 - t) * math.max(0, screen.height - top))),
      );
    }
    return BorderRadius.lerp(
      BorderRadius.circular(BarSpot.radius),
      round,
      t,
    )!.toRRect(Rect.lerp(from.bar, all, t)!);
  }

  @override
  RRect getClip(Size size) => on(size);
  @override
  bool shouldReclip(FlightShape old) =>
      t != old.t || spot != old.spot || top != old.top;
}

/// The shadow of the bar, which goes as the card comes up.
class FlightShadow extends CustomPainter {
  const FlightShadow(this.shape);
  final FlightShape shape;

  static const shadows = [
    BoxShadow(color: Color(0x2e000000), blurRadius: 18, offset: Offset(0, 5)),
    BoxShadow(color: Color(0x1a000000), blurRadius: 1.5),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final left = shape.spot == null ? 0.0 : 1 - shape.t;
    if (left <= 0) return;
    final on = shape.on(size);
    for (final s in shadows) {
      canvas.drawRRect(
        on.shift(s.offset),
        s.scale(1).toPaint()
          ..color = s.color.withValues(alpha: s.color.a * left),
      );
    }
  }

  /// What lies behind it is to be reached.
  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(FlightShadow old) => shape.shouldReclip(old.shape);
}
