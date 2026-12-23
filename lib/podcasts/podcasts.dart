import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../core/text.dart';
import '../data/downloads.dart';
import '../data/files.dart';
import '../data/library.dart';
import '../data/saver.dart';
import '../data/secrets.dart';
import '../data/settings.dart';
import '../data/storage.dart';
import '../servers/api.dart';
import '../servers/audiobookshelf.dart';
import '../servers/server.dart';
import 'ads/check.dart';
import 'ads/sponsor.dart';
import 'directory.dart';
import 'feed.dart';
import 'models.dart';
import 'pocketcasts.dart';

/// A show with its episodes, as last fetched.
class ShowPage {
  ShowPage(this.show, this.episodes, {this.etag});
  factory ShowPage.fromJson(Json j) => ShowPage(
    Show.fromJson(j['show'] as Json),
    [for (final e in j['episodes'] as List) Episode.fromJson(e as Json)],
    etag: j['etag'] as String?,
  );
  final Show show;
  final List<Episode> episodes;
  final String? etag;
  Json toJson() => {'show': show, 'episodes': episodes, 'etag': ?etag};
}

/// What the player needs for an episode.
class EpisodeAudio {
  const EpisodeAudio(
    this.url, {
    this.chapters = const [],
    this.skips = const [],
  });
  final String url;
  final List<Chapter> chapters;
  final List<Skip> skips;
}

/// Shows followed through their feeds, through Pocket Casts and on
/// Audiobookshelf, and what was heard of them.
class Podcasts extends ChangeNotifier {
  Podcasts({
    required this.storage,
    required this.secrets,
    required this.client,
    required this.files,
    required this.settings,
    required this.downloads,
    required this.library,
  }) : directory = Directory(client),
       checker = AdChecker(client, files, storage);

  final Storage storage;
  final SecretStore secrets;
  final http.Client client;
  final LocalFiles files;
  final Settings settings;
  final Downloads downloads;
  final Library library;
  final Directory directory;
  final AdChecker checker;
  late PocketCasts pocketCasts = PocketCasts(client, null);
  String? account;

  /// Followed shows, by title.
  List<Show> shows = [];
  final _states = <String, EpisodeState>{};
  List<String> _upNext = [];
  List<String> _fresh = [];

  /// Episodes that a list names, without their notes.
  final _pool = <String, Episode>{};

  /// Titles and art of shows that are not followed.
  final _others = <String, Show>{};
  final _pages = <String, ShowPage>{};
  final _notes = <String, Map<String, Episode Function(Episode)>>{};

  /// What Pocket Casts has not heard yet.
  List<Json> _outbox = [];

  bool refreshing = false;
  String? problem;

  /// What a check for ads is doing, by episode.
  final steps = <String, String>{};

  late final _saver = Saver(storage, 'podcasts', _toJson);

  Json _toJson() {
    // Only what some list still names.
    final named = {
      ..._upNext,
      ..._fresh,
      for (final e in history.take(200)) e.id,
      for (final e in _states.entries)
        if (e.value.starred || e.value.seconds > 0 && !e.value.played) e.key,
      for (final k in downloads.keys)
        if (k.startsWith('episode:')) k.substring(8),
    };
    _pool.removeWhere((id, _) => !named.contains(id));
    final used = {for (final e in _pool.values) e.show};
    _others.removeWhere((id, _) => !used.contains(id));
    return {
      'shows': shows,
      'others': _others.values.toList(),
      'states': _states,
      'upNext': _upNext,
      'fresh': _fresh,
      'pool': _pool.values.toList(),
      'outbox': _outbox,
      'account': account,
    };
  }

  Future<void> load() async {
    final text = await storage.read('podcasts');
    if (text != null) {
      final j = jsonDecode(text) as Json;
      List<T> list<T>(String key, T Function(Json) make) => [
        for (final x in j[key] as List) make(x as Json),
      ];
      shows = list('shows', Show.fromJson);
      for (final s in list('others', Show.fromJson)) {
        _others[s.id] = s;
      }
      (j['states'] as Json).forEach(
        (k, v) => _states[k] = EpisodeState.fromJson(v as Json),
      );
      _upNext = (j['upNext'] as List).cast<String>();
      _fresh = (j['fresh'] as List).cast<String>();
      for (final e in list('pool', Episode.fromJson)) {
        _pool[e.id] = e;
      }
      _outbox = (j['outbox'] as List).cast<Json>().toList();
      account = j['account'] as String?;
    }
    final session = await secrets.read('pocketcasts');
    if (session != null && !kIsWeb) {
      _connect(Session.fromJson(jsonDecode(session) as Json));
    }
    notifyListeners();
  }

