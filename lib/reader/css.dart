import 'dom.dart';

/// The part of CSS that matters to a reader who picks their own font and size:
/// what is emphasised, how paragraphs are set and what stands apart.
class StyleSheet {
  const StyleSheet(
    this.rules, {
    this.imports = const [],
    this.fonts = const [],
  });

  factory StyleSheet.join(List<StyleSheet> sheets) => StyleSheet(
    [for (final s in sheets) ...s.rules],
    fonts: [for (final s in sheets) ...s.fonts],
  );

  factory StyleSheet.parse(String source, String path) {
    final css = source
        .replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '')
        .replaceAll(RegExp(r'<!--|-->'), '');
    final rules = <Rule>[];
    final fonts = <FontFace>[];
    final imports = [
      for (final m in RegExp(
        r'''@import\s+(?:url\()?\s*['"]?([^'")\s;]+)''',
      ).allMatches(css))
        m[1]!,
    ];
    void read(String css) {
      var i = 0;
      while (i < css.length) {
        final open = css.indexOf('{', i);
        if (open < 0) return;
        // Statements without a body, such as @import, end with a semicolon.
        final head = css.substring(i, open).split(';').last.trim();
        var depth = 1, end = open + 1;
        while (end < css.length && depth > 0) {
          final c = css.codeUnitAt(end++);
          if (c == 0x7b) depth++;
          if (c == 0x7d) depth--;
        }
        final body = css.substring(open + 1, depth == 0 ? end - 1 : end);
        i = end;
        if (head.startsWith('@')) {
          if (head.startsWith('@media') &&
              !head.contains('print') &&
              !head.contains('amzn-mobi')) {
            read(body);
          } else if (head.startsWith('@font-face')) {
            final f = FontFace.of(declarations(body), path);
            if (f != null) fonts.add(f);
          }
          continue;
        }
        final set = declarations(body);
        if (set.isEmpty) continue;
        for (final s in head.split(',')) {
          final selector = Selector.parse(s.trim());
          if (selector != null) rules.add(Rule(selector, set));
        }
      }
    }

    read(css);
    return StyleSheet(rules, imports: imports, fonts: fonts);
  }

  final List<Rule> rules;
  final List<String> imports;
  final List<FontFace> fonts;
}

Map<String, String> declarations(String body) {
  final out = <String, String>{};
  for (final d in body.split(';')) {
    final colon = d.indexOf(':');
    if (colon < 0) continue;
    final name = d.substring(0, colon).trim().toLowerCase();
    final value = d.substring(colon + 1).replaceAll('!important', '').trim();
    if (name == 'margin') {
      final v = value.split(RegExp(r'\s+'));
      out['margin-top'] = v[0];
      out['margin-right'] = v.length > 1 ? v[1] : v[0];
      out['margin-bottom'] = v.length > 2 ? v[2] : v[0];
      out['margin-left'] = v.length > 3 ? v[3] : out['margin-right']!;
    } else if (value.isNotEmpty) {
      out[name] = value;
    }
  }
  return out;
}

class FontFace {
  const FontFace(this.family, this.path);
  final String family;
  final String path;

  static FontFace? of(Map<String, String> d, String sheet) {
    final family = familyOf(d['font-family'] ?? '');
    final m = RegExp(
      r'''url\(\s*['"]?([^'")]+\.(?:ttf|otf))''',
      caseSensitive: false,
    ).firstMatch(d['src'] ?? '');
    return family.isEmpty || m == null ? null : FontFace(family, m[1]!);
  }
}

/// The first family of a list, without its quotes.
String familyOf(String value) => value
    .split(',')
    .first
    .replaceAll(RegExp('''['"]'''), '')
    .trim()
    .toLowerCase();

class Rule {
  const Rule(this.selector, this.set);
  final Selector selector;
  final Map<String, String> set;
}

/// Tags, classes, ids and what they stand in. Anything fancier matches nothing.
class Selector {
  const Selector(this._parts, this._direct, this.weight);

  /// From the outside in.
  final List<_Simple> _parts;

  /// Whether each part has to be the direct parent of the next.
  final List<bool> _direct;
  final int weight;

  static final _simple = RegExp(
    r'^(\*|[a-z][\w-]*(?:[|\\][\w:-]+)?)?((?:[.#][\w-]+)*)(:first-child)?$',
    caseSensitive: false,
  );

  static Selector? parse(String s) {
    if (s.isEmpty) return null;
    final parts = <_Simple>[], direct = <bool>[];
    var next = false, weight = 0;
    for (final word in s.replaceAll('>', ' > ').split(RegExp(r'\s+'))) {
      if (word.isEmpty) continue;
      if (word == '>') {
        if (parts.isEmpty) return null;
        next = true;
        continue;
      }
      final m = _simple.firstMatch(word);
      if (m == null) return null;
      final classes = <String>{};
      String? id;
      for (final x in RegExp(r'([.#])([\w-]+)').allMatches(m[2]!)) {
        x[1] == '.' ? classes.add(x[2]!) : id = x[2];
      }
      final tag = m[1] == '*' ? null : m[1]?.toLowerCase();
      if (parts.isNotEmpty) direct.add(next);
      next = false;
      parts.add(_Simple(tag, id, classes, m[3] != null));
      weight +=
          (id == null ? 0 : 10000) +
          (classes.length + (m[3] == null ? 0 : 1)) * 100 +
          (tag == null ? 0 : 1);
    }
    return parts.isEmpty ? null : Selector(parts, direct, weight);
  }

  bool matches(El e) => _parts.last.matches(e) && _outer(_parts.length - 2, e);

  bool _outer(int i, El below) {
    if (i < 0) return true;
    for (var p = below.parent; p != null; p = p.parent) {
      if (_parts[i].matches(p) && _outer(i - 1, p)) return true;
      if (_direct[i]) return false;
    }
    return false;
  }
}

class _Simple {
  const _Simple(this.tag, this.id, this.classes, this.first);
  final String? tag;
  final String? id;
  final Set<String> classes;
  final bool first;

  bool matches(El e) =>
      (tag == null || tag == e.tag) &&
      (id == null || id == e.id) &&
      (classes.isEmpty || e.classes.containsAll(classes)) &&
      (!first || identical(e.parent?.elements.first, e));
}

/// What the style sheets say about one element, the most specific last.
Map<String, String> styleOf(El e, List<StyleSheet> sheets) {
  final found = <(int, Map<String, String>)>[];
  for (final s in sheets) {
    for (final r in s.rules) {
      if (r.selector.matches(e)) found.add((r.selector.weight, r.set));
    }
  }
  // Keeps the order of equals, which sort() does not promise.
  final order = [for (var i = 0; i < found.length; i++) i]
    ..sort((a, b) {
      final c = found[a].$1 - found[b].$1;
      return c != 0 ? c : a - b;
    });
  final out = {for (final i in order) ...found[i].$2};
  final own = e.attributes['style'];
  if (own != null) out.addAll(declarations(own));
  return out;
}
