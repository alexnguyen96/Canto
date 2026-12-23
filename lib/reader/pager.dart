import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent, kTouchSlop;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../data/settings.dart' show PageTurn;
import 'blocks.dart';
import 'layout.dart';
import 'session.dart';
import 'turning.dart';

/// The paper a page is printed on.
class Paper {
  const Paper(
    this.ground,
    this.ink,
    this.faint,
    this.accent, {
    required this.dark,
  });
  final Color ground;
  final Color ink;
  final Color faint;
  final Color accent;
  final bool dark;
}

/// Room around the text.
class Margins {
  const Margins({
    required this.side,
    required this.top,
    required this.bottom,
    required this.gutter,
  });
  final double side, top, bottom;

  /// Between two pages.
  final double gutter;
}

/// What a finger on a page is on.
({String? link, String? picture, Spot? spot, Rect? box}) touched(
  SetChapter set,
  PageOf page,
  Offset at,
) {
  final spot = page.spotAt(at);
  if (spot != null) {
    // Only when the finger is on the letters, not beside them.
    final box = page
        .rects(
          Spot(spot.block, math.max(0, spot.offset - 1)),
          Spot(spot.block, spot.offset + 1),
        )
        .where((r) => r.inflate(6).contains(at))
        .firstOrNull;
    if (box != null) {
      final link = switch (set.blocks[spot.block].block) {
        Para(:final runs) =>
          runs
              .where((r) => r.start <= spot.offset && spot.offset <= r.end)
              .map((r) => r.look.link)
              .nonNulls
              .firstOrNull,
        _ => null,
      };
      return (link: link, picture: null, spot: spot, box: box);
    }
  }
  final p = page.pictureAt(at);
  return (link: p?.link, picture: p?.path, spot: null, box: null);
}

/// The open book: draws the leaf, turns it, and says what was touched.
class Pager extends StatefulWidget {
  const Pager({
    super.key,
    required this.session,
    required this.turn,
    required this.paper,
    required this.margins,
    required this.shades,
    required this.onMiddle,
    required this.onLink,
    required this.onEnd,
    required this.onSelected,
    required this.onCleared,
    required this.onShade,
    required this.onPicture,
    required this.onTurned,
    required this.bothForward,
    required this.numbers,
  });

  final ReadingSession session;
  final PageTurn turn;
  final Paper paper;
  final Margins margins;

  /// The highlights of a chapter.
  final List<Shade> Function(int item) shades;
  final VoidCallback onMiddle;
  final void Function(String link) onLink;

  /// Turned past the last page.
  final VoidCallback onEnd;

  /// Text was selected; the rectangle is where it is on the screen.
  final void Function(Leaf leaf, Spot a, Spot b, Rect at) onSelected;

  /// The selection was tapped away.
  final VoidCallback onCleared;

  /// True when a highlight was touched and the touch is dealt with.
  final bool Function(Leaf leaf, Spot at, Rect box) onShade;
  final void Function(String path) onPicture;
  final VoidCallback onTurned;
  final bool bothForward;
  final bool numbers;

  @override
  State<Pager> createState() => PagerState();
}