  void _connect(Session? session) => pocketCasts = PocketCasts(
    client,
    session,
    onSession: (s) => secrets.write('pocketcasts', jsonEncode(s)),
  );

  // Looking things up

  Show? show(String id) =>
      shows.where((s) => s.id == id).firstOrNull ??
      _others[id] ??
      _pages[id]?.show;
  bool follows(String id) => shows.any((s) => s.id == id);
  EpisodeState state(String episode) =>
      _states[episode] ?? const EpisodeState();
  Episode? episode(String id) => _pool[id];

  List<Episode> _named(Iterable<String> ids) => [
    for (final id in ids) ?_pool[id],
  ];
  List<Episode> get upNext => _named(_upNext);
  bool isQueued(String id) => _upNext.contains(id);

  List<Episode> get newReleases => [
    for (final e in _named(_fresh))
      if (!state(e.id).played) e,
  ];

  List<Episode> get inProgress => _named([
    for (final e in _byHeard)
      if (e.value.seconds > 0 && !e.value.played) e.key,
  ]);

  List<Episode> get starred => _named([
    for (final e in _states.entries)
      if (e.value.starred) e.key,
  ])..sort((a, b) => b.published.compareTo(a.published));

  List<Episode> get history => _named([
    for (final e in _byHeard)
      if (e.value.heardAt != null) e.key,
  ]);

  List<Episode> get downloaded => _named([
    for (final k in downloads.keys)
      if (k.startsWith('episode:')) k.substring(8),
  ])..sort((a, b) => b.published.compareTo(a.published));

  Iterable<MapEntry<String, EpisodeState>> get _byHeard {
    final never = DateTime(1970);
    return _states.entries.toList()..sort(
      (a, b) => (b.value.heardAt ?? never).compareTo(a.value.heardAt ?? never),
    );
  }

  /// The art of an episode, or else of its show.
  CoverSource? art(Show? s, [Episode? e]) {
    if (s?.source == ShowSource.server) {
      final [_, account, item] = s!.id.split(':');
      final server = library.servers[account];
      return server is Audiobookshelf
          ? server.coverOf(item, s.art ?? '0', true)
          : null;
    }
    final url = e?.art ?? s?.art;
    return url == null || url.isEmpty ? null : CoverSource(url, url);
  }

  // Shows and their episodes

  /// A show's episodes: those kept, or else fetched.
  Future<ShowPage> page(Show s, {bool fresh = false}) async {
    final known = _pages[s.id] ?? await _stored(s.id);
    if (known != null && !fresh) return known;
    return _fetch(s, known);
  }

  Future<ShowPage?> _stored(String id) async {
    final text = await storage.read('show-${fileName(id)}');
    if (text == null) return null;
    return _pages[id] = await compute(_readPage, text);
  }

  static ShowPage _readPage(String text) =>
      ShowPage.fromJson(jsonDecode(text) as Json);

  static const _most = 600;

