import '../core/models.dart';
import 'choices.dart';
import 'models.dart';

/// The order of a playlist, numbered as Pocket Casts does.
enum ListOrder {
  newest('Newest First'),
  oldest('Oldest First'),
  shortest('Shortest First'),
  longest('Longest First'),
  own('My Own');

  const ListOrder(this.label);
  final String label;
}

enum Medium {
  all('Audio and Video'),
  audio('Audio'),
  video('Video');

  const Medium(this.label);
  final String label;
}

/// An episode that was put into a playlist by hand.
class Entry {
  const Entry(this.episode, this.added);
  factory Entry.fromJson(Json j) =>
      Entry(Episode.fromJson(j), j['added'] as int? ?? 0);
  final Episode episode;
  final int added;
  Json toJson() => {...episode.toJson(), 'added': added};
}

/// Episodes picked by rules, or by hand when [byHand].
class Playlist {
  const Playlist({
    required this.id,
    required this.title,
    this.byHand = false,
    this.icon = 0,
    this.position = 0,
    this.order = ListOrder.newest,
    this.shows = const [],
    this.unplayed = false,
    this.partly = false,
    this.played = false,
    this.downloaded = false,
    this.notDownloaded = false,
    this.starred = false,
    this.medium = Medium.all,
    this.hours = 0,
    this.shorter = 0,
    this.longer = 0,
    this.byLength = false,
    this.archived = false,
    this.entries = const [],
    this.download = 0,
    this.gone = false,
    this.dirty = 0,
  });

  factory Playlist.fromJson(Json j) {
    bool on(String k) => j[k] as bool? ?? false;
    int n(String k) => j[k] as int? ?? 0;
    return Playlist(
      id: j['id'] as String,
      title: j['t'] as String,
      byHand: on('hand'),
      icon: n('icon'),
      position: n('pos'),
      order: pick(ListOrder.values, n('o'), ListOrder.newest),
      shows: (j['shows'] as List? ?? const []).cast<String>(),
      unplayed: on('un'),
      partly: on('part'),
      played: on('done'),
      downloaded: on('down'),
      notDownloaded: on('notDown'),
      starred: on('star'),
      medium: pick(Medium.values, n('m'), Medium.all),
      hours: n('h'),
      byLength: on('len'),
      longer: n('min'),
      shorter: n('max'),
      archived: on('arch'),
      entries: [
        for (final e in j['entries'] as List? ?? const [])
          Entry.fromJson(e as Json),
      ],
      download: n('keep'),
      gone: on('gone'),
      dirty: n('dirty'),
    );
  }

  final String id;
  final String title;
  final bool byHand;
  final int icon;
  final int position;
  final ListOrder order;

  /// Empty for every followed show.
  final List<String> shows;
  final bool unplayed;
  final bool partly;
  final bool played;
  final bool downloaded;
  final bool notDownloaded;
  final bool starred;
  final Medium medium;

  /// Published within so many hours, 0 for ever.
  final int hours;

  /// Whether [longer] and [shorter] count, in minutes.
  final bool byLength;
  final int longer;
  final int shorter;

  /// Shows what was put away too.
  final bool archived;
  final List<Entry> entries;

  /// So many of the first are kept offline. Only on this device.
  final int download;
  final bool gone;
  final int dirty;

  Playlist copyWith({
    String? title,
    int? icon,
    int? position,
    ListOrder? order,
    List<String>? shows,
    bool? unplayed,
    bool? partly,
    bool? played,
    bool? downloaded,
    bool? notDownloaded,
    bool? starred,
    Medium? medium,
    int? hours,
    bool? byLength,
    int? longer,
    int? shorter,
    bool? archived,
    List<Entry>? entries,
    int? download,
    bool? gone,
    int? dirty,
  }) => Playlist(
    id: id,
    byHand: byHand,
    title: title ?? this.title,
    icon: icon ?? this.icon,
    position: position ?? this.position,
    order: order ?? this.order,
    shows: shows ?? this.shows,
    unplayed: unplayed ?? this.unplayed,
    partly: partly ?? this.partly,
    played: played ?? this.played,
    downloaded: downloaded ?? this.downloaded,
    notDownloaded: notDownloaded ?? this.notDownloaded,
    starred: starred ?? this.starred,
    medium: medium ?? this.medium,
    hours: hours ?? this.hours,
    byLength: byLength ?? this.byLength,
    longer: longer ?? this.longer,
    shorter: shorter ?? this.shorter,
    archived: archived ?? this.archived,
    entries: entries ?? this.entries,
    download: download ?? this.download,
    gone: gone ?? this.gone,
    dirty: dirty ?? this.dirty,
  );

  Json toJson() => {
    'id': id,
    't': title,
    if (byHand) 'hand': true,
    if (icon != 0) 'icon': icon,
    'pos': position,
    'o': order.index,
    if (shows.isNotEmpty) 'shows': shows,
    if (unplayed) 'un': true,
    if (partly) 'part': true,
    if (played) 'done': true,
    if (downloaded) 'down': true,
    if (notDownloaded) 'notDown': true,
    if (starred) 'star': true,
    if (medium != Medium.all) 'm': medium.index,
    if (hours > 0) 'h': hours,
    if (byLength) 'len': true,
    if (longer > 0) 'min': longer,
    if (shorter > 0) 'max': shorter,
    if (archived) 'arch': true,
    if (entries.isNotEmpty) 'entries': entries,
    if (download > 0) 'keep': download,
    if (gone) 'gone': true,
    if (dirty > 0) 'dirty': dirty,
  };