class PagerState extends State<Pager>
    with SingleTickerProviderStateMixin, Turning<Leaf, Pager> {
  @override
  PageTurn get turn => widget.turn;
  @override
  Color get ground => widget.paper.ground;
  @override
  int get columns => widget.session.columns;
  @override
  Leaf? get current => widget.session.leaf;
  @override
  Leaf? after(Leaf l) => widget.session.after(l);
  @override
  Leaf? before(Leaf l) => widget.session.before(l);
  @override
  void show(Leaf l) {
    widget.session.show(l);
    widget.onTurned();
  }

  @override
  void willTurn() {
    clearSelection();
    widget.session.busy();
  }

  @override
  void atEnd() => widget.onEnd();

  // Selection
  (Spot, Spot)? selection;
  (Spot, Spot)? _word;
  Leaf? _selected;

  final _focus = FocusNode(debugLabel: 'Pages');

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
  }

  @override
  void didUpdateWidget(Pager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.removeListener(_changed);
      widget.session.addListener(_changed);
    }
    if (_selected != null && !_selected!.same(current)) {
      selection = _selected = null;
    }
    repaint();
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    _focus.dispose();
    super.dispose();
  }

  void _changed() {
    final l = widget.session.leaf;
    if (_selected != null && !_selected!.same(l)) clearSelection();
    repaint();
  }

  void clearSelection() {
    if (selection == null) return;
    selection = null;
    _selected = null;
    repaint();
    if (mounted) setState(() {});
  }

  // Drawing

  Offset _textOrigin(int column) {
    final m = widget.margins;
    if (widget.session.columns == 1) return Offset(m.side, m.top);
    return column == 0
        ? Offset(m.side, m.top)
        : Offset(pageWidth + m.gutter / 2, m.top);
  }

  /// With its paper, from the page's own corner.
  @override
  void drawPage(Canvas canvas, Leaf leaf, int column) {
    final s = widget.session, style = s.style!;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, pageWidth, area.height),
      Paint()..color = widget.paper.ground,
    );
    final page = leaf.page(column);
    if (page != null) {
      canvas
        ..save()
        ..translate(
          _textOrigin(column).dx - column * pageWidth,
          widget.margins.top,
        );
      paintPage(canvas, page, style, [
        ...widget.shades(leaf.item),
        if (selection case (final a, final b) when leaf.same(_selected))
          Shade(
            a,
            b,
            widget.paper.dark
                ? const Color(0x66ffffff)
                : const Color(0x33000000),
          ),
      ], s.image);
      canvas.restore();
      if (widget.numbers) _drawNumber(canvas, leaf, column);
    }
    if (s.columns == 2) {
      // The hollow at the spine.
      final x = column == 0 ? pageWidth - 28 : 0.0;
      canvas.drawRect(
        Rect.fromLTWH(x, 0, 28, area.height),
        Paint()
          ..shader = ui.Gradient.linear(Offset(x, 0), Offset(x + 28, 0), [
            Color.fromRGBO(0, 0, 0, column == 0 ? 0 : .09),
            Color.fromRGBO(0, 0, 0, column == 0 ? .09 : 0),
          ]),
      );
    }
  }

  void _drawNumber(Canvas canvas, Leaf leaf, int column) {
    final painter = TextPainter(
      text: TextSpan(
        text: '${widget.session.numberOf(leaf) + column}',
        style: TextStyle(
          color: widget.paper.faint,
          fontSize: 12,
          fontFamily: 'Source Serif',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter
      ..paint(
        canvas,
        Offset(
          (pageWidth - painter.width) / 2,
          area.height - widget.margins.bottom + 16,
        ),
      )
      ..dispose();
  }

  // Touch

  int? _pointer;
  Offset _down = Offset.zero;
  DateTime _downAt = DateTime.now();
  bool _moved = false, _selecting = false;
  Timer? _held;

  (Leaf, int, PageOf)? _pageAt(Offset at) {
    final leaf = widget.session.leaf;
    if (leaf == null) return null;
    final column = (at.dx / pageWidth).floor().clamp(
      0,
      widget.session.columns - 1,
    );
    final page = leaf.page(column);
    return page == null ? null : (leaf, column, page);
  }

  Spot? _spot(Offset at) => switch (_pageAt(at)) {
    (_, final column, final page) => page.spotAt(at - _textOrigin(column)),
    null => null,
  };

  void _onDown(PointerDownEvent e) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    _down = e.localPosition;
    _downAt = DateTime.now();
    _moved = _selecting = false;
    _focus.requestFocus();
    _held?.cancel();
    _held = Timer(const Duration(milliseconds: 420), _onHeld);
  }

  void _onHeld() {
    if (_moved || _pointer == null) return;
    final at = _pageAt(_down);
    if (at == null) return;
    final (leaf, column, page) = at;
    final local = _down - _textOrigin(column);
    final spot = page.spotAt(local);
    if (spot == null) return;
    final set = leaf.set.blocks[spot.block];
    final (a, b) = set.wordAt(spot.offset);
    if (b <= a) return;
    unawaited(HapticFeedback.selectionClick());
    _selecting = true;
    _word = (Spot(spot.block, a), Spot(spot.block, b));
    _selected = leaf;
    setState(() => selection = _word);
    repaint();
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    final at = e.localPosition;
    if (_selecting) return _extend(at);
    if (!_moved) {
      if ((at - _down).distance < kTouchSlop) return;
      _moved = true;
      _held?.cancel();
      final d = at - _down;
      if (d.dx.abs() > d.dy.abs() && widget.turn != PageTurn.none) {
        clearSelection();
        startDrag(at, _down.dy, forward: d.dx < 0);
      }
    }
    drag(at);
  }

  void _extend(Offset at) {
    final spot = _spot(at), word = _word;
    if (spot == null || word == null) return;
    final (a, b) = word;
    setState(() {
      selection = spot < a
          ? (spot, b)
          : b < spot
          ? (a, spot)
          : word;
    });
    repaint();
  }

  void _onUp(PointerUpEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    _held?.cancel();
    if (_selecting) {
      _selecting = false;
      return _tellSelection();
    }
    if (endDrag()) return;
    if (_moved || DateTime.now().difference(_downAt).inMilliseconds > 500) {
      return;
    }
    _onTap(e.localPosition);
  }

  void _onCancel(PointerCancelEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    _held?.cancel();
    _selecting = false;
    cancelDrag();
  }

  void _onTap(Offset at) {
    if (selection != null) {
      clearSelection();
      return widget.onCleared();
    }
    if (_pageAt(at) case (final leaf, final column, final page)) {
      final o = _textOrigin(column);
      final t = touched(leaf.set, page, at - o);
      if (t.link != null) return widget.onLink(t.link!);
      if (t.spot != null && widget.onShade(leaf, t.spot!, t.box!.shift(o))) {
        return;
      }
      // At the edges, a picture as large as the page is turned like one.
      if (t.picture != null &&
          at.dx > area.width * .2 &&
          at.dx < area.width * .8) {
        return widget.onPicture(t.picture!);
      }
    }
    final edge = math.max(60.0, area.width * .22);
    if (at.dx < edge) {
      unawaited(widget.bothForward ? forward(grab: at.dy) : back(grab: at.dy));
    } else if (at.dx > area.width - edge) {
      unawaited(forward(grab: at.dy));
    } else {
      widget.onMiddle();
    }
  }

  void _tellSelection() {
    final leaf = _selected, s = selection;
    if (leaf == null || s == null) return;
    final boxes = _boxes(leaf, s.$1, s.$2);
    if (boxes.isEmpty) return;
    widget.onSelected(
      leaf,
      s.$1,
      s.$2,
      boxes.reduce((a, b) => a.expandToInclude(b)),
    );
  }

  List<Rect> _boxes(Leaf leaf, Spot a, Spot b) => [
    for (var c = 0; c < widget.session.columns; c++)
      for (final r in leaf.page(c)?.rects(a, b) ?? const <Rect>[])
        r.shift(_textOrigin(c)),
  ];

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.pageDown) {
      unawaited(forward());
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.pageUp) {
      unawaited(back());
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  double _wheel = 0;
  DateTime _wheeled = DateTime.now();
  void _onSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    final now = DateTime.now();
    if (now.difference(_wheeled).inMilliseconds > 250) _wheel = 0;
    _wheeled = now;
    if (_wheel.abs() > 1e6) return; // one turn for each swipe
    _wheel += e.scrollDelta.dx + e.scrollDelta.dy;
    if (_wheel.abs() < 40) return;
    unawaited(_wheel > 0 ? forward() : back());
    _wheel = 1e9;
  }

  @override
  Widget build(BuildContext context) {
    density = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        area = box.biggest;
        final leaf = widget.session.leaf;
        final handles = selection != null && !_selecting && leaf != null
            ? _boxes(leaf, selection!.$1, selection!.$2)
            : const <Rect>[];
        return Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Stack(
            children: [
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _onDown,
                  onPointerMove: _onMove,
                  onPointerUp: _onUp,
                  onPointerCancel: _onCancel,
                  onPointerSignal: _onSignal,
                  child: Semantics(
                    label: leaf == null
                        ? null
                        : [
                            for (var c = 0; c < leaf.columns; c++)
                              ?leaf.page(c)?.text,
                          ].join('\n'),
                    onScrollLeft: forward,
                    onScrollRight: back,
                    child: CustomPaint(painter: TurningPainter(this)),
                  ),
                ),
              ),
              if (handles.isNotEmpty) ...[
                _handle(handles.first.topLeft, handles.first.height, true),
                _handle(handles.last.topRight, handles.last.height, false),
              ],
            ],
          ),
        );
      },
    );
  }

  /// The knobs at either end of a selection.
  Widget _handle(Offset at, double height, bool start) {
    const room = 22.0;
    final color = widget.paper.ink;
    return Positioned(
      left: at.dx - room,
      top: at.dy - room,
      width: room * 2,
      height: height + room * 2,
      child: GestureDetector(
        onPanUpdate: (d) {
          final box = context.findRenderObject()! as RenderBox;
          final spot = _spot(box.globalToLocal(d.globalPosition));
          final s = selection;
          if (spot == null || s == null) return;
          setState(() {
            if (start && spot < s.$2) selection = (spot, s.$2);
            if (!start && s.$1 < spot) selection = (s.$1, spot);
          });
          repaint();
        },
        onPanEnd: (_) => _tellSelection(),
        child: CustomPaint(painter: _HandlePainter(color, room, start)),
      ),
    );
  }
}

class _HandlePainter extends CustomPainter {
  const _HandlePainter(this.color, this.room, this.start);
  final Color color;
  final double room;
  final bool start;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    canvas
      ..drawRect(Rect.fromLTRB(room - 1, room, room + 1, size.height - room), p)
      ..drawCircle(
        Offset(room, start ? room - 3 : size.height - room + 3),
        5,
        p,
      );
  }

  @override
  bool shouldRepaint(_HandlePainter old) => old.color != color;
}