  Future<ShowPage> _fetch(Show s, ShowPage? known) async {
    final ShowPage page;
    switch (s.source) {
      case ShowSource.pocketcasts:
        final (show, episodes) = await pocketCasts.full(s.id);
        page = ShowPage(show, episodes.take(_most).toList());
      case ShowSource.server:
        page = await _fromServer(s);
      case ShowSource.feed:
        final http.Response r;
        try {
          r = await client
              .get(
                Uri.parse(s.feed!),
                headers: {
                  ...agentHeader,
                  if (!kIsWeb) 'If-None-Match': ?known?.etag,
                },
              )
              .timeout(const Duration(seconds: 30));
        } on Exception {
          throw ServerException(
            kIsWeb
                ? 'This feed cannot be read in a browser. The Canto apps can.'
                : 'The feed of ${s.title.isEmpty ? 'this show' : s.title} '
                      'cannot be reached.',
          );
        }
        if (r.statusCode == 304 && known != null) return known;
        if (r.statusCode != 200) {
          throw ServerException(
            'The feed answered ${r.statusCode}.',
            status: r.statusCode,
          );
        }
        final (show, episodes) = await compute(_readFeed, (
          utf8.decode(r.bodyBytes, allowMalformed: true),
          s.feed!,
        ));
        page = ShowPage(
          show,
          episodes.take(_most).toList(),
          etag: r.headers['etag'],
        );
    }
    _pages[s.id] = page;
    if (follows(s.id)) {
      shows = [for (final x in shows) x.id == s.id ? page.show : x];
      unawaited(storage.write('show-${fileName(s.id)}', jsonEncode(page)));
    }
    return page;
  }

  static (Show, List<Episode>) _readFeed((String, String) input) =>
      parseFeed(input.$1, input.$2);

  Future<ShowPage> _fromServer(Show s) async {
    final [_, account, item] = s.id.split(':');
    final server = library.servers[account];
    if (server is! Audiobookshelf) {
      throw const ServerException('Not signed in to that server.');
    }
    final j = await server.item(item);
    final media = j['media'] as Json;
    return ShowPage(
      serverShow(account, j),
      [
        for (final e in (media['episodes'] as List? ?? const []).cast<Json>())
          Episode(
            id: e['id'] as String,
            show: s.id,
            title: e['title'] as String? ?? '',
            url: 'server',
            published: switch (e['publishedAt']) {
              final int at => DateTime.fromMillisecondsSinceEpoch(at),
              _ => parseDate(e['pubDate'] as String? ?? '') ?? DateTime(1970),
            },
            notes: e['description'] as String? ?? '',
            duration:
                ((e['duration'] ?? (e['audioFile'] as Json?)?['duration'])
                        as num?)
                    ?.toDouble() ??
                0,
            size: (e['size'] as num?)?.toInt() ?? 0,
            mime: (e['audioFile'] as Json?)?['mimeType'] as String? ?? '',
            season: int.tryParse('${e['season'] ?? ''}') ?? 0,
            number: int.tryParse('${e['episode'] ?? ''}') ?? 0,
          ),
      ]..sort((a, b) => b.published.compareTo(a.published)),
    );
  }

  static Show serverShow(String account, Json item) {
    final m = (item['media'] as Json)['metadata'] as Json;
    return Show(
      id: 'abs:$account:${item['id']}',
      source: ShowSource.server,
      title: m['title'] as String? ?? '',
      author: m['author'] as String? ?? '',
      about: m['description'] as String? ?? '',
      art: '${item['updatedAt'] ?? 0}',
      feed: m['feedUrl'] as String?,
      account: account,
    );
  }

  /// An episode with its notes, chapters and transcripts.
  Future<Episode> full(Episode e) async {
    final s = show(e.show);
    if (s?.source == ShowSource.pocketcasts || s == null) {
      try {
        final notes = _notes[e.show] ??= await pocketCasts.notes(e.show);
        return notes[e.id]?.call(e) ?? e;
      } on Exception {
        return e;
      }
    }
    if (e.notes.isNotEmpty) return e;
    try {
      final p = await page(s);
      return p.episodes.where((x) => x.id == e.id).firstOrNull ?? e;
    } on Exception {
      return e;
    }
  }

  void _pooled(Episode e) {
    _pool[e.id] = Episode.fromJson(e.toJson()..remove('n'));
    if (!follows(e.show)) {
      final s = show(e.show);
      if (s != null) _others[s.id] = s;
    }
  }

  void _changed() {
    _saver.soon();
    notifyListeners();
  }

  Future<void> follow(Show s) async {
    var target = s;
    if (pocketCasts.isSignedIn && s.source == ShowSource.feed) {
      target = await _onPocketCasts(s) ?? s;
    }
    if (!follows(target.id)) {
      shows = [...shows, target];
      _sortShows();
      _changed();
    }
    if (target.source == ShowSource.pocketcasts && pocketCasts.isSignedIn) {
      unawaited(_tell({'do': 'follow', 'show': target.id}));
    }
    await _refreshOne(target);
    _changed();
  }

