import 'dart:math' as math;

import 'package:flutter/painting.dart' show TextAlign;

import 'css.dart';
import 'dom.dart';
import 'epub.dart';

/// How a stretch of text looks, relative to the reader's own settings.
class Look {
  const Look({
    this.bold = false,
    this.italic = false,
    this.mono = false,
    this.underline = false,
    this.strike = false,
    this.scale = 1,
    this.family = '',
    this.link,
  });
  final bool bold, italic, mono, underline, strike;
  final double scale;

  /// Of the book's own fonts.
  final String family;

  /// Where a tap leads.
  final String? link;

  Look but({
    bool? bold,
    bool? italic,
    bool? mono,
    bool? underline,
    bool? strike,
    double? scale,
    String? family,
    String? link,
  }) => Look(
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    mono: mono ?? this.mono,
    underline: underline ?? this.underline,
    strike: strike ?? this.strike,
    scale: scale ?? this.scale,
    family: family ?? this.family,
    link: link ?? this.link,
  );

  @override
  bool operator ==(Object other) =>
      other is Look &&
      other.bold == bold &&
      other.italic == italic &&
      other.mono == mono &&
      other.underline == underline &&
      other.strike == strike &&
      other.scale == scale &&
      other.family == family &&
      other.link == link;
  @override
  int get hashCode =>
      Object.hash(bold, italic, mono, underline, strike, scale, family, link);
}

class Run {
  Run(this.start, this.end, this.look);
  final int start;
  int end;
  final Look look;
}

/// [length] characters of a block from [at] are those of [node] from [from].
class Source {
  Source(this.at, this.node, this.from, this.length);
  final int at;
  final Text node;
  final int from;
  int length;
}

/// A place in a chapter: a block and a character in it.
class Spot implements Comparable<Spot> {
  const Spot(this.block, this.offset);
  final int block;
  final int offset;

  @override
  int compareTo(Spot o) =>
      block != o.block ? block - o.block : offset - o.offset;
  bool operator <(Spot o) => compareTo(o) < 0;
  bool operator <=(Spot o) => compareTo(o) <= 0;
  @override
  bool operator ==(Object other) =>
      other is Spot && other.block == block && other.offset == offset;
  @override
  int get hashCode => Object.hash(block, offset);
}

/// Lengths are in ems of the reader's text size.
sealed class Block {
  /// The gap above, the larger of what the two blocks ask for.
  double before = 0;
  double left = 0, right = 0;
  bool newPage = false;
}

class Para extends Block {
  String text = '';
  final runs = <Run>[];
  final sources = <Source>[];

  /// Pictures within the line, by their place in [text].
  final pictures = <int, Picture>{};
  TextAlign? align;
  double indent = 0;

  /// 1 to 6 for headings, else 0.
  int heading = 0;

  /// What stands before a list item.
  String marker = '';
  bool preformatted = false;
}

class Picture extends Block {
  Picture(this.path, this.alt, {this.width, this.link});
  final String path;
  final String alt;

  /// Of the page, from 0 to 1, when the book says.
  final double? width;
  final String? link;
}

class Line extends Block {}

/// A file of the book as a list of blocks.
class Chapter {
  Chapter(this.item, this.root, this.blocks, this._elements) {
    var n = 0;
    for (final b in blocks) {
      _before.add(n);
      n += b is Para ? b.text.length : 200;
    }
    length = math.max(1, n);
  }

  factory Chapter.of(Epub book, int item) {
    final (root, sheets) = book.document(item);
    final builder = _Builder(book.spine[item].path, sheets);
    builder.run(root);
    return Chapter(item, root, builder.blocks, builder.elements);
  }

  final int item;
  final El root;
  final List<Block> blocks;
  final Map<El, Spot> _elements;
  final _before = <int>[];
  late final int length;

  double fraction(Spot s) => blocks.isEmpty
      ? 0
      : ((_before[s.block] + s.offset) / length).clamp(0, 1).toDouble();

