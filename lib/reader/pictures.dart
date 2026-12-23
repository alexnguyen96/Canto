import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/text.dart' show fold;
import '../data/settings.dart' show PageTurn;
import 'layout.dart' show pictureSize;
import 'turning.dart';

/// A book whose pages are pictures: a PDF, or a comic.
abstract class PictureBook {
  static Future<PictureBook> open(Uint8List bytes, String format) async =>
      format == 'pdf' ? await _Pdf.open(bytes) : _Comic(bytes);

  int get count;

  /// Of a page, from 0. Only the proportions matter.
  Size sizeOf(int page);
  Future<ui.Image?> render(int page, int width);
  List<({String title, int page, int depth})> contents = const [];

  /// What is written on a page, for searching.
  Future<String?> text(int page) async => null;
  bool get hasText => false;
  Color? get paper => null;
  Future<void> dispose() async {}
}

class _Pdf extends PictureBook {
  _Pdf(this._doc);
  final PdfDocument _doc;

  static Future<_Pdf> open(Uint8List bytes) async {
    await pdfrxFlutterInitialize();
    final book = _Pdf(await PdfDocument.openData(bytes, sourceName: 'book'));
    final out = <({String title, int page, int depth})>[];
    void walk(List<PdfOutlineNode> nodes, int depth) {
      for (final n in nodes) {
        if (n.dest case final d?) {
          out.add((
            title: n.title.trim(),
            page: math.max(0, d.pageNumber - 1),
            depth: depth,
          ));
        }
        if (depth < 3) walk(n.children, depth + 1);
      }
    }

    walk(await book._doc.loadOutline(), 0);
    book.contents = out;
    return book;
  }

  @override
  int get count => _doc.pages.length;
  @override
  Size sizeOf(int page) =>
      Size(_doc.pages[page].width, _doc.pages[page].height);
  @override
  Color? get paper => const Color(0xffffffff);
  @override
  bool get hasText => true;

  @override
  Future<ui.Image?> render(int page, int width) async {
    final p = _doc.pages[page];
    final picture = await p.render(
      fullWidth: width.toDouble(),
      fullHeight: width * p.height / p.width,
    );
    if (picture == null) return null;
    try {
      return await picture.createImage();
    } finally {
      picture.dispose();
    }
  }

  @override
  Future<String?> text(int page) async =>
      (await _doc.pages[page].loadText())?.fullText;

  @override
  Future<void> dispose() => _doc.dispose();
}

class _Comic extends PictureBook {
  _Comic(Uint8List bytes) {
    final number = RegExp(r'\d+');
    // Page 10 comes after page 9, whatever the letters say.
    String key(String s) =>
        s.toLowerCase().replaceAllMapped(number, (m) => m[0]!.padLeft(8, '0'));
    _pages = [
      for (final f in ZipDecoder().decodeBytes(bytes).files)
        if (f.isFile &&
            !f.name.split('/').last.startsWith('.') &&
            !f.name.startsWith('__MACOSX') &&
            RegExp(
              r'\.(jpe?g|png|webp|gif|bmp)$',
              caseSensitive: false,
            ).hasMatch(f.name))
          f,
    ]..sort((a, b) => key(a.name).compareTo(key(b.name)));
    if (_pages.isEmpty) {
      throw const FormatException('There are no pictures in this comic.');
    }
  }

  late final List<ArchiveFile> _pages;
  final _sizes = <int, Size>{};

  @override
  int get count => _pages.length;
  @override
  Size sizeOf(int page) => _sizes[page] ??=
      () {
        final b = _pages[page].readBytes();
        return b == null ? null : pictureSize(b);
      }() ??
      const Size(2, 3);

  @override
  Future<ui.Image?> render(int page, int width) async {
    final b = _pages[page].readBytes();
    if (b == null) return null;
    final own = sizeOf(page).width;
    final codec = await ui.instantiateImageCodec(
      b,
      targetWidth: own > width ? width : null,
    );
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    return image;
  }
}

/// Shows a [PictureBook], turns its pages and enlarges them.
class Pictures extends StatefulWidget {
  const Pictures({
    super.key,
    required this.book,
    required this.page,
    required this.turn,
    required this.ground,
    required this.dark,
    required this.onPage,
    required this.onMiddle,
    required this.onEnd,
    required this.bothForward,
  });
  final PictureBook book;

  /// From 0.
  final int page;
  final PageTurn turn;
  final Color ground;
  final bool dark;
  final void Function(int page) onPage;
  final VoidCallback onMiddle;
  final VoidCallback onEnd;
  final bool bothForward;

  @override
  State<Pictures> createState() => PicturesState();
}