  /// Whether the rules let an episode in.
  bool takes(
    Episode e,
    EpisodeState s, {
    required bool isDownloaded,
    required DateTime now,
  }) {
    if (s.archived && !archived) return false;
    if (shows.isNotEmpty && !shows.contains(e.show)) return false;
    // All three together say as much as none.
    if ((unplayed || partly || played) && !(unplayed && partly && played)) {
      final fits = s.played
          ? played
          : s.seconds > 0
          ? partly
          : unplayed;
      if (!fits) return false;
    }
    if (downloaded != notDownloaded && isDownloaded != downloaded) return false;
    if (starred && !s.starred) return false;
    if (medium != Medium.all && e.isVideo != (medium == Medium.video)) {
      return false;
    }
    if (hours > 0 &&
        e.published.isBefore(now.subtract(Duration(hours: hours)))) {
      return false;
    }
    if (byLength) {
      final d = e.duration;
      if (longer > 0 && d < longer * 60) return false;
      if (shorter > 0 && d > shorter * 60 + 59) return false;
    }
    return true;
  }

  int compare(Episode a, Episode b) => switch (order) {
    ListOrder.newest || ListOrder.own => b.published.compareTo(a.published),
    ListOrder.oldest => a.published.compareTo(b.published),
    ListOrder.shortest => a.duration.compareTo(b.duration),
    ListOrder.longest => b.duration.compareTo(a.duration),
  };

  /// `Unplayed, last 2 weeks, 3 shows`.
  String about(String Function(String) nameOf) {
    if (byHand) return 'Put together by hand';
    final states = [
      if (unplayed) 'unplayed',
      if (partly) 'in progress',
      if (played) 'played',
    ];
    final parts = [
      if (states.isNotEmpty && states.length < 3) states.join(' or '),
      if (starred) 'starred',
      if (downloaded != notDownloaded)
        downloaded ? 'downloaded' : 'not downloaded',
      if (medium != Medium.all) medium.label.toLowerCase(),
      if (hours > 0) spanOf(hours).toLowerCase(),
      if (byLength && longer > 0) 'over $longer min',
      if (byLength && shorter > 0) 'under $shorter min',
      if (shows.length == 1) nameOf(shows.first),
      if (shows.length > 1) '${shows.length} shows',
    ];
    if (parts.isEmpty) return 'Every episode';
    final text = parts.join(', ');
    return text[0].toUpperCase() + text.substring(1);
  }

  static const spans = [0, 24, 72, 168, 336, 744];
  static String spanOf(int hours) => switch (hours) {
    0 => 'Any Time',
    24 => 'Last 24 Hours',
    72 => 'Last 3 Days',
    168 => 'Last Week',
    336 => 'Last 2 Weeks',
    744 => 'Last Month',
    _ => 'Last ${(hours / 24).ceil()} Days',
  };

  /// The two that everyone starts with, under Pocket Casts' own ids.
  static const starters = [
    Playlist(
      id: '2797DCF8-1C93-4999-B52A-D1849736FA2C',
      title: 'New Releases',
      icon: 10,
      unplayed: true,
      partly: true,
      hours: 336,
    ),
    Playlist(
      id: 'D89A925C-5CE1-41A4-A879-2751838CE5CE',
      title: 'In Progress',
      icon: 2,
      position: 1,
      partly: true,
      hours: 744,
    ),
  ];
}

/// What the rules for putting episodes away need to know.
class ArchiveRules {
  const ArchiveRules({
    required this.played,
    required this.inactive,
    this.limit = 0,
    this.starredToo = false,
  });
  final AfterPlayed played;
  final Inactive inactive;
  final int limit;
  final bool starredToo;

  /// Those of a show's episodes that can go. [busy] ones stay: what plays and
  /// what waits in line.
  List<Episode> outdated(
    List<Episode> newestFirst,
    EpisodeState Function(String) state,
    bool Function(String) busy,
    DateTime now,
  ) {
    final out = <Episode>[];
    var kept = 0;
    for (final e in newestFirst) {
      final s = state(e.id);
      if (s.archived || busy(e.id) || s.starred && !starredToo) continue;
      bool passed(Duration wait, DateTime? since) =>
          since == null || !now.isBefore(since.add(wait));
      if (played.wait case final wait?
          when s.played && passed(wait, s.heardAt)) {
        out.add(e);
        continue;
      }
      if (inactive.wait case final wait?
          when !s.played &&
              [
                e.published,
                s.heardAt,
                s.touchedAt,
              ].every((t) => passed(wait, t))) {
        out.add(e);
        continue;
      }
      // Whatever was taken back out by hand stays out.
      if (limit > 0 && ++kept > limit && s.touchedAt == null) out.add(e);
    }
    return out;
  }
}
