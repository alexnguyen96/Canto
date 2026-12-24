import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../core/models.dart';
import 'api.dart';
import 'audiobookshelf.dart';
import 'bookorbit.dart';

/// Everything about a book that someone can correct.
class Details {
  const Details({
    this.title = '',
    this.subtitle = '',
    this.authors = const [],
    this.narrators = const [],
    this.series = '',
    this.seriesIndex = '',
    this.description = '',
    this.publisher = '',
    this.year = '',
    this.language = '',
    this.genres = const [],
    this.tags = const [],
    this.isbn = '',
    this.asin = '',
  });

  final String title;
  final String subtitle;
  final List<String> authors;
  final List<String> narrators;
  final String series;
  final String seriesIndex;
  final String description;
  final String publisher;
  final String year;
  final String language;
  final List<String> genres;
  final List<String> tags;
  final String isbn;
  final String asin;

  /// [found] where it says something, and this where it does not.
  Details filled(Details found) {
    String text(String a, String b) => b.isEmpty ? a : b;
    List<String> list(List<String> a, List<String> b) => b.isEmpty ? a : b;
    return Details(
      title: text(title, found.title),
      subtitle: text(subtitle, found.subtitle),
      authors: list(authors, found.authors),
      narrators: list(narrators, found.narrators),
      series: text(series, found.series),
      seriesIndex: found.series.isEmpty ? seriesIndex : found.seriesIndex,
      description: text(description, found.description),
      publisher: text(publisher, found.publisher),
      year: text(year, found.year),
      language: text(language, found.language),
      genres: list(genres, found.genres),
      tags: list(tags, found.tags),
      isbn: text(isbn, found.isbn),
      asin: text(asin, found.asin),
    );
  }
}

/// A book as a shop or catalogue describes it.
class Match {
  const Match(this.details, {this.source = '', this.cover, this.seconds = 0});
  final Details details;
  final String source;
  final String? cover;
  final double seconds;
}

/// What the server lets this account do.
class Rights {
  const Rights({this.edit = false, this.delete = false, this.send = false});
  final bool edit;
  final bool delete;

  /// Sending a book to an e-reader by mail.
  final bool send;
}

/// Changing the books on a server, rather than one's own place in them.
abstract class Desk {
  Rights? _rights;

  /// Asked for once in a while the app is open.
  Future<Rights> rights() async => _rights ??= await askRights();
  Rights get known => _rights ?? const Rights();
  Future<Rights> askRights();

  Future<Details> details(Book b);

  /// Saves what is different between the two.
  Future<void> save(Book b, Details was, Details now);

  /// Where the server can look books up: its name for it, and ours.
  Future<List<(String, String)>> sources();
  Future<List<Match>> find(Book b, String source, String title, String author);

  /// Has the server fetch a cover, and says how the new picture is known.
  Future<String> useCover(Book b, String url);

  /// The chapters without starting to play, which the servers would count.
  Future<List<Chapter>> chapters(Book b);
  Future<void> saveChapters(Book b, List<Chapter> chapters);
  Future<List<Chapter>> findChapters(Book b, String asin, String region);

  /// Books like this one, by the server's names, or null when it cannot tell.
  Future<List<String>?> similar(Book b);

  Future<void> delete(Book b, {required bool files});

  /// E-readers and people a book can be mailed to.
  Future<List<(String, String)>> readers();
  Future<void> sendTo(Book b, String reader);

  /// Whether the server can leave the files when it forgets a book.
  bool get canKeepFiles;
}

List<String> _strings(Object? v) => [
  if (v is List)
    for (final x in v)
      if (x is String) x else if (x is Json && x['name'] is String) x['name'],
];

String _text(Object? v) => v == null ? '' : '$v';

bool _same(List<String> a, List<String> b) => a.join('\n') == b.join('\n');

class AbsDesk extends Desk {
  AbsDesk(this.server);
  final Audiobookshelf server;
  Api get _api => server.api;
  static String _item(Book b) => '/api/items/${b.remote}';

  @override
  bool get canKeepFiles => true;

  @override
  Future<Rights> askRights() async {
    final j = await _api.post('/api/authorize') as Json;
    final can = (j['user'] as Json)['permissions'] as Json? ?? const {};
    return Rights(
      edit: can['update'] == true,
      delete: can['delete'] == true,
      send: (j['ereaderDevices'] as List? ?? const []).isNotEmpty,
    );
  }

