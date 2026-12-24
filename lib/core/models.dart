import 'dart:math' as math;

typedef Json = Map<String, dynamic>;

enum ServerKind { audiobookshelf, bookorbit, device }

/// A server someone signed in to, or this device's own shelf of opened files.
class Account {
  const Account({
    required this.id,
    required this.kind,
    this.url = '',
    this.user = '',
    this.hidden = const {},
  });

  factory Account.fromJson(Json j) => Account(
    id: j['id'] as String,
    kind: ServerKind.values.byName(j['kind'] as String),
    url: j['url'] as String? ?? '',
    user: j['user'] as String? ?? '',
    hidden: {...?(j['hidden'] as List?)?.cast<String>()},
  );

  static const device = Account(id: 'device', kind: ServerKind.device);

  final String id;
  final ServerKind kind;
  final String url;
  final String user;

  /// Libraries of the server that are not shown here.
  final Set<String> hidden;

  String get serverName => switch (kind) {
    ServerKind.audiobookshelf => 'Audiobookshelf',
    ServerKind.bookorbit => 'BookOrbit',
    ServerKind.device => 'This Device',
  };

  Account copyWith({Set<String>? hidden, String? user}) => Account(
    id: id,
    kind: kind,
    url: url,
    user: user ?? this.user,
    hidden: hidden ?? this.hidden,
  );

  Json toJson() => {
    'id': id,
    'kind': kind.name,
    'url': url,
    'user': user,
    'hidden': hidden.toList(),
  };
}

class ServerLibrary {
  const ServerLibrary(this.id, this.name, {this.podcasts = false});
  factory ServerLibrary.fromJson(Json j) => ServerLibrary(
    j['id'] as String,
    j['name'] as String,
    podcasts: j['podcasts'] as bool? ?? false,
  );
  final String id;
  final String name;
  final bool podcasts;

  Json toJson() => {'id': id, 'name': name, if (podcasts) 'podcasts': true};
}

/// A title in the library: an e-book, an audiobook, or both in one.
class Book {
  const Book({
    required this.account,
    required this.remote,
    required this.title,
    this.library = '',
    this.subtitle = '',
    this.author = '',
    this.narrator = '',
    this.series = '',
    this.seriesIndex = '',
    this.description = '',
    this.genres = const [],
    this.tags = const [],
    this.publisher = '',
    this.year = 0,
    this.pages = 0,
    this.language = '',
    this.format,
    this.file,
    this.audio = false,
    this.duration = 0,
    this.size = 0,
    this.cover,
    required this.added,
  });

  factory Book.fromJson(Json j) => Book(
    account: j['a'] as String,
    remote: j['r'] as String,
    title: j['t'] as String,
    library: j['l'] as String? ?? '',
    subtitle: j['st'] as String? ?? '',
    author: j['au'] as String? ?? '',
    narrator: j['n'] as String? ?? '',
    series: j['s'] as String? ?? '',
    seriesIndex: j['si'] as String? ?? '',
    description: j['d'] as String? ?? '',
    genres: (j['g'] as List?)?.cast<String>() ?? const [],
    tags: (j['tg'] as List?)?.cast<String>() ?? const [],
    publisher: j['p'] as String? ?? '',
    year: j['y'] as int? ?? 0,
    pages: j['pg'] as int? ?? 0,
    language: j['la'] as String? ?? '',
    format: j['f'] as String?,
    file: j['fi'] as String?,
    audio: j['x'] as bool? ?? false,
    duration: (j['du'] as num?)?.toDouble() ?? 0,
    size: j['sz'] as int? ?? 0,
    cover: j['c'] as String?,
    added: DateTime.fromMillisecondsSinceEpoch(j['ad'] as int? ?? 0),
  );

  final String account;

  /// The server's own name for it.
  final String remote;
  final String library;
  final String title;
  final String subtitle;
  final String author;
  final String narrator;
  final String series;
  final String seriesIndex;
  final String description;
  final List<String> genres;
  final List<String> tags;
  final String publisher;
  final int year;
  final int pages;
  final String language;