  Spot at(double fraction) {
    if (blocks.isEmpty) return const Spot(0, 0);
    final n = (fraction * length).round();
    final i = math.max(0, _before.lastIndexWhere((b) => b <= n));
    final b = blocks[i];
    return Spot(i, b is Para ? math.min(n - _before[i], b.text.length) : 0);
  }

  /// The place of an element with this id.
  Spot? anchor(String id) {
    if (id.isEmpty) return const Spot(0, 0);
    final e = root.find((e) => e.id == id || e.attributes['name'] == id);
    return e == null ? null : _elements[e];
  }

  Point? _point(Spot s) {
    if (s.block >= blocks.length) return null;
    final b = blocks[s.block];
    if (b is! Para || b.sources.isEmpty) {
      // The element that made it.
      return _elements.entries
          .where((e) => e.value == Spot(s.block, 0))
          .map((e) => Point(e.key))
          .lastOrNull;
    }
    final i = math.max(0, b.sources.lastIndexWhere((x) => x.at <= s.offset));
    final x = b.sources[i];
    return Point(x.node, x.from + (s.offset - x.at).clamp(0, x.length));
  }

  String cfi(Spot start, [Spot? end]) {
    final a = _point(start), b = end == null ? null : _point(end);
    return a == null ? 'epubcfi(/6/${item * 2 + 2}!/4)' : makeCfi(item, a, b);
  }

  late final Map<Text, List<(int, Source)>> _nodes = () {
    final out = <Text, List<(int, Source)>>{};
    for (final (i, b) in blocks.indexed) {
      if (b is! Para) continue;
      for (final s in b.sources) {
        (out[s.node] ??= []).add((i, s));
      }
    }
    return out;
  }();

  Spot? _spot(Point? p) {
    if (p == null) return null;
    switch (p.node) {
      case final Text node:
        final list = _nodes[node];
        if (list == null) {
          // Blank text between elements: what follows it.
          final siblings = node.parent!.children;
          for (final n in siblings.skip(siblings.indexOf(node) + 1)) {
            final s = n is El ? _elements[n] : null;
            if (s != null) return s;
          }
          return _elements[node.parent];
        }
        for (final (block, s) in list) {
          if (p.offset <= s.from + s.length) {
            return Spot(block, s.at + math.max(0, p.offset - s.from));
          }
        }
        final (block, s) = list.last;
        return Spot(block, s.at + s.length);
      case final El e:
        for (El? at = e; at != null; at = at.parent) {
          final s = _elements[at];
          if (s != null) return s;
        }
        return null;
    }
  }

  Spot? find(Cfi cfi) => _spot(cfi.start(root));
  (Spot, Spot)? range(Cfi cfi) {
    final a = _spot(cfi.start(root)), b = _spot(cfi.end(root));
    return a == null || b == null || b <= a ? null : (a, b);
  }

  String textBetween(Spot a, Spot b) {
    final out = <String>[];
    for (var i = a.block; i <= b.block && i < blocks.length; i++) {
      final p = blocks[i];
      if (p is! Para) continue;
      final to = i == b.block
          ? math.min(b.offset, p.text.length)
          : p.text.length;
      final from = i == a.block ? math.min(a.offset, to) : 0;
      out.add(p.text.substring(from, to).replaceAll('\ufffc', ''));
    }
    return out.join('\n').trim();
  }
}

class _Style {
  const _Style({
    this.look = const Look(),
    this.align,
    this.indent = 0,
    this.left = 0,
    this.right = 0,
    this.pre = false,
    this.upper = false,
    this.heading = 0,
  });
  final Look look;
  final TextAlign? align;
  final double indent, left, right;
  final bool pre, upper;
  final int heading;

  _Style but({
    Look? look,
    TextAlign? align,
    double? indent,
    double? left,
    double? right,
    bool? pre,
    bool? upper,
    int? heading,
  }) => _Style(
    look: look ?? this.look,
    align: align ?? this.align,
    indent: indent ?? this.indent,
    left: left ?? this.left,
    right: right ?? this.right,
    pre: pre ?? this.pre,
    upper: upper ?? this.upper,
    heading: heading ?? this.heading,
  );
}