  /// The same show as Pocket Casts knows it.
  Future<Show?> _onPocketCasts(Show s) async {
    try {
      final found = await pocketCasts.search(s.feed!);
      return found.firstOrNull;
    } on Exception {
      return null;
    }
  }

  void unfollow(Show s) {
    shows = [
      for (final x in shows)
        if (x.id != s.id) x,
    ];
    _fresh = [
      for (final id in _fresh)
        if (_pool[id]?.show != s.id) id,
    ];
    _others[s.id] = s;
    _changed();
    unawaited(storage.delete('show-${fileName(s.id)}'));
    if (s.source == ShowSource.pocketcasts && pocketCasts.isSignedIn) {
      unawaited(_tell({'do': 'unfollow', 'show': s.id}));
    }
  }

  void _sortShows() {
    shows.sort((a, b) => sortTitle(a.title).compareTo(sortTitle(b.title)));
  }

  /// The show at a feed's address.
  Future<Show> fromFeed(String address) async {
    final url = cleanAddress(
      address.replaceFirst(RegExp('^(feed|pcast)://'), 'https://'),
    );
    final s = Show(
      id: hashId(url),
      source: ShowSource.feed,
      title: '',
      feed: url,
    );
    try {
      return (await _fetch(s, null)).show;
    } on FormatException catch (e) {
      throw ServerException(e.message);
    }
  }

  /// Follows every show of an OPML file and returns how many were added.
  Future<int> importOpml(String source) async {
    final added = [
      for (final f in parseOpml(source))
        if (!shows.any((s) => s.feed == f.url))
          Show(
            id: hashId(f.url),
            source: ShowSource.feed,
            title: f.title,
            feed: f.url,
          ),
    ];
    if (added.isEmpty) return 0;
    if (pocketCasts.isSignedIn) {
      for (final s in added) {
        await follow(s).catchError((Object _) {});
      }
    } else {
      shows = [...shows, ...added];
      _sortShows();
      _changed();
      unawaited(refresh());
    }
    return added.length;
  }

  Future<List<Show>> search(String term) => pocketCasts.isSignedIn
      ? pocketCasts.search(term)
      : directory.search(term);

  // Refreshing

  static const _isFresh = Duration(days: 21);

  Future<void> refresh() async {
    if (refreshing) return;
    refreshing = true;
    problem = null;
    notifyListeners();
    try {
      await _fromServers();
      if (pocketCasts.isSignedIn) await _syncPocketCasts();
      final queue = [...shows];
      await Future.wait([
        for (var i = 0; i < 6; i++)
          Future(() async {
            while (queue.isNotEmpty) {
              final s = queue.removeLast();
              try {
                await _refreshOne(s);
              } catch (e) {
                debugPrint('${s.title}: $e');
              }
            }
          }),
      ]);
    } on ServerException catch (e) {
      problem = e.isSignedOut
          ? 'Pocket Casts wants you to sign in again.'
          : e.message;
    } finally {
      refreshing = false;
      _changed();
    }
    unawaited(keepOffline());
  }

  Future<void> _refreshOne(Show s) async {
    final page = await _fetch(s, _pages[s.id] ?? await _stored(s.id));
    final since = DateTime.now().subtract(_isFresh);
    final fresh = [
      for (final e in page.episodes.take(15))
        if (e.published.isAfter(since)) e,
    ];
    fresh.forEach(_pooled);
    final old = _fresh.where(
      (id) => _pool[id] != null && _pool[id]!.show != s.id,
    );
    _fresh = [...old, for (final e in fresh) e.id]
      ..sort((a, b) => _pool[b]!.published.compareTo(_pool[a]!.published));
    notifyListeners();
  }