  /// `epub`, `pdf`, `cbz` and so on, when there is something to read.
  final String? format;

  /// The server's name for the file to read.
  final String? file;
  final bool audio;

  /// Of the audio, in seconds.
  final double duration;
  final int size;

  /// Changes with the cover; null when there is none.
  final String? cover;
  final DateTime added;

  String get id => '$account:$remote';
  bool get readable => format != null;

  /// Books by several people name them all in one line.
  List<String> get authors => _names(author);
  List<String> get narrators => _names(narrator);
  static List<String> _names(String s) => [
    for (final n in s.split(', '))
      if (n.trim().isNotEmpty) n.trim(),
  ];

  /// What this app can open. Kindle files and RAR comics it cannot.
  bool get opens => const {'epub', 'kepub', 'pdf', 'cbz'}.contains(format);

  String get kindLabel => switch (format) {
    _ when audio && readable => 'Book and Audiobook',
    _ when audio => 'Audiobook',
    'pdf' => 'PDF',
    'cbz' || 'cbr' || 'cb7' => 'Comic',
    _ => 'Book',
  };

  Json toJson() => {
    'a': account,
    'r': remote,
    't': title,
    if (library.isNotEmpty) 'l': library,
    if (subtitle.isNotEmpty) 'st': subtitle,
    if (author.isNotEmpty) 'au': author,
    if (narrator.isNotEmpty) 'n': narrator,
    if (series.isNotEmpty) 's': series,
    if (seriesIndex.isNotEmpty) 'si': seriesIndex,
    if (description.isNotEmpty) 'd': description,
    if (genres.isNotEmpty) 'g': genres,
    if (tags.isNotEmpty) 'tg': tags,
    if (publisher.isNotEmpty) 'p': publisher,
    if (year > 0) 'y': year,
    if (pages > 0) 'pg': pages,
    if (language.isNotEmpty) 'la': language,
    'f': ?format,
    'fi': ?file,
    if (audio) 'x': true,
    if (duration > 0) 'du': duration,
    if (size > 0) 'sz': size,
    'c': ?cover,
    'ad': added.millisecondsSinceEpoch,
  };
}

/// Where someone is in a book. Reading and listening are kept apart.
class Place {
  const Place({
    this.seconds = 0,
    this.heard = 0,
    this.read = 0,
    this.cfi,
    this.page,
    this.finished = false,
    this.finishedAt,
    required this.updated,
  });

  factory Place.fromJson(Json j) => Place(
    seconds: (j['s'] as num?)?.toDouble() ?? 0,
    heard: (j['h'] as num?)?.toDouble() ?? 0,
    read: (j['r'] as num?)?.toDouble() ?? 0,
    cfi: j['c'] as String?,
    page: j['p'] as int?,
    finished: j['f'] as bool? ?? false,
    finishedAt: _date(j['fa']),
    updated: _date(j['u']) ?? DateTime.fromMillisecondsSinceEpoch(0),
  );

  static DateTime? _date(Object? v) =>
      v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;

  final double seconds;

  /// How much of the audio, and of the text, from 0 to 1.
  final double heard;
  final double read;

  /// The page's place in an EPUB.
  final String? cfi;

  /// The page of a PDF or comic, from 1.
  final int? page;
  final bool finished;
  final DateTime? finishedAt;
  final DateTime updated;

  double get fraction => finished ? 1 : math.max(heard, read).clamp(0, 1);
  bool get started => fraction > 0;

  Place copyWith({
    double? seconds,
    double? heard,
    double? read,
    String? cfi,
    int? page,
    bool? finished,
    DateTime? finishedAt,
    DateTime? updated,
  }) => Place(
    seconds: seconds ?? this.seconds,
    heard: heard ?? this.heard,
    read: read ?? this.read,
    cfi: cfi ?? this.cfi,
    page: page ?? this.page,
    finished: finished ?? this.finished,
    finishedAt: finished == false ? null : finishedAt ?? this.finishedAt,
    updated: updated ?? DateTime.now(),
  );

