import 'dart:math' as math;

import '../core/models.dart';
import '../core/text.dart';
import 'library.dart';

/// The rows that the home pages of BookOrbit and Audiobookshelf have. They are
/// worked out here from what is known of all books, so that they are there
/// without a connection and hold the books of every server.
enum Section {
  reading('Continue Reading'),
  listening('Continue Listening'),
  next('Up Next in Series'),
  want('Want to Read'),
  added('Recently Added'),
  series('Recent Series'),
  discover('Discover'),
  again('Read Again'),
  hearAgain('Listen Again'),
  authors('New Authors');

  const Section(this.label);
  final String label;

  static const forReading = [
    reading, listening, next, want, added, series, discover, //
    again, hearAgain, authors,
  ];
  static const forAudio = [
    listening, next, want, added, series, discover, hearAgain, authors, //
  ];
}

/// What books can be put together by.
enum Facet {
  series('Series'),
  authors('Authors'),
  narrators('Narrators'),
  genres('Genres'),
  tags('Tags');

  const Facet(this.label);
  final String label;

  Iterable<String> of(Book b) => switch (this) {
    series => [if (b.series.isNotEmpty) b.series],
    authors => b.authors,
    narrators => b.narrators,
    genres => b.genres,
    tags => b.tags,
  };
}

/// Several books under one name: a series, an author, a genre.
typedef Bundle = ({String name, List<Book> books});

/// Which part of all books a page shows.
class Lens {
  const Lens({this.audio, this.origin = ''});

  /// Only what can be heard, or only what can be read; null for both.
  final bool? audio;

  /// A server, or one of its libraries as `server/library`; empty for all.
  final String origin;

  bool holds(Book b) =>
      switch (audio) {
        null => true,
        true => b.audio,
        false => b.readable,
      } &&
      (origin.isEmpty ||
          origin == b.account ||
          origin == '${b.account}/${b.library}');

  List<Book> of(Library lib) => [
    for (final b in lib.books)
      if (holds(b)) b,
  ];

  @override
  bool operator ==(Object other) =>
      other is Lens && other.audio == audio && other.origin == origin;
  @override
  int get hashCode => Object.hash(audio, origin);
}

/// Works the rows out once for every change to the library.
class Sections {
  Sections(this.lib);
  final Library lib;

  var _version = -1;
  final _known = <(Object, Lens), Object>{};

  T _once<T extends Object>(Object what, Lens lens, T Function() make) {
    if (_version != lib.version) {
      _version = lib.version;
      _known.clear();
    }
    return (_known[(what, lens)] ??= make()) as T;
  }

  List<Book> all(Lens lens) => _once('all', lens, () => lens.of(lib));

  /// The books of a row that is made of books.
  List<Book> books(Section s, Lens lens) =>
      _once(s, lens, () => _books(s, lens));

  /// Whether someone listens to a book rather than reads it.
  bool _heard(Book b) {
    if (!b.audio || !b.readable) return b.audio;
    final p = lib.place(b.id);
    return p != null && p.heard > p.read;
  }

  bool _isNew(Book b) {
    final s = lib.status(b);
    return s == ReadStatus.unread || s == ReadStatus.want;
  }

  List<Book> _books(Section s, Lens lens) {
    switch (s) {
      case Section.reading:
        return [
          for (final b in lib.current)
            if (lens.holds(b) && !_heard(b)) b,
        ];
      case Section.listening:
        return [
          for (final b in lib.current)
            if (lens.holds(b) && (lens.audio == true || _heard(b))) b,
        ];
      case Section.want:
        return lib.wanted.where(lens.holds).toList();
      case Section.added:
        final out = all(lens).where(_isNew).toList()
          ..sort((a, b) => b.added.compareTo(a.added));
        return out.take(30).toList();
      case Section.again || Section.hearAgain:
        return [
          for (final b in lib.finished)
            if (lens.holds(b) &&
                (lens.audio == true || _heard(b)) == (s == Section.hearAgain))
              b,
        ].take(30).toList();
      case Section.next:
        return _next(lens);
      case Section.discover:
        return _discover(lens);
      case Section.series || Section.authors:
        return const [];
    }
  }

  /// The first book not begun of every series that someone finished a book of
  /// and is not in the middle of, the last read first.
  List<Book> _next(Lens lens) {
    final out = <(Book, DateTime)>[];
    for (final g in bundles(Facet.series, lens)) {
      DateTime? last;
      Book? next;
      var busy = false;
      for (final b in g.books) {
        final s = lib.status(b);
        if (s.open || s == ReadStatus.onHold) busy = true;
        if (s == ReadStatus.read) {
          final at = lib.finishedAt(b);
          if (last == null || at.isAfter(last)) last = at;
          next = null;
        } else if (s == ReadStatus.unread || s == ReadStatus.want) {
          next ??= b;
        }
      }
      if (last != null && next != null && !busy) out.add((next, last));
    }
    out.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final (b, _) in out) b];
  }

  /// Others every day, and the same ones all day.
  List<Book> _discover(Lens lens) {
    final days = DateTime.now().difference(DateTime(2020)).inDays;
    final out =
        all(lens).where((b) => lib.status(b) == ReadStatus.unread).toList()
          ..sort((a, b) => a.id.compareTo(b.id))
          ..shuffle(math.Random(days));
    return out.take(20).toList();
  }

  /// Everything under its names, in the order of the alphabet.
  List<Bundle> bundles(Facet by, Lens lens) => _once(by, lens, () {
    final groups = <String, List<Book>>{};
    for (final b in all(lens)) {
      for (final name in by.of(b)) {
        (groups[name] ??= []).add(b);
      }
    }
    final keys = {for (final n in groups.keys) n: sortTitle(n)};
    final names = groups.keys.toList()
      ..sort((a, b) => keys[a]!.compareTo(keys[b]!));
    return [
      for (final n in names)
        (name: n, books: by == Facet.series ? inOrder(groups[n]!) : groups[n]!),
    ];
  });

  /// The same, with the ones that got something new first.
  List<Bundle> fresh(Section s, Lens lens) => _once(s, lens, () {
    final by = s == Section.series ? Facet.series : Facet.authors;
    DateTime when(Bundle g) => g.books
        .map((b) => b.added)
        // An author is new since their first book, a series since its last.
        .reduce((a, b) => a.isAfter(b) == (s == Section.series) ? a : b);
    final all = [
      for (final g in bundles(by, lens))
        if (s != Section.series || g.books.length > 1) (g, when(g)),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final (g, _) in all.take(20)) g];
  });

  /// The books of a series by their numbers.
  static List<Book> inOrder(List<Book> books) => books
    ..sort((a, b) {
      final n = (double.tryParse(a.seriesIndex) ?? 1e9).compareTo(
        double.tryParse(b.seriesIndex) ?? 1e9,
      );
      return n != 0 ? n : a.title.compareTo(b.title);
    });
}