  /// The podcasts on Audiobookshelf are followed by being there.
  Future<void> _fromServers() async {
    for (final server in library.servers.values) {
      if (server is! Audiobookshelf) continue;
      final id = server.account.id;
      try {
        final theirs = [
          for (final item in await server.podcasts()) serverShow(id, item),
        ];
        shows = [
          for (final s in shows)
            if (s.account != id) s,
          ...theirs,
        ];
        final places = theirs.isEmpty
            ? const <String, Place>{}
            : await server.episodePlaces();
        places.forEach((episode, p) {
          final mine = state(episode);
          if (mine.heardAt != null && !p.updated.isAfter(mine.heardAt!)) return;
          _states[episode] = mine.copyWith(
            seconds: p.seconds,
            played: p.finished,
            heardAt: p.updated,
          );
        });
      } on ServerException {
        // Its shows stay as they were.
      }
    }
    final gone = {
      for (final s in shows)
        if (s.account != null && !library.servers.containsKey(s.account)) s.id,
    };
    shows = [
      for (final s in shows)
        if (!gone.contains(s.id)) s,
    ];
    _sortShows();
  }

  // Pocket Casts

  Future<void> signIn(String email, String password) async {
    final session = await PocketCasts.signIn(client, email, password);
    await secrets.write('pocketcasts', jsonEncode(session));
    _connect(session);
    account = email.trim();
    // Shows followed here so far go along.
    for (final s in shows.where((s) => s.source == ShowSource.feed).toList()) {
      final theirs = await _onPocketCasts(s);
      if (theirs == null) continue;
      shows = [
        for (final x in shows)
          if (x.id != s.id) x,
        if (!follows(theirs.id)) theirs,
      ];
      await _tell({'do': 'follow', 'show': theirs.id});
    }
    _changed();
    unawaited(refresh());
  }

  /// Signs out. The shows stay followed, through Pocket Casts' open pages.
  Future<void> signOut() async {
    await secrets.write('pocketcasts', null);
    _connect(null);
    account = null;
    _outbox = [];
    _changed();
  }

  void _listed(Iterable<ListedEpisode> list) {
    for (final l in list) {
      final e = l.episode;
      _pool[e.id] ??= e;
      if (!follows(e.show) && !_others.containsKey(e.show)) {
        _others[e.show] = Show(
          id: e.show,
          source: ShowSource.pocketcasts,
          title: l.showTitle,
          art: e.show == PocketCasts.filesShow ? null : PocketCasts.art(e.show),
        );
      }
      final mine = state(e.id);
      // Whoever moved since the last sync is right; both moved, it is here.
      final moved = (l.seconds - mine.synced).abs() > 1;
      final movedHere = (mine.seconds - mine.synced).abs() > 1;
      _states[e.id] = mine.copyWith(
        seconds: moved && !movedHere ? l.seconds : mine.seconds,
        synced: l.seconds,
        played: l.status == 0 ? mine.played : l.played || mine.played,
        starred: l.starred || mine.starred,
      );
    }
  }

  Future<void> _syncPocketCasts() async {
    await _flush();
    final followed = await pocketCasts.shows();
    shows = [
      for (final s in shows)
        if (s.source != ShowSource.pocketcasts) s,
      ...followed,
    ];
    _sortShows();
    final next = await pocketCasts.upNext();
    _listed(next);
    _upNext = [
      for (final l in next) l.episode.id,
      // Episodes that Pocket Casts cannot know stay in line.
      for (final e in upNext)
        if (show(e.show)?.source != ShowSource.pocketcasts) e.id,
    ];
    notifyListeners();
    final [progress, stars, heard] = await Future.wait([
      pocketCasts.list('in_progress'),
      pocketCasts.list('starred'),
      pocketCasts.list('history'),
    ]);
    _listed(progress);
    _listed(heard.take(100));
    final starredThere = {for (final l in stars) l.episode.id};
    for (final e in _states.entries.toList()) {
      final theirs = show(_pool[e.key]?.show ?? '')?.source;
      if (e.value.starred &&
          theirs == ShowSource.pocketcasts &&
          !starredThere.contains(e.key)) {
        _states[e.key] = e.value.copyWith(starred: false);
      }
    }
    _listed([
      for (final l in stars)
        ListedEpisode(l.episode, l.showTitle, l.seconds, l.status, true),
    ]);
    // History has an order but no times; keeps it in that order.
    final now = DateTime.now();
    for (final (i, l) in heard.take(100).indexed) {
      final mine = state(l.episode.id);
      if (mine.heardAt == null) {
        _states[l.episode.id] = mine.copyWith(
          heardAt: now.subtract(Duration(hours: i + 1)),
        );
      }
    }
  }