  Json toJson() => {
    if (seconds > 0) 's': seconds,
    if (heard > 0) 'h': heard,
    if (read > 0) 'r': read,
    'c': ?cfi,
    'p': ?page,
    if (finished) 'f': true,
    if (finishedAt != null) 'fa': finishedAt!.millisecondsSinceEpoch,
    'u': updated.millisecondsSinceEpoch,
  };
}

/// How far someone is with a book in their own words, which can differ from
/// how far they got: a book can wait half read.
enum ReadStatus {
  unread('Not Started', 'unread'),
  want('Want to Read', 'want_to_read'),
  reading('Reading', 'reading'),
  onHold('On Hold', 'on_hold'),
  rereading('Reading Again', 'rereading'),
  read('Finished', 'read'),
  skimmed('Skimmed', 'skimmed'),
  abandoned('Did Not Finish', 'abandoned');

  const ReadStatus(this.label, this.key);
  final String label;

  /// BookOrbit's word for it.
  final String key;

  static ReadStatus? of(Object? key) =>
      values.where((s) => s.key == key).firstOrNull;

  /// Put aside, although it was started.
  bool get aside => this == onHold || this == skimmed || this == abandoned;
  bool get open => this == reading || this == rereading;
}

/// What someone says about a book.
class Opinion {
  const Opinion({
    this.status,
    this.rating = 0,
    this.note = '',
    this.begun,
    required this.updated,
  });

  factory Opinion.fromJson(Json j) => Opinion(
    status: ReadStatus.of(j['s']),
    rating: (j['r'] as num?)?.toDouble() ?? 0,
    note: j['n'] as String? ?? '',
    begun: Place._date(j['b']),
    updated: Place._date(j['u']) ?? DateTime.fromMillisecondsSinceEpoch(0),
  );

  final ReadStatus? status;

  /// Up to five stars, in halves; 0 when there is none.
  final double rating;
  final String note;
  final DateTime? begun;

  /// When the status was set.
  final DateTime updated;

  bool get isEmpty => status == null && rating == 0 && note.isEmpty;

  Opinion copyWith({double? rating, String? note}) => Opinion(
    status: status,
    rating: rating ?? this.rating,
    note: note ?? this.note,
    begun: begun,
    updated: updated,
  );

  Opinion withStatus(ReadStatus? status, {DateTime? begun}) => Opinion(
    status: status,
    rating: rating,
    note: note,
    begun: begun ?? this.begun,
    updated: DateTime.now(),
  );

  Json toJson() => {
    's': ?status?.key,
    if (rating > 0) 'r': rating,
    if (note.isNotEmpty) 'n': note,
    'b': ?begun?.millisecondsSinceEpoch,
    'u': updated.millisecondsSinceEpoch,
  };
}

class Chapter {
  const Chapter(this.title, this.start, this.end);
  factory Chapter.fromJson(List j) => Chapter(
    j[0] as String,
    (j[1] as num).toDouble(),
    (j[2] as num).toDouble(),
  );
  final String title;
  final double start;
  final double end;
  double get length => end - start;
  List<Object> toJson() => [title, start, end];
}

/// One audio file of an audiobook or episode.
class Track {
  const Track({
    required this.url,
    required this.duration,
    this.start = 0,
    this.id = '',
    this.mime = '',
  });
  factory Track.fromJson(Json j) => Track(
    url: j['url'] as String,
    duration: (j['duration'] as num).toDouble(),
    start: (j['start'] as num).toDouble(),
    id: j['id'] as String? ?? '',
    mime: j['mime'] as String? ?? '',
  );

  final String url;
  final double duration;

  /// Where it starts in the whole, in seconds.
  final double start;
  final String id;
  final String mime;

  Track withUrl(String url) =>
      Track(url: url, duration: duration, start: start, id: id, mime: mime);

  Json toJson() => {
    'url': url,
    'duration': duration,
    'start': start,
    'id': id,
    'mime': mime,
  };
}

/// Everything needed to play a book.
class Recording {
  const Recording({
    required this.tracks,
    required this.chapters,
    required this.duration,
    this.revision = '',
  });
  factory Recording.fromJson(Json j) => Recording(
    tracks: [for (final t in j['tracks'] as List) Track.fromJson(t as Json)],
    chapters: [
      for (final c in j['chapters'] as List) Chapter.fromJson(c as List),
    ],
    duration: (j['duration'] as num).toDouble(),
    revision: j['revision'] as String? ?? '',
  );