  @override
  Future<Details> details(Book b) async {
    final media = (await server.item(b.remote))['media'] as Json;
    final m = media['metadata'] as Json;
    final series = (m['series'] as List? ?? const []).cast<Json>().firstOrNull;
    return Details(
      title: _text(m['title']),
      subtitle: _text(m['subtitle']),
      authors: _strings(m['authors']),
      narrators: _strings(m['narrators']),
      series: _text(series?['name']),
      seriesIndex: _text(series?['sequence']),
      description: _text(m['description']),
      publisher: _text(m['publisher']),
      year: _text(m['publishedYear']),
      language: _text(m['language']),
      genres: _strings(m['genres']),
      tags: _strings(media['tags']),
      isbn: _text(m['isbn']),
      asin: _text(m['asin']),
    );
  }

  @override
  Future<void> save(Book b, Details was, Details now) async {
    List<Json>? series;
    if (was.series != now.series || was.seriesIndex != now.seriesIndex) {
      // A book can be in more series than the one that is shown.
      final m = ((await server.item(b.remote))['media'] as Json)['metadata'];
      final all = ((m as Json)['series'] as List? ?? const []).cast<Json>();
      series = [
        if (now.series.isNotEmpty)
          {'name': now.series, 'sequence': now.seriesIndex},
        for (final s in all.skip(1))
          {'name': s['name'], 'sequence': s['sequence']},
      ];
    }
    String? text(String a, String b) => a == b ? null : b;
    await _api.patch('${_item(b)}/media', {
      'metadata': {
        'title': ?text(was.title, now.title),
        'subtitle': ?text(was.subtitle, now.subtitle),
        if (!_same(was.authors, now.authors))
          'authors': [
            for (final a in now.authors) {'name': a},
          ],
        if (!_same(was.narrators, now.narrators)) 'narrators': now.narrators,
        'series': ?series,
        'description': ?text(was.description, now.description),
        'publisher': ?text(was.publisher, now.publisher),
        'publishedYear': ?text(was.year, now.year),
        'language': ?text(was.language, now.language),
        if (!_same(was.genres, now.genres)) 'genres': now.genres,
        'isbn': ?text(was.isbn, now.isbn),
        'asin': ?text(was.asin, now.asin),
      },
      if (!_same(was.tags, now.tags)) 'tags': now.tags,
    });
  }

  @override
  Future<List<(String, String)>> sources() async {
    try {
      final j = await _api.get('/api/search/providers') as Json;
      return [
        for (final p
            in ((j['providers'] as Json)['books'] as List).cast<Json>())
          (p['value'] as String, p['text'] as String),
      ];
    } on ServerException catch (e) {
      if (e.status != 404) rethrow;
      // Servers before 2.31 do not say.
      return const [
        ('audible', 'Audible.com'),
        ('google', 'Google Books'),
        ('openlibrary', 'Open Library'),
        ('itunes', 'iTunes'),
      ];
    }
  }

  @override
  Future<List<Match>> find(
    Book b,
    String source,
    String title,
    String author,
  ) async {
    final found = await _api.get('/api/search/books', {
      'title': title,
      'author': author,
      'provider': source,
      'id': b.remote,
    }) as List;
    return [
      for (final j in found.cast<Json>())
        Match(
          Details(
            title: _text(j['title']),
            subtitle: _text(j['subtitle']),
            authors: _split(j['author']),
            narrators: _split(j['narrator']),
            series: _text(
              (j['series'] as List?)?.cast<Json>().firstOrNull?['series'],
            ),
            seriesIndex: _text(
              (j['series'] as List?)?.cast<Json>().firstOrNull?['sequence'],
            ),
            description: _text(j['descriptionPlain'] ?? j['description']),
            publisher: _text(j['publisher']),
            year: _text(j['publishedYear']),
            language: _text(j['language']),
            genres: _strings(j['genres']),
            isbn: _text(j['isbn']),
            asin: _text(j['asin']),
          ),
          cover: j['cover'] as String?,
          seconds: (j['duration'] as num? ?? 0) * 60.0,
        ),
    ];
  }

  static List<String> _split(Object? names) => [
    if (names is String)
      for (final n in names.split(','))
        if (n.trim().isNotEmpty) n.trim(),
  ];

  @override
  Future<String> useCover(Book b, String url) async {
    await _api.post('${_item(b)}/cover', {'url': url});
    return '${(await server.item(b.remote))['updatedAt']}';
  }

  @override
  Future<List<Chapter>> chapters(Book b) async {
    final media = (await server.item(b.remote))['media'] as Json;
    return [
      for (final c in (media['chapters'] as List? ?? const []).cast<Json>())
        Chapter(
          _text(c['title']),
          (c['start'] as num).toDouble(),
          (c['end'] as num).toDouble(),
        ),
    ];
  }

