import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../servers/api.dart';
import 'ads/sources.dart' show alike;
import 'feed.dart';
import 'models.dart';

/// Apple's podcast directory, which needs no account.
class Directory {
  Directory(this.client);
  final http.Client client;

  Future<List<Show>> search(String term) =>
      _find('search', {'media': 'podcast', 'limit': '40', 'term': term});

  /// The most played shows in a country.
  Future<List<Show>> top({String country = 'us', int count = 40}) async {
    final j = await _get(
      Uri.parse(
        'https://rss.marketingtools.apple.com/api/v2/$country/podcasts/top/$count/podcasts.json',
      ),
    );
    final ids = [
      for (final r in ((j['feed'] as Json)['results'] as List).cast<Json>())
        r['id'] as String,
    ];
    // That list has no feed addresses; asking for the ids does.
    final shows = await _find('lookup', {
      'id': ids.join(','),
      'country': country,
    });
    return shows;
  }

  /// The same picture as large as Apple has it.
  static String large(String art) => art.contains('mzstatic.com')
      ? art.replaceFirst(
          RegExp(r'/\d+x\d+bb\.(jpg|png|webp)$'),
          '/1200x1200bb.jpg',
        )
      : art;

  /// A sharp picture of a show that is known by its name only.
  Future<String?> picture(Show s) async {
    if (s.title.isEmpty) return null;
    for (final f in await search(s.title)) {
      final same = s.feed != null && f.feed == s.feed;
      if (same ||
          alike(f.title, s.title) == 1 &&
              alike(s.title, f.title) == 1 &&
              f.title.length - s.title.length < 3 &&
              (s.author.isEmpty || alike(f.author, s.author) >= .5)) {
        return f.art == null ? null : large(f.art!);
      }
    }
    return null;
  }

  Future<List<Show>> _find(String path, Map<String, String> query) async {
    final j = await _get(Uri.https('itunes.apple.com', '/$path', query));
    return [
      for (final r in (j['results'] as List).cast<Json>())
        if ((r['feedUrl'] as String? ?? '').isNotEmpty)
          Show(
            id: hashId(r['feedUrl'] as String),
            source: ShowSource.feed,
            title: r['collectionName'] as String? ?? '',
            author: r['artistName'] as String? ?? '',
            art: r['artworkUrl600'] as String?,
            feed: r['feedUrl'] as String,
          ),
    ];
  }

  Future<Json> _get(Uri url) async {
    final http.Response r;
    try {
      r = await client.get(url, headers: agentHeader);
    } on Exception {
      throw const ServerException('The podcast directory cannot be reached.');
    }
    if (r.statusCode != 200) {
      throw ServerException(
        'The podcast directory answered ${r.statusCode}.',
        status: r.statusCode,
      );
    }
    return jsonDecode(utf8.decode(r.bodyBytes)) as Json;
  }
}