  /// The user's own files on Pocket Casts.
  Future<List<Episode>> pocketFiles() async {
    final list = await pocketCasts.files();
    _others[PocketCasts.filesShow] = const Show(
      id: PocketCasts.filesShow,
      source: ShowSource.pocketcasts,
      title: 'Files',
    );
    _listed(list);
    _changed();
    return [for (final l in list) l.episode];
  }

  /// Tells Pocket Casts now, or once it answers again.
  Future<void> _tell(Json what) async {
    if (!pocketCasts.isSignedIn) return;
    _outbox.add(what);
    _saver.soon();
    try {
      await _flush();
    } on ServerException catch (e) {
      debugPrint('$e');
    }
  }

  Future<void>? _flushing;
  Future<void> _flush() =>
      _flushing ??= _doFlush().whenComplete(() => _flushing = null);

  Future<void> _doFlush() async {
    while (_outbox.isNotEmpty) {
      final job = _outbox.first;
      try {
        await _do(job);
      } on ServerException catch (e) {
        if (e.isOffline || e.isSignedOut || e.status >= 500) rethrow;
        debugPrint('Pocket Casts: $e');
      }
      _outbox.remove(job);
      _saver.soon();
    }
  }

  Future<void> _do(Json job) {
    Episode e() => Episode.fromJson(job['episode'] as Json);
    return switch (job['do']) {
      'follow' => pocketCasts.subscribe(job['show'] as String, true),
      'unfollow' => pocketCasts.subscribe(job['show'] as String, false),
      'queue' => pocketCasts.queue(e(), job['where'] as String),
      'unqueue' => pocketCasts.unqueue([e().id]),
      'star' => pocketCasts.star(e(), job['on'] as bool),
      'place' => pocketCasts.savePlace(e(), (job['at'] as num).toDouble()),
      'played' => pocketCasts.setPlayed(e(), job['on'] as bool),
      'heard' => pocketCasts.listened(e()),
      _ => Future.value(),
    };
  }

  bool _theirs(Episode e) =>
      pocketCasts.isSignedIn &&
      (show(e.show)?.source ?? ShowSource.pocketcasts) ==
          ShowSource.pocketcasts;

  Json _short(Episode e) => Episode(
    id: e.id,
    show: e.show,
    title: e.title,
    url: e.url,
    published: e.published,
  ).toJson();

  // Up Next

  /// Puts an episode in line: [where] is `now`, `next` or `last`.
  void queue(Episode e, String where) {
    _pooled(e);
    final rest = [
      for (final id in _upNext)
        if (id != e.id) id,
    ];
    _upNext = switch (where) {
      'now' => [e.id, ...rest],
      'next' => [...rest.take(1), e.id, ...rest.skip(1)],
      _ => [...rest, e.id],
    };
    _changed();
    if (_theirs(e)) {
      unawaited(_tell({'do': 'queue', 'where': where, 'episode': _short(e)}));
    }
    unawaited(keepOffline());
  }

  void unqueue(Episode e) {
    if (!_upNext.contains(e.id)) return;
    _upNext = [
      for (final id in _upNext)
        if (id != e.id) id,
    ];
    _changed();
    if (_theirs(e)) unawaited(_tell({'do': 'unqueue', 'episode': _short(e)}));
  }

  /// Moves an episode within Up Next.
  void move(int from, int to) {
    final line = [...upNext];
    final e = line.removeAt(from);
    line.insert(to, e);
    _upNext = [for (final e in line) e.id];
    _changed();
    if (!pocketCasts.isSignedIn) return;
    // Pocket Casts can only put one first in line, so the ones up to it follow
    // in reverse.
    for (final x in line.skip(1).take(to < 1 ? 0 : to).toList().reversed) {
      if (_theirs(x)) {
        unawaited(
          _tell({'do': 'queue', 'where': 'next', 'episode': _short(x)}),
        );
      }
    }
    if (to == 0 && _theirs(e)) {
      unawaited(_tell({'do': 'queue', 'where': 'now', 'episode': _short(e)}));
    }
  }

  // What was heard

