import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../core/text.dart';
import 'api.dart';
import 'server.dart';

/// A BookOrbit server, through the part of its interface that is open to other
/// apps. What it keeps for its own apps (widgets, the notebook, the journal and
/// detailed statistics) is not asked for. See its docs/APP_ATTESTATION.md.
class BookOrbit extends BookServer {
  BookOrbit(
    super.account,
    http.Client client,
    Session session, {
    Future<void> Function(Session)? onSession,
  }) {
    api = Api(
      '${account.url}/api/v1',
      client,
      session: session,
      onSession: onSession,
      renew: (old) async => _session(
        await api.send(
          'POST',
          '/auth/refresh',
          body: {'refreshToken': old.refresh},
          signed: false,
        ) as Json,
      ),
    );
  }

  @override
  late final Api api;

  /// Signs in with a name and password. An empty [user] means that [password]
  /// is an API key, which starts with `bok_`.
  static Future<(String user, Session)> signIn(
    http.Client client,
    String url,
    String user,
    String password,
  ) async {
    final base = '$url/api/v1';
    if (user.isEmpty) {
      final session = Session(access: password);
      final j =
          await Api(base, client, session: session).get('/auth/me') as Json;
      return (j['username'] as String, session);
    }
    final j = await Api(base, client).send(
      'POST',
      '/auth/login',
      body: {
        'username': user,
        'password': password,
        // The tokens come in the answer rather than as cookies.
        'clientKind': 'native',
        'deviceLabel': 'Canto',
      },
      signed: false,
    ) as Json;
    return ((j['user'] as Json)['username'] as String, _session(j));
  }

  static Session _session(Json j) => Session(
    access: j['accessToken'] as String,
    refresh: j['refreshToken'] as String?,
    expires: DateTime.tryParse(j['accessTokenExpiresAt'] as String? ?? ''),
  );

  @override
  Future<List<ServerLibrary>> libraries() async => [
    for (final l in (await api.get('/libraries') as List).cast<Json>())
      ServerLibrary('${l['id']}', l['name'] as String),
  ];

  static const _audio = {'m4b', 'mp3', 'm4a', 'opus', 'ogg', 'flac'};

  /// Files this app opens come first, then the rest.
  static const _reads = [
    'epub', 'kepub', 'pdf', 'cbz', 'cbr', 'cb7', 'mobi', 'azw3', 'azw', //
    'fb2', 'djvu',
  ];

  @override
  Future<Catalog> books({void Function(Catalog)? onSome}) async {
    final all = <Book>[];
    final places = <String, Place>{};
    const size = 200;
    for (var page = 0, seen = 0; ; page++) {
      final j = await api.post('/books/query', {
        'sort': [
          {'field': 'addedAt', 'dir': 'desc'},
        ],
        'pagination': {'page': page, 'size': size},
      }) as Json;
      final items = (j['items'] as List).cast<Json>();
      for (final item in items) {
        if (account.hidden.contains('${item['libraryId']}')) continue;
        final book = _book(item);
        all.add(book);
        final place = _cardPlace(item, book);
        if (place != null) places[book.id] = place;
      }
      seen += items.length;
      onSome?.call(Catalog(List.of(all), places));
      if (items.length < size || seen >= (j['total'] as int)) break;
    }
    return Catalog(all, places);
  }

