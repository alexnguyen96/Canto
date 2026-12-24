/// Finds an episode on YouTube and Spotify, where SponsorBlock's listeners
/// marked its sponsors: through links in its notes, the video on its own page,
/// and searches with keys of the user's own.
///
/// Ported from q2-pocket's package sponsor, see NOTICE.md.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/models.dart';
import '../../data/secrets.dart';
import '../../servers/api.dart';
import '../models.dart';
import 'sponsor.dart';

/// A video or a Spotify episode, and how long it is. 0 when that is not known.
typedef Found = ({String id, double length});

/// The user's own keys, for searching.
class SearchKeys {
  const SearchKeys({this.youtube = '', this.spotify = '', this.secret = ''});
  final String youtube;

  /// The id and the secret of a Spotify app.
  final String spotify;
  final String secret;
  bool get hasSpotify => spotify.isNotEmpty && secret.isNotEmpty;

  static const _name = 'search-keys';

  static Future<SearchKeys> read(SecretStore secrets) async {
    final text = await secrets.read(_name);
    if (text == null) return const SearchKeys();
    final j = jsonDecode(text) as Json;
    return SearchKeys(
      youtube: j['youtube'] as String? ?? '',
      spotify: j['spotify'] as String? ?? '',
      secret: j['secret'] as String? ?? '',
    );
  }

  Future<void> write(SecretStore secrets) => secrets.write(
    _name,
    youtube.isEmpty && spotify.isEmpty && secret.isEmpty
        ? null
        : jsonEncode({
            'youtube': youtube,
            'spotify': spotify,
            'secret': secret,
          }),
  );
}

class SponsorSources {
  SponsorSources(this.client, this.secrets);
  final http.Client client;
  final SecretStore? secrets;

  static const _wait = Duration(seconds: 20);

  /// The most of an episode's page that is read for its video.
  static const _page = 2 << 20;

  Future<SearchKeys> _keys() async =>
      secrets == null ? const SearchKeys() : SearchKeys.read(secrets!);

  /// Where the episode may be, the likeliest first. Each is only looked for
  /// when the ones before did not help.
  Stream<Found> on(String service, Show show, Episode e, double length) async* {
    final (videos, songs) = linksIn('${e.notes} ${e.link}');
    if (service == 'Spotify') {
      for (final id in songs.take(2)) {
        yield (id: id, length: 0);
      }
      final keys = await _keys();
      if (keys.hasSpotify) {
        if (await _tried(() => _onSpotify(keys, show, e)) case final f?) {
          yield f;
        }
      }
      return;
    }
    for (final id in videos.take(2)) {
      yield (id: id, length: 0);
    }
    final page = Uri.tryParse(e.link);
    if (videos.isEmpty && page != null && page.scheme.startsWith('http')) {
      final ids = await _tried(() => _embedded(page)) ?? const <String>[];
      for (final id in ids.take(2)) {
        yield (id: id, length: 0);
      }
    }
    final key = (await _keys()).youtube;
    if (key.isNotEmpty) {
      if (await _tried(() => _onYouTube(key, show, e, length)) case final f?) {
        yield f;
      }
    }
  }

  /// One source less is no reason to stop.
  static Future<T?> _tried<T>(Future<T?> Function() find) async {
    try {
      return await find();
    } on Exception {
      return null;
    }
  }

  Future<Json> _json(Uri url, [Map<String, String> headers = const {}]) async {
    final r = await client
        .get(url, headers: {...agentHeader, ...headers})
        .timeout(_wait);
    if (r.statusCode != 200) {
      throw ServerException('${url.host}: ${r.statusCode}');
    }
    return jsonDecode(utf8.decode(r.bodyBytes)) as Json;
  }

  static final _embeds = RegExp(
    r'youtube(?:-nocookie)?\.com/embed/([A-Za-z0-9_-]{11})',
  );