  void star(Episode e, bool on) {
    _pooled(e);
    _states[e.id] = state(e.id).copyWith(starred: on);
    _changed();
    if (_theirs(e)) {
      unawaited(_tell({'do': 'star', 'on': on, 'episode': _short(e)}));
    }
  }

  /// Keeps the place in an episode; [note] tells the others too, which is not
  /// needed for every tick of the clock.
  void savePlace(Episode e, double seconds, {bool note = false}) {
    if (!_pool.containsKey(e.id)) _pooled(e);
    final before = state(e.id);
    _states[e.id] = before.copyWith(
      seconds: seconds,
      played: false,
      heardAt: DateTime.now(),
    );
    _saver.soon();
    if (!note) return;
    notifyListeners();
    unawaited(_tellPlace(e, seconds));
  }

  Future<void> _tellPlace(Episode e, double seconds) async {
    final s = show(e.show);
    if (s?.source == ShowSource.server) {
      final [_, account, item] = s!.id.split(':');
      final server = library.servers[account];
      if (server is! Audiobookshelf) return;
      try {
        await server.saveEpisode(item, e.id, seconds, e.duration, null);
      } on ServerException {
        // The next one gets through, or the one after.
      }
    } else if (settings.twoWay && _theirs(e)) {
      _outbox.removeWhere(
        (o) => o['do'] == 'place' && (o['episode'] as Json)['id'] == e.id,
      );
      await _tell({'do': 'place', 'at': seconds, 'episode': _short(e)});
    }
  }

  /// Notes that an episode was started, for the history.
  void started(Episode e) {
    if (settings.twoWay && _theirs(e) && e.show != PocketCasts.filesShow) {
      unawaited(_tell({'do': 'heard', 'episode': _short(e)}));
    }
  }

  void setPlayed(Episode e, bool played) {
    _pooled(e);
    _states[e.id] = state(e.id).copyWith(
      played: played,
      seconds: 0,
      synced: 0,
      heardAt: played ? DateTime.now() : null,
    );
    if (played) {
      unqueue(e);
      if (settings.deletePlayed) unawaited(removeDownload(e));
    }
    _changed();
    final s = show(e.show);
    if (s?.source == ShowSource.server) {
      final [_, account, item] = s!.id.split(':');
      final server = library.servers[account];
      if (server is Audiobookshelf) {
        unawaited(
          server
              .saveEpisode(item, e.id, 0, e.duration, played)
              .catchError((Object _) {}),
        );
      }
    } else if (settings.twoWay && _theirs(e)) {
      unawaited(_tell({'do': 'played', 'on': played, 'episode': _short(e)}));
    }
  }

  // Audio

  /// Where an episode can be fetched right now.
  Future<String> _address(Episode e) async {
    final s = show(e.show);
    if (e.show == PocketCasts.filesShow) return pocketCasts.fileUrl(e.id);
    if (s?.source == ShowSource.server) {
      final [_, account, item] = s!.id.split(':');
      final server = library.servers[account];
      if (server is! Audiobookshelf) {
        throw const ServerException('Not signed in to that server.');
      }
      final l = await server.play(item, e.id);
      return l.recording.tracks.first.url;
    }
    return e.url;
  }

  Future<EpisodeAudio> audio(Episode e) async {
    final kept = downloads['episode:${e.id}'];
    if (kept != null) {
      final info = kept.info ?? const {};
      return EpisodeAudio(
        await files.url(kept.files.first),
        chapters: [
          for (final c in info['chapters'] as List? ?? const [])
            Chapter.fromJson(c as List),
        ],
        skips: report(e.id)?.skips ?? const [],
      );
    }
    return EpisodeAudio(await _address(e));
  }

  /// The publisher's chapters, for an episode that is streamed.
  Future<List<Chapter>> chapters(Episode e, double duration) async {
    final f = await full(e);
    final own = await checker.chapters(f.copyWith(duration: duration));
    if (own.isNotEmpty) return own;
    return chaptersOf(notesChapters(plain(f.notes)), duration);
  }

  AdReport? report(String episode) {
    final info = downloads['episode:$episode']?.info;
    final r = info?['report'] as Json?;
    return r == null ? null : AdReport.fromJson(r);
  }

