import '../core/models.dart';
import 'choices.dart';

/// Where a show's episodes come from.
enum ShowSource { feed, pocketcasts, server }

class Show {
  const Show({
    required this.id,
    required this.source,
    required this.title,
    this.author = '',
    this.about = '',
    this.art,
    this.feed,
    this.link = '',
    this.account,
    this.category = '',
    this.support = '',
  });

  factory Show.fromJson(Json j) => Show(
    id: j['id'] as String,
    source: ShowSource.values.byName(j['src'] as String),
    title: j['t'] as String,
    author: j['a'] as String? ?? '',
    about: j['d'] as String? ?? '',
    art: j['art'] as String?,
    feed: j['f'] as String?,
    link: j['l'] as String? ?? '',
    account: j['acc'] as String?,
    category: j['c'] as String? ?? '',
    support: j['s'] as String? ?? '',
  );

  /// Pocket Casts' id, the server's, or one made from the feed's address.
  final String id;
  final ShowSource source;
  final String title;
  final String author;
  final String about;
  final String? art;
  final String? feed;
  final String link;

  /// The server it is on, for [ShowSource.server].
  final String? account;
  final String category;

  /// Where its makers take donations.
  final String support;

  Json toJson() => {
    'id': id,
    'src': source.name,
    't': title,
    if (author.isNotEmpty) 'a': author,
    if (about.isNotEmpty) 'd': about,
    'art': ?art,
    'f': ?feed,
    if (link.isNotEmpty) 'l': link,
    'acc': ?account,
    if (category.isNotEmpty) 'c': category,
    if (support.isNotEmpty) 's': support,
  };
}

class Episode {
  const Episode({
    required this.id,
    required this.show,
    required this.title,
    required this.url,
    required this.published,
    this.notes = '',
    this.duration = 0,
    this.size = 0,
    this.mime = '',
    this.art,
    this.link = '',
    this.season = 0,
    this.number = 0,
    this.trailer = false,
    this.chapters,
    this.transcripts = const [],
  });

  factory Episode.fromJson(Json j) => Episode(
    id: j['id'] as String,
    show: j['s'] as String,
    title: j['t'] as String,
    url: j['u'] as String,
    published: DateTime.fromMillisecondsSinceEpoch(j['p'] as int? ?? 0),
    notes: j['n'] as String? ?? '',
    duration: (j['d'] as num?)?.toDouble() ?? 0,
    size: j['z'] as int? ?? 0,
    mime: j['m'] as String? ?? '',
    art: j['art'] as String?,
    link: j['l'] as String? ?? '',
    season: j['se'] as int? ?? 0,
    number: j['nu'] as int? ?? 0,
    trailer: j['tr'] as bool? ?? false,
    chapters: j['ch'] as String?,
    transcripts: [
      for (final t in j['ts'] as List? ?? const [])
        TranscriptLink((t as List)[0] as String, t[1] as String),
    ],
  );

  final String id;
  final String show;
  final String title;
  final String url;
  final DateTime published;

  /// The description, as HTML.
  final String notes;
  final double duration;
  final int size;
  final String mime;
  final String? art;
  final String link;
  final int season;
  final int number;
  final bool trailer;

  /// Where the publisher keeps its chapters.
  final String? chapters;
  final List<TranscriptLink> transcripts;

  Episode withoutNotes() => Episode(
    id: id,
    show: show,
    title: title,
    url: url,
    published: published,
    duration: duration,
    size: size,
    mime: mime,
    art: art,
    link: link,
    season: season,
    number: number,
    trailer: trailer,
  );

  bool get isVideo => mime.startsWith('video/');

  Episode copyWith({
    String? notes,
    String? art,
    String? link,
    String? chapters,
    List<TranscriptLink>? transcripts,
    double? duration,
  }) => Episode(
    id: id,
    show: show,
    title: title,
    url: url,
    published: published,
    notes: notes ?? this.notes,
    duration: duration ?? this.duration,
    size: size,
    mime: mime,
    art: art ?? this.art,
    link: link ?? this.link,
    season: season,
    number: number,
    trailer: trailer,
    chapters: chapters ?? this.chapters,
    transcripts: transcripts ?? this.transcripts,
  );

  Json toJson() => {
    'id': id,
    's': show,
    't': title,
    'u': url,
    'p': published.millisecondsSinceEpoch,
    if (notes.isNotEmpty) 'n': notes,
    if (duration > 0) 'd': duration,
    if (size > 0) 'z': size,
    if (mime.isNotEmpty) 'm': mime,
    'art': ?art,
    if (link.isNotEmpty) 'l': link,
    if (season > 0) 'se': season,
    if (number > 0) 'nu': number,
    if (trailer) 'tr': true,
    'ch': ?chapters,
    if (transcripts.isNotEmpty)
      'ts': [
        for (final t in transcripts) [t.url, t.type],
      ],
  };
}

class TranscriptLink {
  const TranscriptLink(this.url, this.type);
  final String url;
  final String type;
}

