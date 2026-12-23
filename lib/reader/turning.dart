import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../data/settings.dart' show PageTurn;
import 'curl.dart';

class _Turn<T> {
  _Turn(this.from, this.to, {required this.forward});
  final T from;
  final T to;
  final bool forward;

  /// How far the page is on its way to the left.
  double away = 0;

  /// Where along its edge the page is held.
  double grab = 0;

  ui.Image? top, under, back;

  void dispose() {
    top?.dispose();
    under?.dispose();
    back?.dispose();
  }
}

/// Turns pages, whatever is on them: with a finger, or by themselves. [T] is
/// what lies open at a time, one page or two.
mixin Turning<T extends Object, W extends StatefulWidget>
    on State<W>, SingleTickerProviderStateMixin<W> {
  PageTurn get turn;
  Color get ground;
  int get columns;
  T? get current;
  T? after(T leaf);
  T? before(T leaf);
  void show(T leaf);
  void willTurn();

  /// Someone went on from the last page.
  void atEnd();
  void drawPage(Canvas canvas, T leaf, int column);

  Size area = Size.zero;
  double density = 2;
  double get pageWidth => area.width / columns;

  late final _motion = AnimationController(vsync: this);
  final _repaint = ValueNotifier<int>(0);
  _Turn<T>? _turn;
  double _fromAway = 0, _toAway = 0;

  bool get isTurning => _turn != null;
  void repaint() => _repaint.value++;

  @override
  void initState() {
    super.initState();
    unawaited(CurlShader.load());
    _motion.addListener(() {
      final t = _turn;
      if (t == null) return;
      t.away = ui.lerpDouble(_fromAway, _toAway, _motion.value)!;
      repaint();
    });
  }

  @override
  void dispose() {
    _turn?.dispose();
    _motion.dispose();
    _repaint.dispose();
    super.dispose();
  }

  // Drawing

  void _drawLeaf(Canvas canvas, T leaf) {
    for (var c = 0; c < columns; c++) {
      canvas
        ..save()
        ..translate(c * pageWidth, 0)
        ..clipRect(Rect.fromLTWH(0, 0, pageWidth, area.height));
      drawPage(canvas, leaf, c);
      canvas.restore();
    }
  }

  ui.Image _shot(T leaf, int column) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(density);
    drawPage(canvas, leaf, column);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      math.max(1, (pageWidth * density).round()),
      math.max(1, (area.height * density).round()),
    );
    picture.dispose();
    return image;
  }

  void _paint(Canvas canvas, Size size) {
    final open = current, t = _turn;
    if (open == null) return;
    if (t == null || turn == PageTurn.none) return _drawLeaf(canvas, open);
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    if (turn == PageTurn.curl) {
      _paintCurl(canvas, t);
    } else {
      final right = t.forward ? t.to : t.from, left = t.forward ? t.from : t.to;
      final x = -t.away * size.width;
      for (final (l, dx) in [(left, x), (right, x + size.width)]) {
        canvas
          ..save()
          ..translate(dx, 0);
        _drawLeaf(canvas, l);
        canvas.restore();
      }
    }
    canvas.restore();
  }

  /// The page that turns always goes to the left; backward it comes from there.
  void _paintCurl(Canvas canvas, _Turn<T> t) {
    final early = t.forward ? t.from : t.to, late = t.forward ? t.to : t.from;
    final two = columns == 2;
    final last = two ? 1 : 0;
    t.top ??= _shot(early, last);
    t.under ??= _shot(late, last);
    if (two) {
      t.back ??= _shot(late, 0);
      drawPage(canvas, early, 0);
    }
    final page = Size(pageWidth, area.height);
    paintCurl(
      canvas,
      spine: Offset(two ? pageWidth : 0, 0),
      page: page,
      paper: ground,
      top: t.top!,
      under: t.under!,
      back: t.back,
      grab: t.grab,
      hand: curlHand(t.away, t.grab, page),
    );
  }

  // Turning

  bool _begin({required bool forward, double? grab}) {
    if (_turn != null) _finish();
    final from = current;
    if (from == null) return false;
    willTurn();
    final to = forward ? after(from) : before(from);
    if (to == null) return false;
    _turn = _Turn(from, to, forward: forward)
      ..away = forward ? 0 : 1
      ..grab = grab ?? area.height * .86;
    return true;
  }

  /// Ends a turn at once, where it was going.
  void _finish() {
    final t = _turn;
    if (t == null) return;
    _motion.stop();
    _turn = null;
    _dragging = false;
    final done = _toAway > .5 == t.forward;
    t.dispose();
    if (done) show(t.to);
    repaint();
  }

  Future<void> _settle({required bool commit, double speed = 0}) async {
    final t = _turn;
    if (t == null) return;
    _fromAway = t.away;
    _toAway = commit == t.forward ? 1 : 0;
    final way = (_toAway - _fromAway).abs();
    if (turn == PageTurn.none) return _finish();
    final curl = turn == PageTurn.curl;
    var ms = curl ? 140 + (460 * way).round() : 120 + (240 * way).round();
    if (speed.abs() > 1200) ms = (ms * .7).round();
    _motion
      ..duration = Duration(milliseconds: ms)
      ..value = 0;
    try {
      await _motion
          .animateTo(
            1,
            // A page let go of is moving already; a tapped one starts at rest.
            curve: way < .97 || !curl
                ? Curves.easeOutCubic
                : const Cubic(.45, .05, .3, 1),
          )
          .orCancel;
    } on TickerCanceled {
      return;
    }
    if (mounted && identical(_turn, t)) _finish();
  }

  Future<void> forward({double? grab}) => _go(true, grab);
  Future<void> back({double? grab}) => _go(false, grab);

  Future<void> _go(bool forward, double? grab) async {
    if (!_begin(forward: forward, grab: grab)) {
      if (forward) atEnd();
      return;
    }
    if (turn == PageTurn.none || MediaQuery.disableAnimationsOf(context)) {
      _toAway = forward ? 1 : 0;
      _finish();
      return;
    }
    await _settle(commit: true);
  }

  // With a finger

  bool _dragging = false;
  Offset _start = Offset.zero;
  double _held = 0;
  final _track = <(DateTime, double)>[];

  /// [held] is where the finger went down, before it moved.
  void startDrag(Offset at, double held, {required bool forward}) {
    _track.clear();
    _start = at;
    _held = held;
    _dragging = _begin(forward: forward, grab: held);
  }

  void drag(Offset at) {
    final t = _turn;
    if (!_dragging || t == null) return;
    _track.add((DateTime.now(), at.dx));
    final dx = (at.dx - _start.dx) / area.width;
    t
      ..away = ((t.forward ? 0 : 1) - dx * 1.05).clamp(0, 1)
      ..grab = _held + (at.dy - _held) * .5;
    if (turn != PageTurn.none) repaint();
  }

  /// Lets go; true when a page was being held.
  bool endDrag() {
    final t = _turn;
    if (!_dragging || t == null) return false;
    _dragging = false;
    final now = DateTime.now();
    final recent = _track
        .where((p) => now.difference(p.$1).inMilliseconds < 90)
        .toList();
    var speed = 0.0;
    if (recent.length > 1) {
      final ms = recent.last.$1.difference(recent.first.$1).inMilliseconds;
      if (ms > 0) speed = (recent.last.$2 - recent.first.$2) / ms * 1000;
    }
    final commit = speed.abs() > 250
        ? (speed < 0) == t.forward
        : (turn == PageTurn.none
              ? (t.forward ? t.away > .08 : t.away < .92)
              : t.forward
              ? t.away > .32
              : t.away < .68);
    unawaited(_settle(commit: commit, speed: speed));
    return true;
  }

  void cancelDrag() {
    if (!_dragging) return;
    _dragging = false;
    unawaited(_settle(commit: false));
  }
}

class TurningPainter extends CustomPainter {
  TurningPainter(this.state) : super(repaint: state._repaint);
  final Turning state;

  @override
  void paint(Canvas canvas, Size size) => state._paint(canvas, size);

  @override
  bool shouldRepaint(TurningPainter oldDelegate) => true;
}
