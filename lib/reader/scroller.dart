import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'blocks.dart';
import 'layout.dart';
import 'pager.dart';
import 'session.dart';

/// The book as one long page. Its chapters are set in the pages of a screen,
/// which follow one another without a gap.
class Scroller extends StatefulWidget {
  const Scroller({
    super.key,
    required this.session,
    required this.paper,
    required this.margins,
    required this.shades,
    required this.onMiddle,
    required this.onLink,
    required this.onSelected,
    required this.onCleared,
    required this.onShade,
    required this.onPicture,
    required this.onTurned,
  });
  final ReadingSession session;
  final Paper paper;
  final Margins margins;
  final List<Shade> Function(int item) shades;
  final VoidCallback onMiddle;
  final void Function(String link) onLink;
  final void Function(Leaf leaf, Spot a, Spot b, Rect at) onSelected;

  /// The selection was tapped away.
  final VoidCallback onCleared;
  final bool Function(Leaf leaf, Spot at, Rect box) onShade;
  final void Function(String path) onPicture;
  final VoidCallback onTurned;

  @override
  State<Scroller> createState() => ScrollerState();
}

class ScrollerState extends State<Scroller> {
  /// The view begins here and grows both ways.
  late (int, int) _anchor;
  PageStyle? _style;
  final _after = <(int, int)>[], _before = <(int, int)>[];
  final _scroll = ScrollController();
  final _tiles = <(int, int), _TileState>{};
  Leaf? _mine;
  Timer? _settle;

  @override
  void initState() {
    super.initState();
    _start();
    widget.session.addListener(_changed);
    _scroll.addListener(_scrolled);
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    _settle?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(Scroller oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.session.style == _style) return;
    _start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _start() {
    final l = widget.session.leaf!;
    _mine = l;
    _style = widget.session.style;
    _anchor = (l.item, l.index);
    _after
      ..clear()
      ..add(_anchor);
    _before.clear();
  }

  /// Someone jumped to another place, or changed the type.
  void _changed() {
    final l = widget.session.leaf;
    if (l == null || !mounted) return;
    if (l.same(_mine) && widget.session.style == _style) {
      return setState(() {});
    }
    setState(_start);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  (int, int)? _next((int, int) p, bool forward) {
    final s = widget.session;
    final l = s.at(p.$1, p.$2);
    final to = forward ? s.after(l) : s.before(l);
    return to == null ? null : (to.item, to.index);
  }

  (int, int)? _item(List<(int, int)> list, int i, bool forward) {
    while (list.length <= i) {
      final next = _next(list.isEmpty ? _anchor : list.last, forward);
      if (next == null) return null;
      list.add(next);
    }
    return list[i];
  }

  void _scrolled() {
    _settle ??= Timer(const Duration(milliseconds: 250), () {
      _settle = null;
      if (!mounted) return;
      final top = widget.margins.top;
      for (final e in _tiles.entries.toList()) {
        final box = e.value.context.findRenderObject() as RenderBox?;
        if (box == null || !box.attached) continue;
        final y = box
            .localToGlobal(Offset.zero, ancestor: context.findRenderObject())
            .dy;
        if (y <= top + 1 && y + box.size.height > top + 1) {
          final l = widget.session.at(e.key.$1, e.key.$2);
          if (l.same(_mine)) return;
          _mine = l;
          widget.session.show(l);
          widget.onTurned();
          return;
        }
      }
    });
  }

  /// One screen on, or back.
  void turn(bool forward) {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    unawaited(
      _scroll.animateTo(
        (p.pixels + (forward ? 1 : -1) * (p.viewportDimension - 80)).clamp(
          p.minScrollExtent,
          p.maxScrollExtent,
        ),
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void clearSelection() {
    for (final t in _tiles.values) {
      t.clear();
    }
  }

  Widget _tile((int, int) at) => _Tile(this, at, key: ValueKey(at));

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: widget.paper.ground,
    child: Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is KeyUpEvent) return KeyEventResult.ignored;
        final k = e.logicalKey;
        final on =
            k == LogicalKeyboardKey.arrowDown ||
            k == LogicalKeyboardKey.space ||
            k == LogicalKeyboardKey.pageDown;
        if (!on &&
            k != LogicalKeyboardKey.arrowUp &&
            k != LogicalKeyboardKey.pageUp) {
          return KeyEventResult.ignored;
        }
        turn(on);
        return KeyEventResult.handled;
      },
      child: Padding(
        padding: EdgeInsets.only(top: widget.margins.top * .6),
        child: CustomScrollView(
          controller: _scroll,
          center: const ValueKey('on'),
          anchor: 0,
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverList.builder(
              itemBuilder: (_, i) {
                final at = _item(_before, i, false);
                return at == null ? null : _tile(at);
              },
            ),
            SliverList.builder(
              key: const ValueKey('on'),
              itemBuilder: (_, i) {
                final at = _item(_after, i, true);
                return at == null ? null : _tile(at);
              },
            ),
          ],
        ),
      ),
    ),
  );
}

