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
  quotes('Highlights'),
  pick('Pick for Me'),
  want('Want to Read'),
  added('Recently Added'),
  series('Recent Series'),
  discover('Discover Something New'),
  again('Read Again'),
  hearAgain('Listen Again'),
  authors('New Authors'),
  mySeries('Your Series'),
  myAuthors('Your Authors');

  const Section(this.label);
  final String label;

  static const forReading = [
    reading, listening, next, want, added, series, discover, //
    again, hearAgain, authors,
  ];

  /// What BookOrbit has on its home page, in the order of a shelf: what is
  /// open, what comes next, and then what else there is.
  static const forBooks = [
    reading, next, quotes, added, discover, want, pick, //
    mySeries, myAuthors, again,
  ];
  static const forAudio = [
    listening, next, added, discover, want, pick, //
    mySeries, myAuthors, series, hearAgain, authors,
  ];

  /// The facet its bundles are made by, for a row of bundles.
  Facet? get by => switch (this) {
    series || mySeries => Facet.series,
    authors || myAuthors => Facet.authors,
    _ => null,
  };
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

/// A book to begin, and what speaks for it.
typedef Suggestion = ({Book book, String why});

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
      case Section.pick:
        return [for (final p in picks(lens)) p.book];
      case Section.quotes ||
          Section.series ||
          Section.authors ||
          Section.mySeries ||
          Section.myAuthors:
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

  /// The same all day, and another one tomorrow.
  static math.Random get _today =>
      math.Random(DateTime.now().difference(DateTime(2020)).inDays);

  /// Quotes to come back to, others every day.
  List<(Book, Mark)> quotes(Lens lens) => _once(Section.quotes, lens, () {
    final all = [
      for (final b in lib.highlighted)
        if (lens.holds(b))
          for (final m in lib.marks(b.id))
            if (m.isHighlight && m.text.trim().isNotEmpty) (b, m),
    ]..shuffle(_today);
    return all.take(12).toList();
  });

  /// A few books to begin, each for a reason of its own.
  List<Suggestion> picks(Lens lens) => _once('picks', lens, () {
    final day = _today, out = <Suggestion>[];
    final fresh = all(lens).where(_isNew).toList()
      ..sort((a, b) => a.added.compareTo(b.added));
    void add(Iterable<Book> from, String Function(Book) why) {
      final left = [
        for (final b in from)
          if (!out.any((p) => p.book.id == b.id)) b,
      ];
      if (left.isEmpty) return;
      final b = left[day.nextInt(left.length)];
      out.add((book: b, why: why(b)));
    }

    add(_next(lens).take(3), (b) => 'Next in ${b.series}');
    add(lib.wanted.where(lens.holds), (_) => 'You want to read it');
    add(
      fresh.where((b) => (lib.opinion(b.id)?.rating ?? 0) >= 4),
      (_) => 'You rated it highly',
    );
    add(
      fresh.where(
        (b) => lens.audio == true
            ? b.duration > 0 && b.duration < 6 * 3600
            : b.pages > 0 && b.pages <= 250,
      ),
      (b) => lens.audio == true
          ? 'Short, ${span(b.duration)}'
          : 'Short, ${b.pages} pages',
    );
    // Servers that do not say when a book came leave the date at its start.
    final dated = fresh.where((b) => b.added.year > 2005).toList();
    // Nothing waits the longest where all came on the same day.
    if (dated.isNotEmpty && dated.last.added.isAfter(dated.first.added)) {
      add(dated.take(5), (b) => 'Waiting since ${b.added.year}');
    }
    return out;
  });

  List<Book> _discover(Lens lens) {
    final out =
        all(lens).where((b) => lib.status(b) == ReadStatus.unread).toList()
          ..sort((a, b) => a.id.compareTo(b.id))
          ..shuffle(_today);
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

  /// The bundles of a row that is made of them.
  List<Bundle> row(Section s, Lens lens) =>
      s == Section.mySeries || s == Section.myAuthors
      ? _yours(s, lens)
      : _fresh(s, lens);

  /// The series and authors someone began and has not read all of, the last
  /// touched first.
  List<Bundle> _yours(Section s, Lens lens) => _once(s, lens, () {
    final out = <(Bundle, DateTime)>[];
    for (final g in bundles(s.by!, lens)) {
      DateTime? last;
      var left = false;
      for (final b in g.books) {
        final now = lib.status(b);
        if (_isNew(b) || now.open) left = true;
        if (!now.open && now != ReadStatus.read) continue;
        final at = lib.touched(b);
        if (last == null || at.isAfter(last)) last = at;
      }
      if (last != null && left && g.books.length > 1) out.add((g, last));
    }
    out.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final (g, _) in out.take(20)) g];
  });

  /// The ones that got something new first.
  List<Bundle> _fresh(Section s, Lens lens) => _once(s, lens, () {
    final by = s.by!;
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