  @override
  Future<void> saveChapters(Book b, List<Chapter> chapters) =>
      _api.post('${_item(b)}/chapters', {
        'chapters': [
          for (final (i, c) in chapters.indexed)
            {'id': i, 'title': c.title, 'start': c.start, 'end': c.end},
        ],
      });

  @override
  Future<List<Chapter>> findChapters(Book b, String asin, String region) async {
    final j = await _api.get('/api/search/chapters', {
      'asin': asin,
      'region': region,
    }) as Json;
    if (j['error'] case final String e) throw ServerException(e, status: 404);
    return [
      for (final c in (j['chapters'] as List).cast<Json>())
        Chapter(
          _text(c['title']),
          (c['startOffsetMs'] as num) / 1000,
          ((c['startOffsetMs'] as num) + (c['lengthMs'] as num? ?? 0)) / 1000,
        ),
    ];
  }

  @override
  Future<List<String>?> similar(Book b) async => null;

  @override
  Future<void> delete(Book b, {required bool files}) =>
      _api.delete('${_item(b)}${files ? '?hard=1' : ''}');

  @override
  Future<List<(String, String)>> readers() async {
    final j = await _api.post('/api/authorize') as Json;
    return [
      for (final d in (j['ereaderDevices'] as List? ?? const []).cast<Json>())
        (d['name'] as String, d['name'] as String),
    ];
  }

  @override
  Future<void> sendTo(Book b, String reader) => _api.post(
    '/api/emails/send-ebook-to-device',
    {'libraryItemId': b.remote, 'deviceName': reader},
  );
}

class OrbitDesk extends Desk {
  OrbitDesk(this.server);
  final BookOrbit server;
  Api get _api => server.api;
  static String _book(Book b) => '/books/${b.remote}';

  @override
  bool get canKeepFiles => false;

  @override
  Future<Rights> askRights() async {
    final me = await _api.get('/auth/me') as Json;
    final can = _strings(me['permissions']);
    bool may(String p) =>
        me['isSuperuser'] == true || can.contains('*') || can.contains(p);
    return Rights(
      edit: may('library_edit_metadata'),
      delete: may('library_delete_books'),
      send: may('email_send'),
    );
  }

  @override
  Future<Details> details(Book b) async {
    final j = await server.details(b);
    return Details(
      title: _text(j['title']),
      subtitle: _text(j['subtitle']),
      authors: _strings(j['authors']),
      narrators: _strings((j['audioMetadata'] as Json?)?['narrators']),
      series: _text(j['seriesName']),
      seriesIndex: _text(j['seriesIndex']),
      description: _text(j['description']),
      publisher: _text(j['publisher']),
      year: _text(j['publishedYear']),
      language: _text(j['language']),
      genres: _strings(j['genres']),
      tags: _strings(j['tags']),
      isbn: _text(j['isbn13'] ?? j['isbn10']),
      asin: _text((j['providerIds'] as Json?)?['audible']),
    );
  }

  @override
  Future<void> save(Book b, Details was, Details now) {
    // An empty field clears it, which the server wants to hear as null.
    Object? or(String v) => v.isEmpty ? null : v;
    final isbn = now.isbn.replaceAll(RegExp('[^0-9Xx]'), '');
    return _api.patch('${_book(b)}/metadata', {
      if (was.title != now.title) 'title': now.title,
      if (was.subtitle != now.subtitle) 'subtitle': or(now.subtitle),
      if (!_same(was.authors, now.authors)) 'authors': now.authors,
      if (was.series != now.series || was.seriesIndex != now.seriesIndex) ...{
        'seriesName': or(now.series),
        'seriesIndex': now.series.isEmpty ? null : or(now.seriesIndex),
      },
      if (was.description != now.description)
        'description': or(now.description),
      if (was.publisher != now.publisher) 'publisher': or(now.publisher),
      if (was.year != now.year) 'publishedYear': int.tryParse(now.year),
      if (was.language != now.language) 'language': or(now.language),
      if (!_same(was.genres, now.genres)) 'genres': now.genres,
      if (!_same(was.tags, now.tags)) 'tags': now.tags,
      if (was.isbn != now.isbn)
        isbn.length == 10 ? 'isbn10' : 'isbn13': or(isbn),
      if (was.asin != now.asin) 'audibleId': or(now.asin),
      if (!_same(was.narrators, now.narrators))
        'audioMetadata': {'narrators': now.narrators},
    });
  }

  @override
  Future<List<(String, String)>> sources() async => [
    ('', 'All'),
    for (final p
        in (await _api.get('/metadata-fetch/providers') as List).cast<Json>())
      (p['key'] as String, p['label'] as String),
  ];

