import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../servers/api.dart';
import 'feed.dart';
import 'models.dart';

/// Pocket Casts, asked as its web player asks. Follows q2-pocket's client, see
/// NOTICE.md. Browsers are not let in, so the web app goes without.
class PocketCasts {
  PocketCasts(this.client, Session? session, {this.onSession}) {
    api = Api(
      'https://api.pocketcasts.com',
      client,
      session: session,
      onSession: onSession,
      renew: (old) async {
        final j = await api.send(
          'POST',
          '/user/token',
          body: {'grant_type': 'refresh_token', 'refresh_token': old.refresh},
          signed: false,
        );
        return _session(j as Json, old.refresh);
      },
    );
  }

  final http.Client client;
  final Future<void> Function(Session)? onSession;
  late final Api api;

  static const _cache = 'https://podcast-api.pocketcasts.com';
  static const _lists = 'https://lists.pocketcasts.com';

  /// The show that uploaded files are filed under.
  static const filesShow = 'da7aba5e-f11e-f11e-f11e-da7aba5ef11e';

  bool get isSignedIn => api.session != null;

  static String art(String show) =>
      'https://static.pocketcasts.com/discover/images/webp/480/$show.webp';

  static Session _session(Json j, [String? refresh]) => Session(
    access: (j['accessToken'] ?? j['token']) as String,
    refresh: j['refreshToken'] as String? ?? refresh,
    expires: j['expiresIn'] is int
        ? DateTime.now().add(Duration(seconds: j['expiresIn'] as int))
        : null,
  );

  static Future<Session> signIn(
    http.Client client,
    String email,
    String password,
  ) async {
    final j = await Api('https://api.pocketcasts.com', client).send(
      'POST',
      '/user/login_pocket_casts',
      body: {'email': email.trim(), 'password': password, 'scope': 'webplayer'},
      signed: false,
    );
    return _session(j as Json);
  }

  // The account

  Future<List<Show>> shows() async {
    final j = await api.post('/user/podcast/list', {'v': 1}) as Json;
    return [for (final p in (j['podcasts'] as List).cast<Json>()) show(p)];
  }

  static Show show(Json p) => Show(
    id: p['uuid'] as String,
    source: ShowSource.pocketcasts,
    title: p['title'] as String? ?? '',
    author: p['author'] as String? ?? '',
    about: p['description'] as String? ?? '',
    art: art(p['uuid'] as String),
    feed: p['feed'] as String?,
    link: p['url'] as String? ?? '',
  );

  Future<void> subscribe(String show, bool on) => api.post(
    '/user/podcast/${on ? 'subscribe' : 'unsubscribe'}',
    {'uuid': show},
  );

  /// Finds shows by words, or the one at a feed's address.
  Future<List<Show>> search(String term) async {
    final j = await api.post('/discover/search', {'term': term}) as Json;
    return [
      for (final p in (j['podcasts'] as List? ?? const []).cast<Json>())
        show(p),
    ];
  }

  /// `in_progress`, `new_releases`, `starred` or `history`.
  Future<List<ListedEpisode>> list(String name) =>
      _episodes('/user/$name', const {});

  /// Up Next in order; the first is what is playing.
  Future<List<ListedEpisode>> upNext() async {
    try {
      return await _episodes('/up_next/list', {
        'version': 2,
        'model': 'webplayer',
        'showPlayStatus': true,
      });
    } on ServerException catch (e) {
      if (e.isOffline || e.isSignedOut) rethrow;
      // A broken entry fails the longer form.
      return _episodes('/up_next/list', const {'version': 2});
    }
  }

  Future<List<ListedEpisode>> _episodes(String path, Json body) async {
    final j = await api.post(path, body) as Json;
    return [
      for (final e in (j['episodes'] as List? ?? const []).cast<Json>())
        if ((e['uuid'] as String? ?? '').isNotEmpty) ListedEpisode.of(e),
    ];
  }

  /// The account's places in a show's episodes.
  Future<List<ListedEpisode>> states(String show) =>
      _episodes('/user/podcast/episodes', {'uuid': show});

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  /// Up Next keeps whatever it is sent, and an entry without an id breaks
  /// reading it back, so everything is checked first.
  static Json _entry(Episode e) {
    if (!_uuid.hasMatch(e.id) || !_uuid.hasMatch(e.show) || e.url.isEmpty) {
      throw const ServerException('Pocket Casts does not know that episode.');
    }
    return {
      'uuid': e.id,
      'podcast': e.show,
      'title': e.title.isEmpty ? 'Untitled' : e.title,
      'url': e.url,
      'published': e.published.toUtc().toIso8601String(),
    };
  }

  /// [where] is `now`, `next` or `last`.
  Future<void> queue(Episode e, String where) =>
      api.post('/up_next/play_$where', {'version': 2, 'episode': _entry(e)});

  Future<void> unqueue(Iterable<String> episodes) async {
    final ids = episodes.where(_uuid.hasMatch).toList();
    if (ids.isEmpty) return;
    await api.post('/up_next/remove', {'version': 2, 'uuids': ids});
  }

  Future<void> savePlace(Episode e, double seconds) => e.show == filesShow
      ? _saveFile(e.id, seconds, 2)
      : api.post('/sync/update_episode', {
          'uuid': e.id,
          'podcast': e.show,
          'position': seconds.round(),
          'status': 2,
        });