  final List<Track> tracks;
  final List<Chapter> chapters;
  final double duration;

  /// The server's mark for this exact set of files.
  final String revision;

  Json toJson() => {
    'tracks': [for (final t in tracks) t.toJson()],
    'chapters': [for (final c in chapters) c.toJson()],
    'duration': duration,
    'revision': revision,
  };
}

/// A bookmark or a highlight.
class Mark {
  const Mark({
    required this.id,
    required this.book,
    this.seconds,
    this.cfi,
    this.page,
    this.text = '',
    this.note = '',
    this.color,
    this.chapter = '',
    this.fraction = 0,
    required this.created,
    this.remote,
  });

  factory Mark.fromJson(Json j) => Mark(
    id: j['id'] as String,
    book: j['b'] as String,
    seconds: (j['s'] as num?)?.toDouble(),
    cfi: j['c'] as String?,
    page: j['p'] as int?,
    text: j['t'] as String? ?? '',
    note: j['n'] as String? ?? '',
    color: j['co'] as String?,
    chapter: j['ch'] as String? ?? '',
    fraction: (j['f'] as num?)?.toDouble() ?? 0,
    created: DateTime.fromMillisecondsSinceEpoch(j['cr'] as int),
    remote: j['r'] as String?,
  );

  final String id;
  final String book;
  final double? seconds;
  final String? cfi;
  final int? page;
  final String text;
  final String note;

  /// Set for highlights; bookmarks have none.
  final String? color;
  final String chapter;
  final double fraction;
  final DateTime created;

  /// The server's name for it, once it is there.
  final String? remote;

  bool get isHighlight => color != null;
  bool get isAudio => seconds != null;

  Mark copyWith({String? note, String? color, String? remote, String? text}) =>
      Mark(
        id: id,
        book: book,
        seconds: seconds,
        cfi: cfi,
        page: page,
        text: text ?? this.text,
        note: note ?? this.note,
        color: color ?? this.color,
        chapter: chapter,
        fraction: fraction,
        created: created,
        remote: remote ?? this.remote,
      );

  Json toJson() => {
    'id': id,
    'b': book,
    's': ?seconds,
    'c': ?cfi,
    'p': ?page,
    if (text.isNotEmpty) 't': text,
    if (note.isNotEmpty) 'n': note,
    'co': ?color,
    if (chapter.isNotEmpty) 'ch': chapter,
    if (fraction > 0) 'f': fraction,
    'cr': created.millisecondsSinceEpoch,
    'r': ?remote,
  };
}

/// Collections are for everyone on the server and playlists for one person;
/// smart scopes are BookOrbit's, and fill themselves by their rules.
enum ShelfKind { collection, playlist, smart }

/// A shelf the user made, here or on a server.
class Shelf {
  const Shelf({
    required this.id,
    required this.name,
    required this.books,
    this.account,
    this.remote,
    this.kind = ShelfKind.collection,
  });
  factory Shelf.fromJson(Json j) => Shelf(
    id: j['id'] as String,
    name: j['name'] as String,
    books: (j['books'] as List).cast<String>(),
    account: j['account'] as String?,
    remote: j['remote'] as String?,
    kind: ShelfKind.values.byName(j['kind'] as String? ?? 'collection'),
  );

  final String id;
  final String name;
  final List<String> books;
  final ShelfKind kind;

  /// Whether books can be put on it by hand.
  bool get takes => kind != ShelfKind.smart;

  /// Null for a collection that only exists on this device.
  final String? account;
  final String? remote;

  Shelf copyWith({List<String>? books, String? name}) => Shelf(
    id: id,
    name: name ?? this.name,
    books: books ?? this.books,
    account: account,
    remote: remote,
    kind: kind,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'books': books,
    'account': ?account,
    'remote': ?remote,
    if (kind != ShelfKind.collection) 'kind': kind.name,
  };
}