class PicturesState extends State<Pictures>
    with SingleTickerProviderStateMixin, Turning<OpenPages, Pictures> {
  final _images = <int, ({ui.Image image, int width})>{};
  final _loading = <int, int>{};

  double _zoom = 1;
  Offset _pan = Offset.zero;

  @override
  PageTurn get turn =>
      widget.turn == PageTurn.scroll ? PageTurn.slide : widget.turn;
  @override
  Color get ground => widget.ground;
  @override
  int columns = 1;
  late OpenPages _leaf = OpenPages(_leafOf(widget.page));

  /// With two pages side by side the cover stands alone.
  int _leafOf(int page) => columns == 1 ? page : (page + 1) ~/ 2;
  int get _leaves =>
      columns == 1 ? widget.book.count : widget.book.count ~/ 2 + 1;
  int? _pageIn(OpenPages l, int column) {
    final p = columns == 1 ? l.index : l.index * 2 - 1 + column;
    return p < 0 || p >= widget.book.count ? null : p;
  }

  int get _firstPage => _pageIn(_leaf, 0) ?? 0;

  @override
  OpenPages? get current => _leaf;
  @override
  OpenPages? after(OpenPages l) =>
      l.index + 1 < _leaves ? OpenPages(l.index + 1) : null;
  @override
  OpenPages? before(OpenPages l) => l.index > 0 ? OpenPages(l.index - 1) : null;
  @override
  void show(OpenPages leaf) {
    _leaf = leaf;
    _fetch();
    widget.onPage(_firstPage);
  }

  @override
  void willTurn() => _reset();
  @override
  void atEnd() => widget.onEnd();

  @override
  void didUpdateWidget(Pictures oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.page != _firstPage && !isTurning) {
      _leaf = OpenPages(_leafOf(widget.page));
      _reset();
      _fetch();
    }
    repaint();
  }

  @override
  void dispose() {
    for (final i in _images.values) {
      i.image.dispose();
    }
    super.dispose();
  }

  void _reset() {
    if (_zoom == 1) return;
    _zoom = 1;
    _pan = Offset.zero;
    repaint();
  }

  /// The pages open and beside them, as sharp as they are shown.
  void _fetch() {
    final near = <int>{
      for (final d in const [0, 1, -1])
        for (var c = 0; c < columns; c++)
          ?_pageIn(OpenPages(_leaf.index + d), c),
    };
    for (final p in near) {
      final open = p == _pageIn(_leaf, 0) || p == _pageIn(_leaf, 1);
      final fit = _fit(p).width * density;
      final want = (fit * (open ? math.min(_zoom, 4) : 1)).round().clamp(
        64,
        4000,
      );
      if ((_images[p]?.width ?? 0) >= want || (_loading[p] ?? 0) >= want) {
        continue;
      }
      _loading[p] = want;
      unawaited(_load(p, want));
    }
    for (final p in _images.keys.toList()) {
      if (!near.contains(p)) _images.remove(p)!.image.dispose();
    }
  }

  Future<void> _load(int p, int width) async {
    try {
      final image = await widget.book.render(p, width);
      if (image == null) return;
      if (!mounted || (_images[p]?.width ?? 0) >= width) return image.dispose();
      _images[p]?.image.dispose();
      _images[p] = (image: image, width: width);
      repaint();
    } catch (e) {
      debugPrint('Page ${p + 1}: $e');
    } finally {
      if (_loading[p] == width) _loading.remove(p);
    }
  }

  Size _fit(int page) => applyBoxFit(
    BoxFit.contain,
    widget.book.sizeOf(page),
    Size(pageWidth, area.height),
  ).destination;

  @override
  void drawPage(Canvas canvas, OpenPages leaf, int column) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, pageWidth, area.height),
      Paint()..color = widget.ground,
    );
    final p = _pageIn(leaf, column);
    if (p == null) return;
    final size = _fit(p);
    final at =
        Offset(
          columns == 1
              ? (pageWidth - size.width) / 2
              : column == 0
              ? pageWidth - size.width
              : 0,
          (area.height - size.height) / 2,
        ) &
        size;
    final image = _images[p]?.image;
    if (image == null) return;
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      at,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  // Touch

  double _zoomed = 1;
  Offset _focal = Offset.zero, _panned = Offset.zero;
  bool _turning = false;
  Offset _down = Offset.zero;

  void _limit() {
    _zoom = _zoom.clamp(1, 6);
    final x = area.width * (_zoom - 1) / 2, y = area.height * (_zoom - 1) / 2;
    _pan = Offset(_pan.dx.clamp(-x, x), _pan.dy.clamp(-y, y));
  }

  void _scaleStart(ScaleStartDetails d) {
    _zoomed = _zoom;
    _panned = _pan;
    _focal = _down = d.localFocalPoint;
    _turning = false;
  }

  void _scale(ScaleUpdateDetails d) {
    if (_turning) return drag(d.localFocalPoint);
    if (d.pointerCount < 2 && _zoom <= 1.01) {
      final by = d.localFocalPoint - _down;
      if (by.dx.abs() > 6 &&
          by.dx.abs() > by.dy.abs() &&
          turn != PageTurn.none) {
        _turning = true;
        startDrag(d.localFocalPoint, _down.dy, forward: by.dx < 0);
      }
      return;
    }
    _zoom = (_zoomed * d.scale).clamp(1, 6);
    // What lies under the fingers stays there.
    final middle = area.center(Offset.zero);
    _pan =
        (d.localFocalPoint - middle) -
        (_focal - middle - _panned) * (_zoom / _zoomed);
    _limit();
    repaint();
  }

  void _scaleEnd(ScaleEndDetails d) {
    if (_turning) {
      endDrag();
      _turning = false;
      return;
    }
    if (_zoom < 1.05) _reset();
    _fetch();
  }

  void _doubleTap(TapDownDetails d) {
    if (_zoom > 1) {
      _reset();
    } else {
      _zoom = 2.2;
      _pan = (area.center(Offset.zero) - d.localPosition) * (_zoom - 1);
      _limit();
      repaint();
      _fetch();
    }
  }

  void _tap(TapUpDetails d) {
    final x = d.localPosition.dx, edge = math.max(60.0, area.width * .22);
    if (_zoom > 1) return widget.onMiddle();
    if (x < edge) {
      final y = d.localPosition.dy;
      unawaited(widget.bothForward ? forward(grab: y) : back(grab: y));
    } else if (x > area.width - edge) {
      unawaited(forward(grab: d.localPosition.dy));
    } else {
      widget.onMiddle();
    }
  }

  TapDownDetails? _second;

  @override
  Widget build(BuildContext context) {
    density = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final two = box.maxWidth > box.maxHeight * 1.15 ? 2 : 1;
        if (box.biggest != area || two != columns) {
          final page = widget.page;
          area = box.biggest;
          columns = two;
          _leaf = OpenPages(_leafOf(page));
          _fetch();
        }
        return Focus(
          autofocus: true,
          onKeyEvent: (_, e) {
            if (e is KeyUpEvent) return KeyEventResult.ignored;
            final k = e.logicalKey;
            if (k == LogicalKeyboardKey.arrowRight ||
                k == LogicalKeyboardKey.space ||
                k == LogicalKeyboardKey.pageDown) {
              unawaited(forward());
            } else if (k == LogicalKeyboardKey.arrowLeft ||
                k == LogicalKeyboardKey.pageUp) {
              unawaited(back());
            } else {
              return KeyEventResult.ignored;
            }
            return KeyEventResult.handled;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onScaleStart: _scaleStart,
            onScaleUpdate: _scale,
            onScaleEnd: _scaleEnd,
            onTapUp: _tap,
            onDoubleTapDown: (d) => _second = d,
            onDoubleTap: () => _doubleTap(_second!),
            child: Semantics(
              label: 'Page ${_firstPage + 1} of ${widget.book.count}',
              onScrollLeft: forward,
              onScrollRight: back,
              child: ClipRect(
                child: CustomPaint(painter: _Zoomed(this), size: Size.infinite),
              ),
            ),
          ),
        );
      },
    );
  }
}

