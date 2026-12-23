import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'css.dart';
import 'dom.dart';

/// A line of the table of contents.
class Heading {
  const Heading(this.title, this.path, this.depth);
  final String title;

  /// The file it is in, with `#` and the place in it.
  final String path;
  final int depth;
}

class SpineItem {
  const SpineItem(this.path, this.size, {this.linear = true});
  final String path;

  /// In bytes, which says well enough how long it is.
  final int size;
  final bool linear;
}

class EpubException implements Exception {
  const EpubException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// An EPUB file, taken apart as it is read.
class Epub {
  Epub._(this._files);

  factory Epub.open(Uint8List bytes) {
    final Archive zip;
    try {
      zip = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const EpubException('This file is damaged, or not a book.');
    }
    final book = Epub._({
      for (final f in zip)
        if (f.isFile) f.name: f,
    });
    final container = book.text('META-INF/container.xml');
    if (container == null) {
      throw const EpubException('This file is not an EPUB book.');
    }
    if (book.text('META-INF/rights.xml') != null ||
        (book.text('META-INF/encryption.xml') ?? '').contains('adept')) {
      throw const EpubException(
        'This book is locked to the store it came from, so it cannot be '
        'opened here.',
      );
    }
    final package = parseDocument(container)
        .named('rootfile')
        ?.attributes['full-path'];
    if (package == null) {
      throw const EpubException('This book does not say where it begins.');
    }
    book._readPackage(package);
    return book;
  }

  final Map<String, ArchiveFile> _files;
  Map<String, ArchiveFile>? _folded;

  String title = '';
  String author = '';
  String language = '';
  String description = '';
  String? cover;
  bool rightToLeft = false;
  final spine = <SpineItem>[];
  final headings = <Heading>[];
  final _types = <String, String>{};

  ArchiveFile? _find(String path) =>
      _files[path] ??
      // Some books get the case of their own files wrong.
      (_folded ??= {
        for (final e in _files.entries) e.key.toLowerCase(): e.value,
      })[path.toLowerCase()];

  Uint8List? bytes(String path) => _find(path)?.readBytes();

  String? pathEndingWith(String name) =>
      _files.keys.where((k) => k.split('/').last == name).firstOrNull;

  String? text(String path) {
    final b = bytes(path);
    if (b == null) return null;
    if (b.length > 1 && b[0] == 0xff && b[1] == 0xfe ||
        b.length > 1 && b[0] == 0xfe && b[1] == 0xff) {
      final little = b[0] == 0xff;
      return String.fromCharCodes([
        for (var i = 2; i + 1 < b.length; i += 2)
          little ? b[i] | b[i + 1] << 8 : b[i] << 8 | b[i + 1],
      ]);
    }
    return utf8.decode(b, allowMalformed: true);
  }

  String type(String path) => _types[path] ?? '';