class _Tile extends StatefulWidget {
  const _Tile(this.view, this.at, {super.key});
  final ScrollerState view;
  final (int, int) at;
  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  (Spot, Spot)? _selection, _word;

  ReadingSession get _session => widget.view.widget.session;
  Leaf get _leaf => _session.at(widget.at.$1, widget.at.$2);
  double get _side => widget.view.widget.margins.side;

  @override
  void initState() {
    super.initState();
    widget.view._tiles[widget.at] = this;
  }

  @override
  void dispose() {
    if (widget.view._tiles[widget.at] == this) {
      widget.view._tiles.remove(widget.at);
    }
    super.dispose();
  }

  void clear() {
    if (_selection != null) setState(() => _selection = null);
  }

  void _tap(TapUpDetails d) {
    final view = widget.view.widget;
    if (_selection != null) {
      clear();
      return view.onCleared();
    }
    final l = _leaf, o = Offset(_side, 0);
    final t = touched(l.set, l.set.pages[l.index], d.localPosition - o);
    if (t.link != null) return view.onLink(t.link!);
    if (t.spot != null && view.onShade(l, t.spot!, _onScreen(t.box!))) return;
    if (t.picture != null) return view.onPicture(t.picture!);
    view.onMiddle();
  }

  Rect _onScreen(Rect r) {
    final box = context.findRenderObject()! as RenderBox;
    final o = box.localToGlobal(
      Offset(_side, 0),
      ancestor: widget.view.context.findRenderObject(),
    );
    return r.shift(o);
  }

  Spot? _spot(Offset at) {
    final l = _leaf;
    return l.set.pages[l.index].spotAt(at - Offset(_side, 0));
  }

  void _hold(LongPressStartDetails d) {
    final s = _spot(d.localPosition);
    if (s == null) return;
    final (a, b) = _leaf.set.blocks[s.block].wordAt(s.offset);
    if (b <= a) return;
    unawaited(HapticFeedback.selectionClick());
    widget.view.clearSelection();
    setState(() => _selection = _word = (Spot(s.block, a), Spot(s.block, b)));
  }

  void _extend(LongPressMoveUpdateDetails d) {
    final s = _spot(d.localPosition), w = _word;
    if (s == null || w == null) return;
    setState(
      () => _selection = s < w.$1
          ? (s, w.$2)
          : w.$2 < s
          ? (w.$1, s)
          : w,
    );
  }

  void _release(LongPressEndDetails _) {
    final s = _selection;
    if (s == null) return;
    final l = _leaf;
    final boxes = l.set.pages[l.index].rects(s.$1, s.$2);
    if (boxes.isEmpty) return;
    widget.view.widget.onSelected(
      l,
      s.$1,
      s.$2,
      _onScreen(boxes.reduce((a, b) => a.expandToInclude(b))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = _leaf, style = _session.style!;
    final page = l.set.pages[l.index];
    final last = page.pieces.lastOrNull;
    var height = last == null ? 0.0 : last.y + last.height;
    if (l.index == l.count - 1) {
      height += style.size * 3; // before the next chapter
    } else if (last != null && last.to == last.set.lineCount) {
      final next = l.set.pages[l.index + 1].pieces.first;
      height += next.set.block.before * style.size;
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: _tap,
      onLongPressStart: _hold,
      onLongPressMoveUpdate: _extend,
      onLongPressEnd: _release,
      child: Semantics(
        label: page.text,
        child: CustomPaint(
          size: Size(double.infinity, math.max(1, height)),
          painter: _TilePainter(
            widget.view.widget,
            widget.at,
            _selection,
            Object(),
          ),
        ),
      ),
    );
  }
}

class _TilePainter extends CustomPainter {
  const _TilePainter(this.view, this.at, this.selection, this.version);
  final Scroller view;
  final (int, int) at;
  final (Spot, Spot)? selection;
  final Object version;

  @override
  void paint(Canvas canvas, Size size) {
    final l = view.session.at(at.$1, at.$2);
    canvas
      ..save()
      ..translate(view.margins.side, 0);
    paintPage(canvas, l.set.pages[l.index], view.session.style!, [
      ...view.shades(l.item),
      if (selection case (final a, final b))
        Shade(
          a,
          b,
          view.paper.dark ? const Color(0x66ffffff) : const Color(0x33000000),
        ),
    ], view.session.image);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TilePainter old) => old.version != version;
}