  /// The server sends what it finds as it finds it. This waits for the end.
  @override
  Future<List<Match>> find(
    Book b,
    String source,
    String title,
    String author,
  ) async {
    final request =
        http.Request(
            'GET',
            _api.uri('/metadata-fetch/stream', {
              'title': title,
              if (author.isNotEmpty) 'author': author,
              'bookId': b.remote,
              if (source.isNotEmpty) 'providers': source,
            }),
          )
          ..headers.addAll(await _api.freshHeaders())
          ..headers['Accept'] = 'text/event-stream';
    final http.StreamedResponse answer;
    try {
      answer = await _api.client
          .send(request)
          .timeout(const Duration(seconds: 25));
    } on Exception {
      throw const ServerException('The server cannot be reached.');
    }
    if (answer.statusCode != 200) {
      throw ServerException(
        'The server does not look books up for this account.',
        status: answer.statusCode,
      );
    }
    final found = <Match>[];
    var event = '';
    final lines = answer.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(const Duration(seconds: 40), onTimeout: (s) => s.close());
    await for (final line in lines) {
      if (line.isEmpty) event = '';
      if (line.startsWith('event:')) event = line.substring(6).trim();
      if (!line.startsWith('data:')) continue;
      final Object? j;
      try {
        j = jsonDecode(line.substring(5));
      } on FormatException {
        continue;
      }
      // Reports about the sources come along under a name of their own.
      if (j is! Json || j['title'] is! String) continue;
      if (event.isNotEmpty && event != 'message') continue;
      found.add(_match(j));
    }
    return found;
  }

  static Match _match(Json j) => Match(
    Details(
      title: _text(j['title']),
      subtitle: _text(j['subtitle']),
      authors: _strings(j['authors']),
      narrators: _strings(j['narrators']),
      series: _text(j['seriesName']),
      seriesIndex: _text(j['seriesIndex']),
      description: _text(j['description']),
      publisher: _text(j['publisher']),
      year: _text(j['publishedYear']),
      language: _text(j['language']),
      genres: _strings(j['genres']),
      isbn: _text(j['isbn13'] ?? j['isbn10']),
      asin: _text(j['audibleId']),
    ),
    source: _text(j['provider']),
    cover: j['coverUrl'] as String?,
    seconds: (j['durationSeconds'] as num?)?.toDouble() ?? 0,
  );

  @override
  Future<String> useCover(Book b, String url) async {
    await _api.post('${_book(b)}/cover/from-url', {'url': url});
    return '${(await server.details(b))['coverVersion']}';
  }

  @override
  Future<List<Chapter>> chapters(Book b) async {
    final j = await _api.get('${_book(b)}/chapters') as Json;
    return _chapters(j, (j['totalDurationMs'] as num? ?? 0) / 1000);
  }

  /// They are sent with their starts only.
  static List<Chapter> _chapters(Json j, double end) {
    final all = (j['chapters'] as List? ?? const []).cast<Json>();
    final starts = [for (final c in all) (c['startMs'] as num) / 1000];
    return [
      for (final (i, c) in all.indexed)
        Chapter(
          _text(c['title']),
          starts[i],
          i + 1 < all.length ? starts[i + 1] : math.max(end, starts[i]),
        ),
    ];
  }

  @override
  Future<void> saveChapters(Book b, List<Chapter> chapters) async {
    final now = await _api.get('${_book(b)}/chapters') as Json;
    await _api.put('${_book(b)}/chapters', {
      'baseRevision': now['revision'],
      'chapters': [
        for (final c in chapters)
          {'title': c.title, 'startMs': (c.start * 1000).round()},
      ],
    });
  }

  @override
  Future<List<Chapter>> findChapters(Book b, String asin, String region) async {
    final j = await _api.get('${_book(b)}/chapters/lookup', {
      'asin': asin,
      'region': region,
    }) as Json;
    return _chapters(j, (j['totalDurationMs'] as num? ?? 0) / 1000);
  }

  @override
  Future<List<String>?> similar(Book b) async => [
    for (final j
        in (await _api.get('${_book(b)}/recommendations') as List).cast<Json>())
      '${b.account}:${j['id']}',
  ];

  @override
  Future<void> delete(Book b, {required bool files}) => _api.delete('/books', {
    'bookIds': [int.parse(b.remote)],
  });

  @override
  Future<List<(String, String)>> readers() async => [
    for (final r in (await _api.get('/email/recipients') as List).cast<Json>())
      ('${r['id']}', _text(r['name'] ?? r['email'])),
  ];

  @override
  Future<void> sendTo(Book b, String reader) => _api.post('/email/send', {
    'bookIds': [int.parse(b.remote)],
    'recipientIds': [int.parse(reader)],
  });
}
