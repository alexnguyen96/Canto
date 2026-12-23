/// A document as the reader needs it: small, and countable the way EPUB places
/// (CFIs) count.
library;

import 'dart:math' as math;

import 'package:html/dom.dart' as html;
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';

sealed class Node {
  El? parent;
}

class Text extends Node {
  Text(this.text);
  String text;
}

class El extends Node {
  El(this.tag, this.attributes);

  /// Lower case, without a prefix.
  final String tag;
  final Map<String, String> attributes;
  final List<Node> children = [];

  Set<String>? _classes;
  Set<String> get classes => _classes ??= {
    ...?attributes['class']?.split(RegExp(r'\s+')).where((c) => c.isNotEmpty),
  };
  String get id => attributes['id'] ?? '';

  Iterable<El> get elements => children.whereType<El>();

  void add(Node n) {
    // Text broken up by comments counts as one.
    if (n is Text && children.isNotEmpty && children.last is Text) {
      (children.last as Text).text += n.text;
      return;
    }
    n.parent = this;
    children.add(n);
  }

  El? find(bool Function(El) test) {
    if (test(this)) return this;
    for (final e in elements) {
      final found = e.find(test);
      if (found != null) return found;
    }
    return null;
  }

  El? named(String tag) => find((e) => e.tag == tag);

  Iterable<El> all(bool Function(El) test) sync* {
    if (test(this)) yield this;
    for (final e in elements) {
      yield* e.all(test);
    }
  }

  String get innerText {
    final out = StringBuffer();
    void walk(Node n) => switch (n) {
      Text() => out.write(n.text),
      El() => n.children.forEach(walk),
    };
    walk(this);
    return out.toString();
  }
}

/// Reads XHTML. Books are often careless with it, so what is not well formed is
/// read the way browsers read web pages.
El parseDocument(String source) {
  final text = source.replaceFirst('\ufeff', '').trimLeft();
  try {
    final doc = XmlDocument.parse(
      text,
      entityMapping: const XmlDefaultEntityMapping.html5(),
    );
    return _fromXml(doc.rootElement);
  } on XmlException {
    return _fromHtml(
      html
          .parse(text.replaceFirst(RegExp(r'^<\?xml[^>]*\?>'), ''))
          .documentElement!,
    );
  }
}

El _fromXml(XmlElement e) {
  final out = El(e.localName.toLowerCase(), {
    // The prefixed ones too: epub:type and xlink:href matter.
    for (final a in e.attributes) a.name.local: a.value,
  });
  for (final c in e.children) {
    if (c is XmlElement) {
      out.add(_fromXml(c));
    } else if (c is XmlText || c is XmlCDATA) {
      out.add(Text(c.value ?? ''));
    }
  }
  return out;
}

El _fromHtml(html.Element e) {
  final out = El((e.localName ?? '').split(':').last, {
    for (final a in e.attributes.entries) '${a.key}'.split(':').last: a.value,
  });
  for (final c in e.nodes) {
    if (c is html.Element) {
      out.add(_fromHtml(c));
    } else if (c is html.Text) {
      out.add(Text(c.data));
    }
  }
  return out;
}

/// A place in a document: a text and how far into it, or an element.
class Point {
  const Point(this.node, [this.offset = 0]);
  final Node node;
  final int offset;
}

/// The steps from the root to a node. Elements have even numbers and the text
/// between them odd ones.
String _steps(Node n) {
  final parent = n.parent;
  if (parent == null) return '';
  var elements = 0;
  for (final c in parent.children) {
    if (identical(c, n)) break;
    if (c is El) elements++;
  }
  return '${_steps(parent)}/${n is El ? elements * 2 + 2 : elements * 2 + 1}';
}

String _path(Point p) =>
    '${_steps(p.node)}${p.node is Text ? ':${p.offset}' : ''}';

/// The CFI of a place in the spine's [item], or of the text up to [end].
String makeCfi(int item, Point start, [Point? end]) {
  final base = '/6/${item * 2 + 2}!';
  final a = _path(start);
  if (end == null) return 'epubcfi($base$a)';
  final b = _path(end);
  final x = a.split('/'), y = b.split('/');
  var same = 0;
  // The last step is where they part, even when they share it.
  while (same < x.length - 1 && same < y.length - 1 && x[same] == y[same]) {
    same++;
  }
  String tail(List<String> s) => '/${s.skip(same).join('/')}';
  return 'epubcfi($base${x.take(same).join('/')},${tail(x)},${tail(y)})';
}

/// A CFI taken apart. The end is null when it is a single place.
class Cfi {
  const Cfi(this.item, this._start, this._end);
  final int item;
  final List<_Step> _start;
  final List<_Step>? _end;

  static Cfi? parse(String cfi) {
    final m = RegExp(r'^epubcfi\((.*)\)$').firstMatch(cfi.trim());
    if (m == null) return null;
    // Notes in brackets help find a place in a changed book. This one is as the
    // server has it, so they are not needed.
    final body = m[1]!
        .replaceAll(RegExp(r'\^.'), '')
        .replaceAll(RegExp(r'\[[^\]]*\]'), '');
    final parts = body.split(',');
    final split = parts[0].split('!');
    if (split.length < 2) {
      final only = _Step.all(split[0]);
      return only.length < 2
          ? null
          : Cfi(only[1].index ~/ 2 - 1, const [], null);
    }
    final spine = _Step.all(split.first);
    if (spine.length < 2) return null;
    final base = split.last;
    return Cfi(
      spine[1].index ~/ 2 - 1,
      _Step.all(base + (parts.length > 1 ? parts[1] : '')),
      parts.length > 2 ? _Step.all(base + parts[2]) : null,
    );
  }

  Point? start(El root) => _walk(root, _start);
  Point? end(El root) => _end == null ? null : _walk(root, _end);

  static Point? _walk(El root, List<_Step> steps) {
    Node at = root;
    for (final s in steps) {
      final e = at;
      if (e is! El) break;
      if (s.index.isEven) {
        final next = e.elements.skip(s.index ~/ 2 - 1).firstOrNull;
        if (s.index == 0 || next == null) return Point(at);
        at = next;
      } else {
        // The text after this many elements.
        final before = s.index ~/ 2;
        var seen = 0;
        Node? found;
        for (final c in e.children) {
          if (c is El) {
            if (seen == before) {
              // No text there; the element that follows is as close.
              found = c;
              break;
            }
            seen++;
          } else if (seen == before) {
            found = c;
            break;
          }
        }
        if (found == null) return Point(at);
        at = found;
      }
      if (at case Text(:final text)) {
        return Point(at, math.min(s.offset, text.length));
      }
    }
    return Point(at);
  }
}

class _Step {
  const _Step(this.index, this.offset);
  final int index;
  final int offset;

  static List<_Step> all(String s) => [
    for (final m in RegExp(r'/(\d+)(?::(\d+))?').allMatches(s))
      _Step(int.parse(m[1]!), int.parse(m[2] ?? '0')),
  ];
}