const _blockTags = {
  'address', 'article', 'aside', 'blockquote', 'body', 'center', 'dd', //
  'details', 'div', 'dl', 'dt', 'fieldset', 'figcaption', 'figure', 'footer',
  'form', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'header', 'html', 'li', 'main',
  'nav', 'ol', 'p', 'pre', 'section', 'summary', 'table', 'tbody', 'tfoot',
  'thead', 'tr', 'ul',
};
const _silentTags = {
  'head',
  'script',
  'style',
  'template',
  'audio',
  'video',
  'object',
  'iframe', //
  'rp', 'rt', 'math',
};
const _headings = [1.7, 1.45, 1.25, 1.1, 1.0, 1.0];
const _raised = {
  '0': '⁰', '1': '¹', '2': '²', '3': '³', '4': '⁴', '5': '⁵', '6': '⁶', //
  '7': '⁷', '8': '⁸', '9': '⁹',
};

class _Builder {
  _Builder(this.path, this.sheets);
  final String path;
  final List<StyleSheet> sheets;

  final blocks = <Block>[];
  final elements = <El, Spot>{};
  Para? _open;
  double _gap = 0;
  bool _break = false;
  String _marker = '';

  /// Elements that began since the last text, whose place is not known yet.
  final _waiting = <El>[];

  void run(El root) {
    final body = root.named('body');
    if (body != null) _element(body, const _Style());
    _close(0);
    // Whatever stayed empty at the end is as good as the last block.
    _settle(Spot(math.max(0, blocks.length - 1), 0));
  }

  void _settle(Spot s) {
    for (final e in _waiting) {
      elements[e] = s;
    }
    _waiting.clear();
  }

  void _place(Block b) {
    b
      ..before = _gap
      ..newPage = _break && blocks.isNotEmpty;
    _gap = 0;
    _break = false;
    blocks.add(b);
  }

  /// Ends the paragraph under way, with [after] ems below it.
  void _close(double after) {
    final p = _open;
    _open = null;
    if (p != null) {
      // Spaces at the end would push justified lines around.
      final text = p.preformatted ? p.text : p.text.trimRight();
      if (text.isEmpty) {
        // It was never more than spaces.
        blocks.removeLast();
        _gap = math.max(_gap, p.before);
        _break |= p.newPage;
        elements.removeWhere((e, s) {
          if (s.block != blocks.length) return false;
          _waiting.add(e);
          return true;
        });
      } else {
        p.text = text;
        for (final r in p.runs) {
          r.end = math.min(r.end, text.length);
        }
        p.runs.removeWhere((r) => r.start >= r.end);
      }
    }
    _gap = math.max(_gap, after);
  }