  Future<void> setPlayed(Episode e, bool played) => e.show == filesShow
      ? _saveFile(e.id, 0, played ? 3 : 1)
      : api.post('/sync/update_episode', {
          'uuid': e.id,
          'podcast': e.show,
          'status': played ? 3 : 1,
          if (!played) 'position': 0,
        });

  Future<void> star(Episode e, bool on) => api.post(
    '/sync/update_episode_star',
    {'uuid': e.id, 'podcast': e.show, 'star': on},
  );

  /// Notes a play in the listening history.
  Future<void> listened(Episode e) {
    final entry = _entry(e);
    return api.post('/history/do', {
      ...entry,
      'action': 1,
      'episode': entry['uuid'],
    });
  }

  // Uploaded files, for subscribers of Pocket Casts Plus

  Future<List<ListedEpisode>> files() async {
    final Json j;
    try {
      j = await api.get('/files', {'include_bookmarks': true}) as Json;
    } on ServerException catch (e) {
      if (!e.isSignedOut) rethrow;
      throw const ServerException('Files need Pocket Casts Plus.', status: 402);
    }
    return [
      for (final f in (j['files'] as List? ?? const []).cast<Json>())
        ListedEpisode.of({...f, 'podcastUuid': filesShow, 'url': 'file'}),
    ];
  }

  /// Where a file plays from, for a while.
  Future<String> fileUrl(String id) async =>
      (await api.get('/files/play/$id') as Json)['url'] as String;

  Future<void> _saveFile(String id, double seconds, int status) =>
      api.post('/files', {
        'files': [
          {'uuid': id, 'playedUpTo': seconds.round(), 'playingStatus': status},
        ],
      });

  // Open to everyone

  Future<dynamic> _open(String url) async {
    final r = await client.get(Uri.parse(url), headers: agentHeader);
    if (r.statusCode != 200) {
      throw ServerException(
        'Pocket Casts answered ${r.statusCode}.',
        status: r.statusCode,
      );
    }
    var bytes = r.bodyBytes as List<int>;
    // Some are packed without saying so.
    if (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
      bytes = const GZipDecoder().decodeBytes(bytes);
    }
    return jsonDecode(utf8.decode(bytes, allowMalformed: true));
  }

  Future<(Show, List<Episode>)> full(String id) async {
    final p = (await _open('$_cache/podcast/full/$id') as Json)['podcast'];
    final j = p as Json;
    final s = show({...j, 'uuid': id});
    final episodes = [
      for (final e in (j['episodes'] as List? ?? const []).cast<Json>())
        Episode(
          id: e['uuid'] as String,
          show: id,
          title: e['title'] as String? ?? '',
          url: e['url'] as String? ?? '',
          published:
              parseDate(e['published'] as String? ?? '') ?? DateTime(1970),
          duration: _number(e['duration']),
          size: _number(e['file_size']).toInt(),
          mime: e['file_type'] as String? ?? '',
          season: _number(e['season']).toInt(),
          number: _number(e['number']).toInt(),
          trailer: e['type'] == 'trailer',
        ),
    ]..sort((a, b) => b.published.compareTo(a.published));
    return (s, episodes);
  }

  /// The show notes of a show's episodes, by episode.
  Future<Map<String, Episode Function(Episode)>> notes(String show) async {
    final j = await _open('$_cache/mobile/show_notes/full/$show') as Json;
    return {
      for (final n in ((j['podcast'] as Json)['episodes'] as List).cast<Json>())
        n['uuid'] as String: (e) => e.copyWith(
          notes: n['show_notes'] as String?,
          art: n['image'] as String?,
          link: n['link'] as String?,
          chapters: n['chapters_url'] as String?,
          transcripts: [
            for (final t in [
              ...?(n['transcripts'] as List?),
              ...?(n['pocket_casts_transcripts'] as List?),
            ].cast<Json>())
              TranscriptLink(t['url'] as String, t['type'] as String? ?? ''),
          ],
        ),
    };
  }

  /// `trending`, `popular` or `featured`.
  Future<List<Show>> discover(String list) async {
    final j = await _open('$_lists/$list.json') as Json;
    return [for (final p in (j['podcasts'] as List).cast<Json>()) show(p)];
  }
}

double _number(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

/// An episode in one of the account's lists, with where the user is in it.
class ListedEpisode {
  ListedEpisode(
    this.episode,
    this.showTitle,
    this.seconds,
    this.status,
    this.starred,
  );

  factory ListedEpisode.of(Json e) => ListedEpisode(
    Episode(
      id: e['uuid'] as String,
      show: (e['podcastUuid'] ?? e['podcast'] ?? '') as String,
      title: e['title'] as String? ?? '',
      url: e['url'] as String? ?? '',
      published: parseDate(e['published'] as String? ?? '') ?? DateTime(1970),
      duration: _number(e['duration']),
      size: _number(e['size']).toInt(),
      mime: (e['fileType'] ?? e['contentType'] ?? '') as String,
    ),
    e['podcastTitle'] as String? ?? '',
    _number(e['playedUpTo']),
    _number(e['playingStatus']).toInt(),
    e['starred'] as bool? ?? false,
  );

  final Episode episode;
  final String showTitle;
  final double seconds;

  /// 1 unplayed, 2 in progress, 3 played, 0 when the list does not say.
  final int status;
  final bool starred;
  bool get played => status == 3;
}