  Book _book(Json c) {
    Json? text;
    var audio = false;
    for (final f in (c['files'] as List? ?? const []).cast<Json>()) {
      final format = (f['format'] as String? ?? '').toLowerCase();
      if (f['role'] != 'content' && f['role'] != 'primary') continue;
      if (_audio.contains(format)) audio = true;
      if (!_reads.contains(format)) continue;
      if (text == null ||
          _reads.indexOf(format) <
              _reads.indexOf((text['format'] as String).toLowerCase())) {
        text = f;
      }
    }
    return Book(
      account: account.id,
      remote: '${c['id']}',
      library: '${c['libraryId'] ?? ''}',
      title: c['title'] as String? ?? 'Untitled',
      subtitle: c['subtitle'] as String? ?? '',
      author: (c['authors'] as List? ?? const []).join(', '),
      narrator: (c['narrators'] as List? ?? const []).join(', '),
      series: c['seriesName'] as String? ?? '',
      seriesIndex: '${c['seriesIndex'] ?? ''}',
      genres: (c['genres'] as List? ?? const []).cast<String>(),
      publisher: c['publisher'] as String? ?? '',
      year: c['publishedYear'] as int? ?? 0,
      pages: c['pageCount'] as int? ?? 0,
      language: c['language'] as String? ?? '',
      format: (text?['format'] as String?)?.toLowerCase(),
      file: text == null ? null : '${text['id']}',
      audio: audio,
      size: (text?['sizeBytes'] as num?)?.toInt() ?? 0,
      cover: c['hasCover'] == true ? '${c['coverVersion'] ?? 0}' : null,
      added: DateTime.tryParse(c['addedAt'] as String? ?? '') ?? DateTime(2000),
    );
  }

  static Place? _cardPlace(Json c, Book book) {
    final status = c['readStatus'] as Json?;
    final percent = (c['readingProgress'] as num?)?.toDouble() ?? 0;
    final finished = status?['status'] == 'read';
    if (percent <= 0 && !finished) return null;
    return Place(
      heard: book.readable ? 0 : percent / 100,
      read: book.readable ? percent / 100 : 0,
      finished: finished,
      finishedAt: DateTime.tryParse(status?['finishedAt'] as String? ?? ''),
      updated:
          DateTime.tryParse(status?['updatedAt'] as String? ?? '') ??
          DateTime(2000),
    );
  }

  /// What the cards leave out.
  Future<Json> details(Book book) async =>
      await api.get('/books/${book.remote}') as Json;

  @override
  Future<Listening> listen(Book book) async {
    final manifest =
        await api.get('/audiobooks/${book.remote}/manifest') as Json;
    final state = await api.get('/audiobooks/${book.remote}/playback-state');
    return _OrbitSession(this, book, manifest, state is Json ? state : null);
  }