  void _element(El e, _Style s) {
    if (_silentTags.contains(e.tag) || e.attributes.containsKey('hidden')) {
      return;
    }
    final css = styleOf(e, sheets);
    final display = css['display'] ?? '';
    if (display == 'none' || css['visibility'] == 'hidden') return;
    _waiting.add(e);
    switch (e.tag) {
      case 'br':
        return _lineBreak(s);
      case 'hr':
        _close(0);
        _gap = math.max(_gap, 1);
        _place(Line());
        _settle(Spot(blocks.length - 1, 0));
        _gap = 1;
        return;
      case 'img' || 'image':
        return _picture(e, s, css);
      case 'td' || 'th':
        if (_open != null && _open!.text.isNotEmpty) _write(' \u2003', s);
    }

    final look = _look(e, s.look, css);
    final isBlock =
        _blockTags.contains(e.tag) && display != 'inline' ||
        display == 'block' ||
        display == 'list-item';
    if (!isBlock) {
      final inner = s.but(look: look, upper: _upper(css, s.upper), pre: s.pre);
      if (e.tag == 'sup' && RegExp(r'^\s*\d+\s*$').hasMatch(e.innerText)) {
        for (final c in e.children) {
          c is Text
              ? _write(c.text, inner, node: c, raised: true)
              : _any(c, inner);
        }
        return;
      }
      for (final c in e.children) {
        _any(c, inner);
      }
      return;
    }

    final heading = e.tag.length == 2 && e.tag[0] == 'h' && e.tag != 'hr'
        ? int.parse(e.tag[1])
        : s.heading;
    final indents = const {'blockquote', 'dd', 'ul', 'ol'}.contains(e.tag);
    // The margins of the page are the reader's to say.
    final page = e.tag == 'body' || e.tag == 'html';
    final own = page ? 0.0 : _length(css['margin-left'], look.scale);
    final padded = page ? 0.0 : _length(css['padding-left'], look.scale);
    final before =
        _length(css['margin-top'], look.scale) ??
        _usualGap(e.tag, plain: css.isEmpty);
    final after =
        _length(css['margin-bottom'], look.scale) ??
        _usualGap(e.tag, plain: css.isEmpty);
    final breaks = css['break-before'] ?? css['page-break-before'] ?? '';
    _close(before.clamp(0, 5));
    if (breaks == 'always' ||
        breaks == 'page' ||
        breaks == 'left' ||
        breaks == 'right') {
      _break = true;
    }
    final inner = _Style(
      look: look,
      align: switch (css['text-align']) {
        'center' => TextAlign.center,
        'right' || 'end' => TextAlign.right,
        'left' || 'start' => TextAlign.left,
        'justify' => TextAlign.justify,
        _ when e.tag == 'center' => TextAlign.center,
        _ when heading > 0 && s.align == TextAlign.justify => TextAlign.left,
        _ => s.align,
      },
      indent: heading > 0
          ? 0
          : (_length(css['text-indent'], look.scale) ?? s.indent).clamp(0, 4),
      left:
          (s.left +
                  ((own ?? 0) + (padded ?? 0)).clamp(0, 3) +
                  (own == null && padded == null && indents ? 1.5 : 0))
              .clamp(0, 8),
      right:
          (s.right +
                  (page
                          ? 0.0
                          : _length(css['margin-right'], look.scale) ??
                                (e.tag == 'blockquote' ? 1.5 : 0))
                      .clamp(0, 3))
              .clamp(0, 8),
      pre:
          s.pre ||
          e.tag == 'pre' ||
          (css['white-space'] ?? '').startsWith('pre'),
      upper: _upper(css, s.upper),
      heading: heading,
    );
    if (e.tag == 'li') _marker = _bullet(e, css);
    for (final c in e.children) {
      _any(c, inner);
    }
    _close(after.clamp(0, 5));
    if (css['page-break-after'] == 'always' || css['break-after'] == 'page') {
      _break = true;
    }
    if (e.tag == 'li') _marker = '';
  }

  void _any(Node n, _Style s) => switch (n) {
    Text() => _write(n.text, s, node: n),
    El() => _element(n, s),
  };

  /// Without styles, paragraphs need a gap to be told apart.
  static double _usualGap(String tag, {required bool plain}) => switch (tag) {
    'h1' || 'h2' || 'h3' => 1.2,
    'h4' || 'h5' || 'h6' => 1,
    'blockquote' || 'figure' || 'pre' || 'table' => 1,
    'p' => plain ? .8 : 0,
    'ul' || 'ol' || 'dl' => .6,
    'li' => .2,
    _ => 0,
  };

  static bool _upper(Map<String, String> css, bool outer) =>
      switch (css['text-transform']) {
        'uppercase' => true,
        null || 'inherit' => outer,
        _ => false,
      };