class OpenPages {
  const OpenPages(this.index);
  final int index;
}

class _Zoomed extends TurningPainter {
  _Zoomed(this.view) : super(view);
  final PicturesState view;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = view.ground);
    if (view._zoom > 1) {
      final m = size.center(Offset.zero) + view._pan;
      canvas
        ..save()
        ..translate(m.dx, m.dy)
        ..scale(view._zoom)
        ..translate(-size.width / 2, -size.height / 2);
      super.paint(canvas, size);
      canvas.restore();
    } else {
      super.paint(canvas, size);
    }
  }
}

/// Every page that has [query] on it.
Stream<({int page, String before, String match, String after})> searchPictures(
  PictureBook book,
  String query,
  bool Function() go,
) async* {
  final q = fold(query.trim());
  if (q.isEmpty) return;
  var n = 0;
  for (var i = 0; i < book.count && go(); i++) {
    final text = (await book.text(i))?.replaceAll(RegExp(r'\s+'), ' ');
    if (text == null) continue;
    final folded = fold(text);
    final hay = folded.length == text.length ? folded : text.toLowerCase();
    for (var at = hay.indexOf(q); at >= 0; at = hay.indexOf(q, at + q.length)) {
      final to = at + q.length;
      yield (
        page: i,
        before: text.substring(math.max(0, at - 40), at),
        match: text.substring(at, to),
        after: text.substring(to, math.min(text.length, to + 80)),
      );
      if (++n >= 300) return;
    }
  }
}