  /// Where [href] in the file [from] leads.
  static String resolve(String from, String href) {
    final hash = href.indexOf('#');
    final file = hash < 0 ? href : href.substring(0, hash);
    final tail = hash < 0 ? '' : href.substring(hash);
    if (file.isEmpty) return '$from$tail';
    final parts = file.startsWith('/')
        ? <String>[]
        : ([...from.split('/')]..removeLast());
    String plain;
    try {
      plain = Uri.decodeFull(file);
    } on ArgumentError {
      plain = file;
    }
    for (final p in plain.split('/')) {
      if (p == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else if (p != '.' && p.isNotEmpty) {
        parts.add(p);
      }
    }
    return '${parts.join('/')}$tail';
  }

  void _readPackage(String path) {
    final source = text(path);
    if (source == null) {
      throw const EpubException('This book is missing its own contents.');
    }
    final package = parseDocument(source);
    final meta = package.named('metadata');
    String first(String tag) =>
        meta?.named(tag)?.innerText.trim().replaceAll(RegExp(r'\s+'), ' ') ??
        '';
    title = first('title');
    author = [
      for (final e in meta?.all((e) => e.tag == 'creator') ?? const <El>[])
        e.innerText.trim(),
    ].join(', ');
    language = first('language');
    description = meta?.named('description')?.innerText.trim() ?? '';

    final items = <String, El>{};
    String? nav;
    for (final e in package.all((e) => e.tag == 'item')) {
      final href = e.attributes['href'];
      if (href == null) continue;
      items[e.id] = e;
      final full = resolve(path, href);
      _types[full] = e.attributes['media-type'] ?? '';
      final properties = e.attributes['properties']?.split(' ') ?? const [];
      if (properties.contains('nav')) nav = full;
      if (properties.contains('cover-image')) cover = full;
    }
    if (cover == null) {
      final id = meta
          ?.all((e) => e.tag == 'meta' && e.attributes['name'] == 'cover')
          .firstOrNull
          ?.attributes['content'];
      final item = items[id];
      if (item != null) cover = resolve(path, item.attributes['href']!);
    }
    final order = package.named('spine');
    rightToLeft = order?.attributes['page-progression-direction'] == 'rtl';
    for (final ref in order?.elements ?? const <El>[]) {
      final item = items[ref.attributes['idref']];
      // Kept even when the file is missing: places count them.
      final full = item == null
          ? ''
          : resolve(path, item.attributes['href'] ?? '');
      spine.add(
        SpineItem(
          full,
          _find(full)?.size ?? 0,
          linear: ref.attributes['linear'] != 'no',
        ),
      );
    }
    if (spine.every((s) => s.size == 0)) {
      throw const EpubException('This book has no pages.');
    }
    if (nav != null) _readNav(nav);
    if (headings.isEmpty) {
      final ncx =
          items[order?.attributes['toc']] ??
          items.values
              .where(
                (e) => e.attributes['media-type'] == 'application/x-dtbncx+xml',
              )
              .firstOrNull;
      if (ncx != null) _readNcx(resolve(path, ncx.attributes['href']!));
    }
  }

  void _readNav(String path) {
    final source = text(path);
    if (source == null) return;
    final doc = parseDocument(source);
    final navs = doc.all((e) => e.tag == 'nav').toList();
    final toc =
        navs.where((n) => n.attributes['type'] == 'toc').firstOrNull ??
        navs.firstOrNull;
    void walk(El list, int depth) {
      for (final li in list.elements.where((e) => e.tag == 'li')) {
        final label = li.elements
            .where((e) => e.tag == 'a' || e.tag == 'span')
            .firstOrNull;
        final href = label?.attributes['href'];
        if (label != null) {
          _heading(
            label.innerText,
            href == null ? '' : resolve(path, href),
            depth,
          );
        }
        for (final inner in li.elements.where((e) => e.tag == 'ol')) {
          walk(inner, depth + 1);
        }
      }
    }

    final list = toc?.named('ol');
    if (list != null) walk(list, 0);
  }

  void _readNcx(String path) {
    final source = text(path);
    if (source == null) return;
    void walk(El at, int depth) {
      for (final p in at.elements.where((e) => e.tag == 'navpoint')) {
        final src = p.elements
            .where((e) => e.tag == 'content')
            .firstOrNull
            ?.attributes['src'];
        final label = p.elements
            .where((e) => e.tag == 'navlabel')
            .firstOrNull
            ?.innerText;
        if (src != null) _heading(label ?? '', resolve(path, src), depth);
        walk(p, depth + 1);
      }
    }

    final map = parseDocument(source).named('navmap');
    if (map != null) walk(map, 0);
  }

  void _heading(String title, String path, int depth) {
    final t = title.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isNotEmpty) headings.add(Heading(t, path, depth));
  }

  int itemOf(String path) {
    final file = path.split('#').first;
    return spine.indexWhere((s) => s.path == file);
  }

  int get length => spine.fold(0, (n, s) => n + s.size);

  /// How much of the book comes before a place in it, from 0 to 1.
  double fraction(int item, double within) {
    final all = length;
    if (all == 0) return 0;
    var before = 0;
    for (var i = 0; i < item; i++) {
      before += spine[i].size;
    }
    return ((before + spine[item].size * within) / all).clamp(0, 1);
  }

  /// The item a fraction of the book falls in, and how far into it.
  (int, double) at(double fraction) {
    var left = fraction.clamp(0, 1) * length;
    for (var i = 0; i < spine.length; i++) {
      final size = spine[i].size;
      if (size > 0 && left <= size) return (i, left / size);
      left -= size;
    }
    final last = spine.lastIndexWhere((s) => s.size > 0);
    return (last < 0 ? 0 : last, 1);
  }

  final _sheets = <String, StyleSheet>{};

  /// A page of the book with the styles it asks for.
  (El, List<StyleSheet>) document(int item) {
    final path = spine[item].path;
    final root = parseDocument(text(path) ?? '<html><body/></html>');
    final sheets = <StyleSheet>[];
    for (final e in root.named('head')?.elements ?? const <El>[]) {
      if (e.tag == 'style') {
        sheets.add(StyleSheet.parse(e.innerText, path));
      } else if (e.tag == 'link' &&
          (e.attributes['rel'] ?? '').contains('stylesheet') &&
          e.attributes['href'] != null) {
        sheets.add(_sheet(resolve(path, e.attributes['href']!)));
      }
    }
    return (root, sheets);
  }

  StyleSheet _sheet(String path) => _sheets.putIfAbsent(path, () {
    _sheets[path] = StyleSheet.parse('', path);
    final source = text(path) ?? '';
    final own = StyleSheet.parse(source, path);
    return StyleSheet.join([
      for (final i in own.imports) _sheet(resolve(path, i)),
      own,
    ]);
  });
}