  Look _look(El e, Look o, Map<String, String> css) {
    var l = switch (e.tag) {
      'b' || 'strong' || 'th' || 'dt' => o.but(bold: true),
      'i' ||
      'em' ||
      'cite' ||
      'dfn' ||
      'var' ||
      'address' => o.but(italic: true),
      'u' || 'ins' => o.but(underline: true),
      's' || 'del' || 'strike' => o.but(strike: true),
      'code' ||
      'tt' ||
      'kbd' ||
      'samp' ||
      'pre' => o.but(mono: true, scale: o.scale * .9),
      'small' => o.but(scale: o.scale * .85),
      'big' => o.but(scale: o.scale * 1.15),
      'sup' || 'sub' => o.but(scale: o.scale * .75),
      'h1' ||
      'h2' ||
      'h3' ||
      'h4' ||
      'h5' ||
      'h6' => o.but(bold: true, scale: _headings[int.parse(e.tag[1]) - 1]),
      'a' when (e.attributes['href'] ?? '').isNotEmpty => o.but(
        link: _target(e.attributes['href']!),
      ),
      _ => o,
    };
    final weight = css['font-weight'];
    if (weight != null) {
      l = l.but(
        bold:
            weight == 'bold' ||
            weight == 'bolder' ||
            (int.tryParse(weight) ?? 400) >= 600,
      );
    }
    final slant = css['font-style'];
    if (slant != null) l = l.but(italic: slant != 'normal');
    final line = css['text-decoration'] ?? css['text-decoration-line'];
    if (line != null) {
      l = l.but(
        underline: line.contains('underline'),
        strike: line.contains('line-through'),
      );
    }
    final size = css['font-size'];
    // The size of the whole book is the reader's to say.
    if (size != null && e.tag != 'body' && e.tag != 'html') {
      final k = _size(size, o.scale);
      if (k != null) l = l.but(scale: k.clamp(.65, 2.2));
    }
    final family = css['font-family'];
    if (family != null) {
      final f = familyOf(family);
      l = l.but(
        family: f,
        mono: l.mono || f == 'monospace' || f.contains('courier'),
      );
    }
    return l;
  }