  /// The videos that a web page shows. One that it only links to may be of
  /// anything.
  Future<List<String>> _embedded(Uri page) async {
    final r = await client
        .send(http.Request('GET', page)..headers.addAll(agentHeader))
        .timeout(_wait);
    if (r.statusCode != 200) return const [];
    final bytes = <int>[];
    await for (final piece in r.stream.timeout(_wait)) {
      bytes.addAll(piece);
      if (bytes.length > _page) break;
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    return {for (final m in _embeds.allMatches(text)) m[1]!}.toList();
  }

  /// A search costs a hundredth of what a key may ask for in a day.
  Future<Found?> _onYouTube(
    String key,
    Show show,
    Episode e,
    double length,
  ) async {
    const base = 'www.googleapis.com';
    final found = await _json(
      Uri.https(base, '/youtube/v3/search', {
        'part': 'snippet',
        'type': 'video',
        'maxResults': '8',
        'q': '${show.title} ${e.title}',
        'key': key,
      }),
    );
    final ids = <String>[];
    for (final i in (found['items'] as List? ?? const []).cast<Json>()) {
      final about = i['snippet'] as Json;
      final at = DateTime.tryParse(about['publishedAt'] as String? ?? '');
      final apart = at?.difference(e.published).abs();
      if (apart != null && apart > const Duration(days: 7)) continue;
      if (alike(e.title, about['title'] as String? ?? '') >= .6) {
        ids.add((i['id'] as Json)['videoId'] as String);
      }
    }
    if (ids.isEmpty) return null;
    final details = await _json(
      Uri.https(base, '/youtube/v3/videos', {
        'part': 'contentDetails',
        'id': ids.join(','),
        'key': key,
      }),
    );
    final lengths = {
      for (final i in (details['items'] as List? ?? const []).cast<Json>())
        i['id'] as String: isoLength(
          (i['contentDetails'] as Json)['duration'] as String? ?? '',
        ),
    };
    for (final id in ids) {
      final d = lengths[id] ?? 0;
      if (d > 0 && (length <= 0 || (d - length).abs() <= .1 * length)) {
        return (id: id, length: d);
      }
    }
    return null;
  }

  String? _token;
  DateTime _until = DateTime(0);
  final _shows = <String, String?>{};

  Future<Found?> _onSpotify(SearchKeys keys, Show show, Episode e) async {
    if (_token == null || DateTime.now().isAfter(_until)) {
      final r = await client
          .post(
            Uri.https('accounts.spotify.com', '/api/token'),
            headers: {
              ...agentHeader,
              'Authorization':
                  'Basic ${base64Encode(utf8.encode('${keys.spotify}:${keys.secret}'))}',
            },
            body: {'grant_type': 'client_credentials'},
          )
          .timeout(_wait);
      if (r.statusCode != 200) return null;
      final j = jsonDecode(r.body) as Json;
      _token = j['access_token'] as String;
      _until = DateTime.now().add(
        Duration(seconds: ((j['expires_in'] as num?)?.toInt() ?? 120) - 60),
      );
    }
    final signed = {'Authorization': 'Bearer $_token'};
    const base = 'api.spotify.com';
    if (!_shows.containsKey(show.title)) {
      final j = await _json(
        Uri.https(base, '/v1/search', {
          'q': show.title,
          'type': 'show',
          'limit': '5',
          'market': 'US',
        }),
        signed,
      );
      final items = (j['shows'] as Json?)?['items'] as List? ?? const [];
      _shows[show.title] = [
        for (final s in items.whereType<Json>())
          if (alike(show.title, s['name'] as String? ?? '') >= .8)
            s['id'] as String,
      ].firstOrNull;
    }
    final id = _shows[show.title];
    if (id == null) return null;
    final j = await _json(
      Uri.https(base, '/v1/shows/$id/episodes', {
        'limit': '50',
        'market': 'US',
      }),
      signed,
    );
    for (final i in (j['items'] as List? ?? const []).whereType<Json>()) {
      final at = DateTime.tryParse('${i['release_date']}T12:00:00Z');
      final apart = at?.difference(e.published).abs();
      if (apart != null && apart > const Duration(hours: 60)) continue;
      if (alike(e.title, i['name'] as String? ?? '') >= .7) {
        return (
          id: i['id'] as String,
          length: ((i['duration_ms'] as num?) ?? 0) / 1000,
        );
      }
    }
    return null;
  }
}

final _iso = RegExp(r'^P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$');

/// Seconds of `PT1H2M3S`.
double isoLength(String s) {
  final m = _iso.firstMatch(s);
  if (m == null) return 0;
  int n(int i) => int.parse(m[i] ?? '0');
  return (n(1) * 86400 + n(2) * 3600 + n(3) * 60 + n(4)).toDouble();
}

const _filler = {
  'the', 'a', 'an', 'and', 'of', 'ep', 'episode', 'with', 'podcast', //
  'feat', 'ft', 'to', 'in', 'on',
};
final _gap = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// How alike two titles are, from 0 to 1: the words they share, of those the
/// shorter one has. With another number it is another episode.
double alike(String a, String b) {
  List<String> words(String s) => [
    for (final w in s.toLowerCase().split(_gap))
      if (w.isNotEmpty && !_filler.contains(w)) w,
  ];
  var x = words(a), y = words(b);
  if (x.isEmpty || y.isEmpty) return 0;
  if (x.length > y.length) (x, y) = (y, x);
  final all = y.toSet();
  var n = 0;
  for (final w in x) {
    if (all.contains(w)) {
      n++;
    } else if (w.startsWith(RegExp(r'\d'))) {
      return 0;
    }
  }
  return n / x.length;
}
