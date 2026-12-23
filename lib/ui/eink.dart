import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../reader/keys.dart';
import 'theme.dart';

/// Something is on its way. An e-ink screen would smear what turns.
class Spinner extends StatelessWidget {
  const Spinner({super.key, this.color, this.radius = 10});
  final Color? color;
  final double radius;

  @override
  Widget build(BuildContext context) => context.isEink
      ? Icon(
          CupertinoIcons.hourglass,
          size: radius * 2,
          color: color ?? context.colors.ink,
          semanticLabel: 'Please wait',
        )
      : CupertinoActivityIndicator(color: color, radius: radius);
}

/// What pulling a page down does, for screens where nothing can be pulled.
class Pulls extends InheritedWidget {
  const Pulls({super.key, required this.onPull, required super.child});
  final Future<void> Function() onPull;
  @override
  bool updateShouldNotify(Pulls oldWidget) => false;
}

/// Lists follow the mouse and the pen as they follow a finger. On e-ink they
/// do not follow at all: a swipe turns to the next page of the list.
class Scrolls extends CupertinoScrollBehavior {
  const Scrolls({required this.pages});
  final bool pages;

  @override
  Set<PointerDeviceKind> get dragDevices =>
      pages ? const {} : PointerDeviceKind.values.toSet();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      pages ? const ClampingScrollPhysics() : super.getScrollPhysics(context);

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => pages ? child : super.buildScrollbar(context, child, details);

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (!pages) return super.buildOverscrollIndicator(context, child, details);
    // The context is the scrollable's own.
    final own = context is StatefulElement ? context.state : null;
    return own is ScrollableState ? ListPages(own, child: child) : child;
  }

  @override
  bool shouldNotify(Scrolls oldDelegate) => oldDelegate.pages != pages;
}

/// Turns a list page by page.
class ListPages extends StatefulWidget {
  const ListPages(this.list, {super.key, required this.child});
  final ScrollableState list;
  final Widget child;

  static final _all = <_ListPagesState>[];

  /// Turns the list in front. False when there is none.
  static bool turnFront(int by) {
    for (final s in _all.reversed) {
      if (s._isVertical && s._isInFront) {
        s._turn(by);
        return true;
      }
    }
    return false;
  }

  /// For the keys that turn pages; those of the reader's come first.
  static bool onKey(KeyEvent e) {
    final by = turnOf(
      e.logicalKey,
      next: LogicalKeyboardKey.arrowDown,
      last: LogicalKeyboardKey.arrowUp,
    );
    if (by == 0) return false;
    final typing = primaryFocus?.context?.widget is EditableText;
    if (typing) return false;
    // The release belongs to the press, or the system would act on it.
    return e is KeyUpEvent ? _all.isNotEmpty : turnFront(by);
  }

  @override
  State<ListPages> createState() => _ListPagesState();
}

class _ListPagesState extends State<ListPages> {
  double _dragged = 0;

  ScrollPosition get _at => widget.list.position;
  bool get _isVertical =>
      axisDirectionToAxis(widget.list.axisDirection) == Axis.vertical;

  bool get _isInFront {
    if (!mounted || !TickerMode.valuesOf(context).enabled) return false;
    BuildContext? at = context;
    while (at != null && at.mounted) {
      final route = ModalRoute.of(at);
      if (route == null) return true;
      if (!route.isCurrent) return false;
      at = route.navigator?.context;
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    ListPages._all.add(this);
  }

  @override
  void dispose() {
    ListPages._all.remove(this);
    super.dispose();
  }

  bool _turn(int by) {
    final p = _at;
    if (!p.hasContentDimensions || !p.hasPixels) return false;
    var covered = 48.0;
    if (_isVertical) {
      final bars = MediaQuery.paddingOf(context);
      covered += bars.vertical + (bars.top > 0 ? 44 : 0);
    }
    final step = math.max(
      p.viewportDimension * .4,
      p.viewportDimension - covered,
    );
    final to = (p.pixels + by * step).clamp(
      p.minScrollExtent,
      p.maxScrollExtent,
    );
    if ((to - p.pixels).abs() < 1) return false;
    p.jumpTo(to);
    return true;
  }

  void _drop() {
    final way = _dragged;
    _dragged = 0;
    if (way.abs() < 24) return;
    if (_turn(way < 0 ? 1 : -1) || way < 90 || !_isVertical) return;
    final pulls = context.getInheritedWidgetOfExactType<Pulls>();
    if (pulls != null) unawaited(pulls.onPull());
  }

  @override
  Widget build(BuildContext context) {
    void move(DragUpdateDetails d) => _dragged += d.primaryDelta ?? 0;
    final list = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: _isVertical ? move : null,
      onVerticalDragEnd: _isVertical ? (_) => _drop() : null,
      onHorizontalDragUpdate: _isVertical ? null : move,
      onHorizontalDragEnd: _isVertical ? null : (_) => _drop(),
      child: widget.child,
    );
    if (!_isVertical) return list;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) {
        if (n.depth == 0 && mounted) setState(() {});
        return false;
      },
      child: CustomPaint(
        foregroundPainter: _Mark(
          _at,
          context.colors.ink,
          MediaQuery.paddingOf(context),
        ),
        child: list,
      ),
    );
  }
}

/// Where in the list this page is.
class _Mark extends CustomPainter {
  _Mark(this.at, this.color, this.room) : super(repaint: at);
  final ScrollPosition at;
  final Color color;
  final EdgeInsets room;

  @override
  void paint(Canvas canvas, Size size) {
    if (!at.hasContentDimensions || !at.hasPixels) return;
    final all = at.maxScrollExtent - at.minScrollExtent;
    if (all < 8) return;
    final track = size.height - room.vertical - 8;
    final length = math.max(
      24.0,
      track * at.viewportDimension / (all + at.viewportDimension),
    );
    final y = (track - length) * ((at.pixels - at.minScrollExtent) / all);
    canvas.drawRect(
      Rect.fromLTWH(size.width - 4, room.top + 4 + y, 3, length),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_Mark old) =>
      old.at != at || old.color != color || old.room != room;
}

/// Black and then nothing, which clears what earlier pages left on the screen.
/// It happens whenever [turns] grew by [every].
class Flash extends StatefulWidget {
  const Flash({super.key, required this.turns, required this.every});
  final ValueListenable<int> turns;
  final int Function() every;
  @override
  State<Flash> createState() => _FlashState();
}

class _FlashState extends State<Flash> {
  int _since = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.turns.addListener(_turned);
  }

  @override
  void dispose() {
    widget.turns.removeListener(_turned);
    _timer?.cancel();
    super.dispose();
  }

  void _turned() {
    final every = widget.every();
    if (every == 0 || ++_since < every) return;
    _since = 0;
    _timer?.cancel();
    setState(
      () => _timer = Timer(const Duration(milliseconds: 180), () {
        if (mounted) setState(() => _timer = null);
      }),
    );
  }

  @override
  Widget build(BuildContext context) => _timer == null
      ? const SizedBox()
      : const Positioned.fill(child: ColoredBox(color: Color(0xff000000)));
}