  String _target(String href) =>
      RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false).hasMatch(href)
      ? href
      : 'book:${Epub.resolve(path, href)}';

  static double? _size(String v, double outer) {
    const names = {
      'xx-small': .6, 'x-small': .75, 'small': .87, 'medium': 1.0, //
      'large': 1.2, 'x-large': 1.5, 'xx-large': 2.0,
    };
    if (names[v] case final k?) return k;
    if (v == 'smaller') return outer * .85;
    if (v == 'larger') return outer * 1.2;
    final m = RegExp(r'^([\d.]+)(em|rem|%|px|pt)?').firstMatch(v);
    final n = double.tryParse(m?[1] ?? '');
    if (n == null || n == 0) return null;
    return switch (m![2]) {
      'em' => n * outer,
      '%' => n / 100 * outer,
      'rem' => n,
      'pt' => n / 12,
      'px' => n / 16,
      _ => null,
    };
  }

  /// In ems of the reader's size.
  static double? _length(String? v, double scale) {
    if (v == null) return null;
    final m = RegExp(r'^(-?[\d.]+)(em|rem|ex|%|px|pt|cm|mm|in)?').firstMatch(v);
    final n = double.tryParse(m?[1] ?? '');
    if (n == null) return v == 'auto' ? 0 : null;
    return math.max(0, switch (m![2]) {
      'em' => n * scale,
      'ex' => n * scale / 2,
      'rem' => n,
      '%' => n * .3,
      'px' => n / 16,
      'pt' => n / 12,
      'cm' => n * 2.4,
      'mm' => n * .24,
      'in' => n * 6,
      _ => 0,
    });
  }

  static String _bullet(El li, Map<String, String> css) {
    final list = li.parent;
    final kind = css['list-style-type'] ?? css['list-style'] ?? '';
    if (kind.contains('none') || list == null) return '';
    if (list.tag != 'ol') return '•';
    final first = int.tryParse(list.attributes['start'] ?? '') ?? 1;
    final n =
        int.tryParse(li.attributes['value'] ?? '') ??
        first +
            list.elements
                .where((e) => e.tag == 'li')
                .toList()
                .indexWhere((e) => identical(e, li));
    return '$n.';
  }

  void _picture(El e, _Style s, Map<String, String> css) {
    final src = e.attributes['src'] ?? e.attributes['href'] ?? '';
    if (src.isEmpty || src.startsWith('data:')) return;
    final width = RegExp(r'^([\d.]+)%')
        .firstMatch(css['width'] ?? e.attributes['width'] ?? '');
    final p = Picture(
      Epub.resolve(path, src),
      e.attributes['alt'] ?? '',
      width: width == null
          ? null
          : (double.parse(width[1]!) / 100).clamp(.05, 1),
      link: s.look.link,
    );
    // A picture in the middle of a sentence stays there.
    final para = _open;
    if (para != null && para.text.trim().isNotEmpty || _hasTextBeside(e)) {
      final o = _paragraph(s);
      _settle(Spot(blocks.length - 1, o.text.length));
      o.pictures[o.text.length] = p;
      o.runs.add(Run(o.text.length, o.text.length + 1, s.look));
      o.text += '\ufffc';
      return;
    }
    _close(0);
    p
      ..left = s.left
      ..right = s.right;
    _place(p);
    _settle(Spot(blocks.length - 1, 0));
  }

  static bool _hasTextBeside(El e) {
    El? at = e.parent;
    while (at != null && !_blockTags.contains(at.tag) && at.tag != 'svg') {
      if (at.children.any((n) => n is Text && n.text.trim().isNotEmpty)) {
        return true;
      }
      at = at.parent;
    }
    return at != null &&
        at.tag != 'svg' &&
        at.children.any((n) => n is Text && n.text.trim().length > 1);
  }

  Para _paragraph(_Style s) {
    final open = _open;
    if (open != null) return open;
    final p = Para()
      ..align = s.align
      ..indent = s.indent
      ..left = s.left
      ..right = s.right
      ..heading = s.heading
      ..marker = _marker
      ..preformatted = s.pre;
    _marker = '';
    _place(p);
    return _open = p;
  }

  void _lineBreak(_Style s) {
    final p = _open;
    if (p == null || p.runs.isEmpty) return;
    p.text = '${p.preformatted ? p.text : p.text.trimRight()}\n';
    for (final r in p.runs) {
      r.end = math.min(r.end, p.text.length);
    }
    p.runs.last.end = p.text.length;
  }

  void _write(String raw, _Style s, {Text? node, bool raised = false}) {
    var from = 0;
    if (_open == null && !s.pre) {
      while (from < raw.length && _isSpace(raw.codeUnitAt(from))) {
        from++;
      }
      if (from == raw.length) return;
    }
    if (raw.isEmpty) return;
    final p = _paragraph(s);
    _settle(Spot(blocks.length - 1, p.text.length));
    final start = p.text.length;
    final out = StringBuffer();
    var last = p.text.isEmpty ? 0x0a : p.text.codeUnitAt(p.text.length - 1);
    Source? source;
    for (var i = from; i < raw.length; i++) {
      var c = raw.codeUnitAt(i);
      // A hyphen that only shows at the end of a line would never show here.
      if (c == 0xad) {
        source = null;
        continue;
      }
      if (_isSpace(c) && !s.pre) {
        if (_isSpace(last)) {
          source = null;
          continue;
        }
        c = 0x20;
      }
      if (node != null) {
        if (source == null) {
          p.sources.add(source = Source(start + out.length, node, i, 0));
        }
        source.length++;
      }
      out.writeCharCode(c);
      last = c;
    }
    var text = out.toString();
    if (s.upper) {
      final up = text.toUpperCase();
      if (up.length == text.length) text = up;
    }
    if (raised) {
      text = [for (final c in text.split('')) _raised[c] ?? c].join();
    }
    if (text.isEmpty) return;
    p.text += text;
    if (p.runs.isNotEmpty &&
        p.runs.last.end == start &&
        p.runs.last.look == s.look) {
      p.runs.last.end = p.text.length;
    } else {
      p.runs.add(Run(start, p.text.length, s.look));
    }
  }

  static bool _isSpace(int c) =>
      c == 0x20 || c == 0x0a || c == 0x0d || c == 0x09;
}