  Future<List<Cue>> transcript(Episode e) async {
    final kept = await files.read('episodes/${fileName(e.id)}.cues');
    if (kept != null) {
      return [
        for (final c in jsonDecode(utf8.decode(kept)) as List)
          Cue(
            ((c as List)[0] as num).toDouble(),
            (c[1] as num).toDouble(),
            c[2] as String,
            speaker: c[3] as String,
          ),
      ];
    }
    return checker.transcript(await full(e));
  }

  Future<bool> download(Episode e) {
    _pooled(e);
    return downloads
        .add('episode:${e.id}', (onProgress, cancel) async {
          final url = Uri.parse(await _address(e));
          final name = 'episodes/${fileName(e.id)}.${_extension(e, url)}';
          final size = await files.fetch(
            name,
            client,
            url,
            agentHeader,
            onProgress: (got, total) {
              final all = total > 0 ? total : e.size;
              onProgress(all > 0 ? (got / all).clamp(0, 1) : 0);
            },
            cancel: cancel,
          );
          try {
            final info = await _check(e, name, cancel);
            return Kept(
              [name, 'episodes/${fileName(e.id)}.cues'],
              size,
              info: info,
            );
          } on Cancelled {
            await files.remove(name);
            rethrow;
          } finally {
            steps.remove(e.id);
          }
        })
        .whenComplete(_changed);
  }

  static String _extension(Episode e, Uri url) {
    final m = RegExp(r'\.(mp3|m4a|m4b|aac|ogg|opus|wav)$')
        .firstMatch(url.path.toLowerCase());
    if (m != null) return m[1]!;
    return e.mime.contains('mp4') || e.mime.contains('m4a') ? 'm4a' : 'mp3';
  }

  /// What the player should know of a downloaded file.
  Future<Json> _check(Episode e, String name, Cancel? cancel) async {
    final f = await full(e);
    final result = await checker.check(
      show(e.show) ?? Show(id: e.show, source: ShowSource.feed, title: ''),
      f,
      name,
      AdWishes(
        ads: settings.skipAds,
        sponsors: settings.skipSponsors,
        promos: settings.skipPromos,
        // A server at home has one copy only.
        secondCopy: settings.secondCopy && f.url.startsWith('http'),
      ),
      cancel: cancel,
      onStep: (s) {
        steps[e.id] = s;
        notifyListeners();
      },
    );
    if (result.cues.isNotEmpty) {
      await files.put(
        'episodes/${fileName(e.id)}.cues',
        utf8.encode(
          jsonEncode([
            for (final c in result.cues) [c.from, c.to, c.text, c.speaker],
          ]),
        ),
      );
    }
    var chapters = result.chapters;
    // Publishers time theirs without the ads; only sure when there are none.
    if (chapters.isEmpty && result.report.skips.every((s) => s.kind != 'ad')) {
      chapters = await checker.chapters(f);
      if (chapters.isEmpty) {
        chapters = chaptersOf(
          notesChapters(plain(f.notes)),
          result.report.length,
        );
      }
    }
    return {
      if (settings.skipAds || settings.skipSponsors)
        'report': result.report.toJson(),
      'chapters': [for (final c in chapters) c.toJson()],
    };
  }

  /// Looks for ads again, with today's settings.
  Future<void> checkAgain(Episode e) async {
    final key = 'episode:${e.id}', kept = downloads[key];
    if (kept == null) return;
    try {
      final info = await _check(e, kept.files.first, null);
      downloads.replace(key, Kept(kept.files, kept.size, info: info));
    } finally {
      steps.remove(e.id);
      _changed();
    }
  }

  Future<void> removeDownload(Episode e) => downloads.remove('episode:${e.id}');

  /// Fetches what the settings say to have offline.
  Future<void> keepOffline() async {
    final wanted = switch (settings.keep) {
      KeepOffline.nothing => const <Episode>[],
      KeepOffline.upNext => upNext,
      KeepOffline.latest => newReleases,
    };
    for (final e in wanted.take(settings.keepCount).toList()) {
      if (!downloads.has('episode:${e.id}') &&
          downloads.problem('episode:${e.id}') == null) {
        unawaited(download(e));
      }
    }
  }

  Future<void> flush() => _saver.flush();
}