/// Where someone is in an episode.
class EpisodeState {
  const EpisodeState({
    this.seconds = 0,
    this.played = false,
    this.starred = false,
    this.archived = false,
    this.heardAt,
    this.touchedAt,
    this.without = const {},
    this.dirty = const {},
  });
  factory EpisodeState.fromJson(Json j) {
    DateTime? at(String k) =>
        j[k] == null ? null : DateTime.fromMillisecondsSinceEpoch(j[k] as int);
    return EpisodeState(
      seconds: (j['s'] as num?)?.toDouble() ?? 0,
      played: j['p'] as bool? ?? false,
      starred: j['x'] as bool? ?? false,
      archived: j['a'] as bool? ?? false,
      heardAt: at('h'),
      touchedAt: at('t'),
      without: {...?(j['c'] as List?)?.cast<int>()},
      dirty: {...?(j['d'] as Json?)?.cast<String, int>()},
    );
  }

  final double seconds;
  final bool played;
  final bool starred;

  /// Put away: it stays with its show, but out of every list.
  final bool archived;

  /// When it was last played, on any device.
  final DateTime? heardAt;

  /// When it was last taken back out of the archive.
  final DateTime? touchedAt;

  /// Chapters that are passed over, by their place.
  final Set<int> without;

  /// When each part was changed here, until Pocket Casts knows: `place`,
  /// `status`, `star`, `archive` and `chapters`.
  final Map<String, int> dirty;

  bool get isPartly => !played && seconds > 0;

  EpisodeState copyWith({
    double? seconds,
    bool? played,
    bool? starred,
    bool? archived,
    DateTime? heardAt,
    DateTime? touchedAt,
    Set<int>? without,
    Map<String, int>? dirty,
  }) => EpisodeState(
    seconds: seconds ?? this.seconds,
    played: played ?? this.played,
    starred: starred ?? this.starred,
    archived: archived ?? this.archived,
    heardAt: heardAt ?? this.heardAt,
    touchedAt: touchedAt ?? this.touchedAt,
    without: without ?? this.without,
    dirty: dirty ?? this.dirty,
  );

  EpisodeState unheard() => EpisodeState(
    seconds: seconds,
    played: played,
    starred: starred,
    archived: archived,
    touchedAt: touchedAt,
    without: without,
    dirty: dirty,
  );

  Json toJson() => {
    if (seconds > 0) 's': seconds.round(),
    if (played) 'p': true,
    if (starred) 'x': true,
    if (archived) 'a': true,
    'h': ?heardAt?.millisecondsSinceEpoch,
    't': ?touchedAt?.millisecondsSinceEpoch,
    if (without.isNotEmpty) 'c': without.toList(),
    if (dirty.isNotEmpty) 'd': dirty,
  };
}

/// A stretch the player passes over.
class Skip {
  const Skip(this.from, this.to, this.kind, this.why);
  factory Skip.fromJson(List j) => Skip(
    (j[0] as num).toDouble(),
    (j[1] as num).toDouble(),
    j[2] as String,
    j[3] as String,
  );
  final double from;
  final double to;

  /// The name of a [Piece], or `slot` for an empty ad slot.
  final String kind;
  Piece get piece => Piece.of(kind);

  /// What gave it away.
  final String why;
  double get length => to - from;
  List<Object> toJson() => [from, to, kind, why];
}

/// What a check for ads found in an episode.
class AdReport {
  const AdReport({
    this.skips = const [],
    this.sources = const [],
    this.note = '',
    this.length = 0,
  });
  factory AdReport.fromJson(Json j) => AdReport(
    skips: [for (final s in j['skips'] as List) Skip.fromJson(s as List)],
    sources: (j['sources'] as List).cast<String>(),
    note: j['note'] as String? ?? '',
    length: (j['length'] as num?)?.toDouble() ?? 0,
  );
  final List<Skip> skips;
  final List<String> sources;
  final String note;

  /// Of the file as downloaded, in seconds.
  final double length;

  /// Seconds of ads and reads.
  double get saved => skips.fold(
    0,
    (sum, s) => s.piece.index <= Piece.promo.index ? sum + s.length : sum,
  );

  /// `2 sponsor reads found`.
  String get sponsors {
    final n = skips.where((s) => s.piece != Piece.ad).length;
    return n == 0
        ? 'No sponsor reads known'
        : '$n ${n == 1 ? 'part' : 'parts'} known';
  }

  /// `3 ads and 1 sponsor read found, 4 min`.
  String get summary {
    final ads = skips.where((s) => s.kind == 'ad').length;
    final reads = skips
        .where((s) => s.kind == 'sponsor' || s.kind == 'promo')
        .length;
    if (ads + reads == 0) return note.isEmpty ? 'No ads found' : note;
    final parts = [
      if (ads > 0) ads == 1 ? '1 ad' : '$ads ads',
      if (reads > 0) reads == 1 ? '1 sponsor read' : '$reads sponsor reads',
    ];
    final minutes = (saved / 60).round();
    return '${parts.join(' and ')} found'
        '${minutes > 0 ? ', $minutes min' : ''}';
  }

  Json toJson() => {
    'skips': [for (final s in skips) s.toJson()],
    'sources': sources,
    if (note.isNotEmpty) 'note': note,
    'length': length,
  };
}