  @override
  Future<Place?> place(Book book) async {
    if (book.file == null) return null;
    final j = await api.get('/books/files/${book.file}/progress') as Json;
    final read = (j['percentage'] as num? ?? 0) / 100;
    final at = DateTime.tryParse(
      (j['textUpdatedAt'] ?? j['updatedAt']) as String? ?? '',
    );
    if (read <= 0 && j['cfi'] == null) return null;
    return Place(
      read: read.toDouble(),
      cfi: j['cfi'] as String?,
      page: j['pageNumber'] as int?,
      updated: at ?? DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  /// The place in the text. The one in the audio goes through [listen], which
  /// knows the revision the server asks for.
  @override
  Future<void> savePlace(Book book, Place place) async {
    if (book.file == null || place.read <= 0) return;
    await api.post('/books/files/${book.file}/progress', {
      'source': 'text',
      'percentage': place.read * 100,
      'cfi': ?place.cfi,
      'pageNumber': ?place.page,
    });
  }

  @override
  Future<void> setFinished(Book book, bool finished) => api.patch(
    '/books/${book.remote}/status',
    {'status': finished ? 'read' : 'reading'},
  );

  @override
  CoverSource? cover(Book book, {bool large = false}) => book.cover == null
      ? null
      : CoverSource(
          'bo-${account.id}-${book.remote}-${book.cover}-${large ? 'l' : 's'}',
          '${account.url}/api/v1/books/${book.remote}/'
              '${large ? 'cover?size=display' : 'thumbnail'}',
          api.freshHeaders,
        );

  @override
  Future<(Uri, Map<String, String>)> readable(Book book) async =>
      (api.uri('/books/files/${book.file}/serve'), await api.freshHeaders());

  @override
  Future<List<Mark>> marks(Book book) async {
    final path = '/books/${book.remote}';
    return [
      if (book.readable) ...[
        for (final a
            in (await api.get('$path/annotations') as List).cast<Json>())
          if (a['cfi'] != null)
            Mark(
              id: 'bo-a${a['id']}',
              book: book.id,
              cfi: a['cfi'] as String,
              text: a['text'] as String? ?? '',
              note: a['note'] as String? ?? '',
              color: _colors.contains(a['color'])
                  ? a['color'] as String
                  : 'yellow',
              chapter: a['chapterTitle'] as String? ?? '',
              created: DateTime.parse(a['createdAt'] as String),
              remote: '${a['id']}',
            ),
        for (final b in (await api.get('$path/bookmarks') as List).cast<Json>())
          if (b['cfi'] != null)
            Mark(
              id: 'bo-b${b['id']}',
              book: book.id,
              cfi: b['cfi'] as String,
              text: b['title'] as String? ?? '',
              created: DateTime.parse(b['createdAt'] as String),
              remote: '${b['id']}',
            ),
      ],
      if (book.audio)
        for (final b in (await api.get(
          '/audiobooks/${book.remote}/bookmarks',
        ) as List).cast<Json>())
          Mark(
            id: b['id'] as String,
            book: book.id,
            seconds: (b['positionMs'] as num) / 1000,
            text: b['title'] as String? ?? '',
            note: b['note'] as String? ?? '',
            created: DateTime.parse(b['createdAt'] as String),
            remote: b['id'] as String,
          ),
    ];
  }

  static const _colors = {'yellow', 'green', 'blue', 'pink', 'purple'};

  String _markPath(Book book, Mark m) => m.isAudio
      ? '/audiobooks/${book.remote}/bookmarks'
      : '/books/${book.remote}/${m.isHighlight ? 'annotations' : 'bookmarks'}';

  @override
  Future<String?> addMark(Book book, Mark m) async {
    if (!m.isAudio && m.cfi == null) return null;
    final title = m.text.isEmpty
        ? (m.isAudio ? clock(m.seconds!) : 'Bookmark')
        : m.text;
    final j = await api.post(_markPath(book, m), {
      if (m.isAudio) ...{
        'clientId': m.id,
        'positionMs': (m.seconds! * 1000).round(),
        'title': title,
      } else if (m.isHighlight) ...{
        'cfi': m.cfi,
        'text': m.text,
        'color': m.color,
        'style': 'highlight',
        if (m.note.isNotEmpty) 'note': m.note,
        if (m.chapter.isNotEmpty) 'chapterTitle': _cut(m.chapter, 500),
        if (book.file != null) 'bookFileId': int.parse(book.file!),
      } else ...{
        'cfi': m.cfi,
        'title': _cut(title, 500),
        if (book.file != null) 'bookFileId': int.parse(book.file!),
      },
    }) as Json;
    return '${j['id']}';
  }

  static String _cut(String s, int n) => s.length > n ? s.substring(0, n) : s;

  @override
  Future<void> updateMark(Book book, Mark m) async {
    if (m.remote == null) return;
    await api.patch('${_markPath(book, m)}/${m.remote}', {
      if (m.isHighlight) ...{
        'color': m.color,
        'note': m.note.isEmpty ? null : m.note,
      } else
        'title': m.text,
    });
  }

  @override
  Future<void> removeMark(Book book, Mark m) async {
    if (m.remote == null) return;
    await api.delete('${_markPath(book, m)}/${m.remote}');
  }

  @override
  Future<List<Shelf>> shelves() async {
    final out = <Shelf>[];
    for (final c in (await api.get('/collections') as List).cast<Json>()) {
      final ids = <String>[];
      for (var page = 0; ; page++) {
        final j = await api.get('/collections/${c['id']}/books', {
          'page': page,
          'size': 100,
        }) as Json;
        final items = (j['items'] as List).cast<Json>();
        ids.addAll(items.map((b) => '${account.id}:${b['id']}'));
        if (items.length < 100) break;
      }
      out.add(_shelf(c, ids));
    }
    return out;
  }

  Shelf _shelf(Json c, List<String> books) => Shelf(
    id: '${account.id}:${c['id']}',
    name: c['name'] as String,
    account: account.id,
    remote: '${c['id']}',
    books: books,
  );

  @override
  Future<Shelf> addShelf(String name, List<Book> books) async {
    final c = await api.post('/collections', {
      'name': name,
      'icon': 'library',
    }) as Json;
    final shelf = _shelf(c, [for (final b in books) b.id]);
    await api.post('/collections/${c['id']}/books', {
      'bookIds': [for (final b in books) int.parse(b.remote)],
    });
    return shelf;
  }

  @override
  Future<void> putOnShelf(Shelf shelf, Book book, bool on) => api.send(
    on ? 'POST' : 'DELETE',
    '/collections/${shelf.remote}/books',
    body: {
      'bookIds': [int.parse(book.remote)],
    },
  );

  @override
  Future<void> logReading(
    Book book,
    DateTime from,
    Duration spent,
    Place at,
  ) async {
    if (book.file == null || spent.inSeconds < 10) return;
    await api.post('/books/files/${book.file}/sessions', {
      'sessionId': newId(),
      'startedAt': from.toUtc().toIso8601String(),
      'endedAt': from.add(spent).toUtc().toIso8601String(),
      'durationSeconds': spent.inSeconds,
      'endProgress': at.read * 100,
    });
  }
}

/// BookOrbit wants every save to name the state it follows, so that two devices
/// cannot overwrite each other unseen.
class _OrbitSession implements Listening {
  _OrbitSession(this.server, this.book, Json m, Json? state)
    : recording = _recording(server, book, m) {
    if (state != null) _take(state);
  }

  static Recording _recording(BookOrbit server, Book book, Json m) {
    final tracks = <Track>[];
    var start = 0.0;
    for (final a in (m['assets'] as List).cast<Json>()) {
      final length = ((a['durationMs'] as num?) ?? 0) / 1000;
      tracks.add(
        Track(
          url:
              '${server.api.base}/audiobooks/${book.remote}/assets/'
              '${a['assetId']}/content',
          duration: length,
          start: start,
          id: a['assetId'] as String,
          mime: a['format'] as String? ?? '',
        ),
      );
      start += length;
    }
    return Recording(
      tracks: tracks,
      revision: m['revision'] as String,
      duration: (m['totalDurationMs'] as num) / 1000,
      chapters: [
        for (final c in (m['chapters'] as List? ?? const []).cast<Json>())
          Chapter(
            c['title'] as String,
            (c['startMs'] as num) / 1000,
            (c['endMs'] as num) / 1000,
          ),
      ],
    );
  }

  final BookOrbit server;
  final Book book;
  @override
  final Recording recording;
  @override
  Place? place;
  var _revision = 0;

  void _take(Json s) {
    _revision = s['revision'] as int;
    final track = recording.tracks
        .where((t) => t.id == s['assetId'])
        .firstOrNull;
    if (track == null) return;
    final seconds = track.start + (s['positionMs'] as num) / 1000;
    place = Place(
      seconds: seconds,
      heard: (s['percentage'] as num) / 100,
      finished: s['completed'] as bool? ?? false,
      updated: DateTime.parse(s['capturedAt'] as String),
    );
  }

  @override
  Future<void> report(double seconds, double listened) async {
    final track = recording.tracks.lastWhere(
      (t) => t.start <= seconds,
      orElse: () => recording.tracks.first,
    );
    final body = {
      'assetId': track.id,
      'positionMs': ((seconds - track.start) * 1000).round(),
      'capturedAt': DateTime.now().toUtc().toIso8601String(),
      'operationId': newId(),
      'manifestRevision': recording.revision,
    };
    final path = '/audiobooks/${book.remote}/playback-state';
    try {
      _take(await server.api.put(path, {...body, 'baseRevision': _revision}));
    } on ServerException catch (e) {
      if (e.status != 409) rethrow;
      // Another device saved meanwhile. This one is playing now, so it wins.
      final now = await server.api.get(path);
      _revision = now is Json ? now['revision'] as int : 0;
      _take(await server.api.put(path, {...body, 'baseRevision': _revision}));
    }
  }

  @override
  Future<void> end(double seconds, double listened) =>
      report(seconds, listened);
}
