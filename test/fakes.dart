import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:canto/app.dart';
import 'package:canto/data/files.dart';
import 'package:canto/data/secrets.dart';
import 'package:canto/data/settings.dart';
import 'package:canto/data/storage.dart';
import 'package:canto/device/device.dart';
import 'package:canto/player/engine.dart';
import 'package:canto/podcasts/choices.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'epub_test.dart' show makeEpub;

/// Plays nothing, but says what it was told.
class FakeEngine implements AudioEngine {
  final _changes = StreamController<void>.broadcast();
  final _failures = StreamController<String>.broadcast();
  List<String> urls = [];
  double speed = 1, volume = 1;

  @override
  Stream<void> get changes => _changes.stream;
  @override
  Stream<String> get failures => _failures.stream;
  @override
  bool playing = false;
  @override
  bool loading = false;
  @override
  bool ended = false;
  @override
  int index = 0;
  @override
  double position = 0;
  @override
  double? duration;

  void changed() => _changes.add(null);
  void fail(String why) => _failures.add(why);

  @override
  bool shapes = false;
  Trim trim = Trim.off;
  bool boost = false;
  @override
  Future<void> setEffects({required Trim trim, required bool boost}) async {
    this.trim = trim;
    this.boost = boost;
  }

  @override
  Future<void> open(
    List<String> u, {
    int index = 0,
    double seconds = 0,
    bool video = false,
  }) async {
    urls = u;
    this.index = index;
    position = seconds;
    ended = false;
    changed();
  }

  @override
  Future<void> play() async {
    playing = true;
    changed();
  }

  @override
  Future<void> pause() async {
    playing = false;
    changed();
  }

  @override
  Future<void> seek(int i, double seconds) async {
    index = i;
    position = seconds;
    ended = false;
    changed();
  }

  @override
  Future<void> setSpeed(double v) async => speed = v;
  @override
  Future<void> setVolume(double v) async => volume = v;
  @override
  Future<void> stop() async {
    playing = false;
    urls = [];
    changed();
  }
}

typedef Answer = Object? Function(http.Request r, RegExpMatch m);

/// Servers in memory, answering as the real ones' source code does.
class FakeNet {
  final requests = <http.Request>[];
  final _routes = <(String, RegExp, Answer)>[];
  bool offline = false;

  void on(String method, String pattern, Answer answer) =>
      _routes.insert(0, (method, RegExp('^$pattern\$'), answer));

  late final client = MockClient((r) async {
    requests.add(r);
    if (offline) throw http.ClientException('offline');
    final url = r.url.replace(query: '').toString().replaceAll('?', '');
    for (final (method, pattern, answer) in _routes) {
      final m = method == r.method ? pattern.firstMatch(url) : null;
      if (m == null) continue;
      final a = answer(r, m);
      if (a is http.Response) return a;
      if (a is List<int> && a is Uint8List) return http.Response.bytes(a, 200);
      return http.Response.bytes(
        utf8.encode(a is String ? a : jsonEncode(a)),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.Response('{"message":"no route"}', 404);
  });

  List<http.Request> to(String method, String part) => [
    for (final r in requests)
      if (r.method == method && r.url.toString().contains(part)) r,
  ];
}

/// A phone that keeps what it was told to show.
class FakeDevice extends Device {
  final notices = <Notice>[];
  bool metered = false;
  @override
  bool get canNotify => true;
  @override
  Future<bool> askToNotify() async => true;
  @override
  Future<void> notify(List<Notice> n) async => notices.addAll(n);
  @override
  Future<bool> isMetered() async => metered;
}

Services servicesFor(
  FakeNet net, {
  FakeEngine? engine,
  MemoryStorage? disk,
  MemoryFiles? files,
  Device device = const Device(),
}) {
  // Tests run as if on Android.
  Settings.paperAtFirst = false;
  return Services(
    storage: disk ?? MemoryStorage(),
    secrets: MemorySecrets(),
    files: files ?? MemoryFiles(),
    client: net.client,
    device: device,
    engine: engine ?? FakeEngine(),
  );
}

int _ago(int days) =>
    DateTime.now().subtract(Duration(days: days)).millisecondsSinceEpoch;

typedef _B = ({
  String id,
  String title,
  String author,
  String? series,
  bool text,
  bool audio,
  int color,
});

const demoBooks = <_B>[
  (
    id: 'li1',
    title: 'Pride and Prejudice',
    author: 'Jane Austen',
    series: null,
    text: true,
    audio: true,
    color: 0xff7a1f2b,
  ),
  (
    id: 'li2',
    title: 'Moby-Dick',
    author: 'Herman Melville',
    series: null,
    text: true,
    audio: false,
    color: 0xff1f4e6b,
  ),
  (
    id: 'li3',
    title: 'The Time Machine',
    author: 'H. G. Wells',
    series: null,
    text: false,
    audio: true,
    color: 0xffc98a1b,
  ),
  (
    id: 'li4',
    title: 'A Study in Scarlet',
    author: 'Arthur Conan Doyle',
    series: 'Sherlock Holmes #1',
    text: true,
    audio: true,
    color: 0xffb3261e,
  ),
  (
    id: 'li5',
    title: 'The Sign of the Four',
    author: 'Arthur Conan Doyle',
    series: 'Sherlock Holmes #2',
    text: true,
    audio: false,
    color: 0xff2e5e3e,
  ),
  (
    id: 'li6',
    title: 'Frankenstein; or, The Modern Prometheus',
    author: 'Mary Shelley',
    series: null,
    text: true,
    audio: false,
    color: 0xff3c3a50,
  ),
  (
    id: 'li7',
    title: 'Walden',
    author: 'Henry David Thoreau',
    series: null,
    text: false,
    audio: true,
    color: 0xff5e8c61,
  ),
];

final covers = <String, Uint8List>{};

/// Draws the covers the fake server hands out.
Future<void> drawCovers() async {
  Future<void> draw(
    String id,
    String title,
    String by,
    int color,
    Size s,
  ) async {
    final rec = ui.PictureRecorder(), canvas = Canvas(rec);
    canvas.drawColor(Color(color), BlendMode.src);
    canvas.drawCircle(
      Offset(s.width * .7, s.height * .72),
      s.width * .32,
      Paint()..color = const Color(0x33ffffff),
    );
    void text(String t, double y, double size) {
      final p = TextPainter(
        text: TextSpan(
          text: t,
          style: TextStyle(
            fontFamily: 'Canto Display',
            fontSize: size,
            height: 1.1,
            color: const Color(0xffffffff),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: s.width - 48);
      p.paint(canvas, Offset(24, y));
      p.dispose();
    }

    text(title, 30, s.width * .13);
    text(by, s.height - 50, s.width * .06);
    final image = await rec.endRecording().toImage(
      s.width.toInt(),
      s.height.toInt(),
    );
    covers[id] = (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    image.dispose();
  }

  for (final b in demoBooks) {
    await draw(
      b.id,
      b.title,
      b.author,
      b.color,
      b.text ? const Size(400, 600) : const Size(400, 400),
    );
  }
  await draw(
    'show',
    'Night Reading',
    'Canto Radio',
    0xff274690,
    const Size(400, 400),
  );
  await draw(
    'show2',
    'Field Notes',
    'The Meadow',
    0xff6b7f2a,
    const Size(400, 400),
  );
  await draw(
    'show3',
    'Slow Engines',
    'M. Okafor',
    0xffa8481f,
    const Size(400, 400),
  );
}

const _lorem =
    'It is a truth universally acknowledged, that a single man in possession '
    'of a good fortune, must be in want of a wife. However little known the '
    'feelings or views of such a man may be on his first entering a '
    'neighbourhood, this truth is so well fixed in the minds of the '
    'surrounding families, that he is considered as the rightful property of '
    'some one or other of their daughters. ';

Uint8List demoEpub() => makeEpub([
  for (var c = 1; c <= 6; c++)
    '<body><h2>Chapter $c</h2>${[for (var p = 0; p < 24; p++) '<p>${_lorem.substring(0, 180 + (p * 53) % 200)}</p>'].join()}</body>',
]);

/// An Audiobookshelf with a small library.
void addAudiobookshelf(FakeNet net, [String base = 'https://abs.example']) {
  Map<String, Object?> item(_B b) => {
    'id': b.id,
    'libraryId': 'lib1',
    'addedAt': _ago(b.id == 'li6' ? 2 : 90),
    'updatedAt': 1,
    'mediaType': 'book',
    'media': {
      'metadata': {
        'title': b.title,
        'subtitle': null,
        'authorName': b.author,
        'narratorName': b.audio ? 'Karen Savage' : '',
        'seriesName': b.series ?? '',
        'genres': ['Classics'],
        'publishedYear': '1813',
        'publisher': 'T. Egerton',
        'description': '<p>$_lorem</p><p>$_lorem</p>',
        'language': 'English',
      },
      'coverPath': '/covers/${b.id}.jpg',
      'numTracks': b.audio ? 2 : 0,
      'duration': b.audio ? 42000.5 : 0,
      'size': 700000,
      if (b.text) 'ebookFormat': 'epub',
    },
  };
  Map<String, Object?> progress(
    String id,
    double seconds,
    double read, {
    bool done = false,
    int days = 1,
  }) => {
    'id': 'p-$id',
    'libraryItemId': id,
    'episodeId': null,
    'duration': 42000.5,
    'progress': seconds / 42000.5,
    'currentTime': seconds,
    'isFinished': done,
    'ebookLocation': null,
    'ebookProgress': read,
    'lastUpdate': _ago(days),
    'finishedAt': done ? _ago(days) : null,
  };
  net
    ..on('POST', '$base/login', (r, _) {
      final j = jsonDecode(r.body) as Map;
      return j['password'] == 'right'
          ? {
              'user': {
                'username': j['username'],
                'accessToken': 'access-1',
                'refreshToken': 'refresh-1',
              },
            }
          : http.Response('Unauthorized', 401);
    })
    ..on(
      'POST',
      '$base/auth/refresh',
      (r, _) => r.headers['x-refresh-token'] == 'refresh-1'
          ? {
              'user': {
                'username': 'root',
                'accessToken': 'access-2',
                'refreshToken': 'refresh-2',
              },
            }
          : http.Response('{}', 401),
    )
    ..on(
      'GET',
      '$base/api/libraries',
      (_, _) => {
        'libraries': [
          {'id': 'lib1', 'name': 'Books', 'mediaType': 'book'},
          {'id': 'lib2', 'name': 'Podcasts', 'mediaType': 'podcast'},
        ],
      },
    )
    ..on(
      'GET',
      '$base/api/libraries/lib1/items',
      (_, _) => {
        'results': [for (final b in demoBooks) item(b)],
        'total': demoBooks.length,
      },
    )
    ..on('GET', '$base/api/libraries/lib2/items', (_, _) => {'results': []})
    ..on(
      'GET',
      '$base/api/me',
      (_, _) => {
        'username': 'root',
        'mediaProgress': [
          progress('li1', 15200, .31),
          progress('li3', 8000, 0, days: 2),
          progress('li2', 0, .64, days: 3),
          progress('li7', 42000, 0, done: true, days: 1),
        ],
        'bookmarks': [
          {
            'libraryItemId': 'li1',
            'time': 1234,
            'title': 'The first ball',
            'createdAt': _ago(4),
          },
        ],
      },
    )
    ..on('GET', '$base/api/me/progress/.*', (_, _) => http.Response('', 404))
    ..on('PATCH', '$base/api/me/progress/.*', (_, _) => 'OK')
    ..on(
      'GET',
      '$base/api/collections',
      (_, _) => {
        'collections': [
          {
            'id': 'c1',
            'name': 'Rainy days',
            'books': [
              {'id': 'li6'},
              {'id': 'li4'},
            ],
          },
        ],
      },
    )
    ..on(
      'GET',
      '$base/api/playlists',
      (_, _) => {
        'playlists': [
          {
            'id': 'l1',
            'libraryId': 'lib1',
            'name': 'On the train',
            'items': [
              {'libraryItemId': 'li3'},
              {'libraryItemId': 'li7'},
            ],
          },
        ],
      },
    )
    ..on(
      'GET',
      '$base/api/items/(\\w+)/cover',
      (_, m) => covers[m[1]] ?? http.Response('', 404),
    )
    ..on('GET', '$base/api/items/\\w+/ebook', (_, _) => demoEpub())
    ..on(
      'POST',
      '$base/api/items/(\\w+)/play',
      (_, m) => {
        'id': 'session-${m[1]}',
        'currentTime': m[1] == 'li1' ? 15200 : 0,
        'duration': 42000.5,
        'audioTracks': [
          {
            'index': 1,
            'startOffset': 0,
            'duration': 21000.5,
            'contentUrl': '/public/session/session-${m[1]}/track/1',
            'mimeType': 'audio/mpeg',
          },
          {
            'index': 2,
            'startOffset': 21000.5,
            'duration': 21000,
            'contentUrl': '/public/session/session-${m[1]}/track/2',
            'mimeType': 'audio/mpeg',
          },
        ],
        'chapters': [
          for (var i = 0; i < 20; i++)
            {
              'id': i,
              'title': 'Chapter ${i + 1}',
              'start': i * 2100,
              'end': (i + 1) * 2100,
            },
        ],
      },
    )
    ..on('POST', '$base/api/session/.*/(sync|close)', (_, _) => 'OK')
    ..on('POST', '$base/api/me/item/.*/bookmark', (_, _) => {'time': 1});
}

/// A feed with a few episodes, and the directory that finds it.
void addPodcasts(FakeNet net) {
  String feed(String title, String by, String art) {
    String date(int days) {
      final d = DateTime.now().toUtc().subtract(Duration(days: days));
      const m = [
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', //
        'Oct', 'Nov', 'Dec',
      ];
      return '${'${d.day}'.padLeft(2, '0')} ${m[d.month - 1]} ${d.year} '
          '08:00:00 GMT';
    }

    const names = [
      'What the lamp saw',
      'Letters nobody sent, with a very long title that needs two lines',
      'The library at the end of the line',
      'On reading slowly',
      'A map of quiet places',
    ];
    return '<?xml version="1.0"?><rss version="2.0" '
        'xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>'
        '<title>$title</title><itunes:author>$by</itunes:author>'
        '<description>Stories to end the day with, read by people who '
        'like to take their time. New ones every week.</description>'
        '<itunes:image href="https://art.example/$art.png"/>'
        '${[for (final (i, n) in names.indexed) '<item><title>$n</title>'
              '<guid>$art-$i</guid><pubDate>${date(i * 6)}</pubDate>'
              '<itunes:duration>${24 + i * 7}:30</itunes:duration>'
              '<enclosure url="https://cdn.example/$art-$i.mp3" length="9000000" type="audio/mpeg"/>'
              '<description><![CDATA[<p>Tonight: $n.</p><p>00:00 The lamp is lit</p><p>02:10 The first letter</p><p>14:05 An answer</p><p>More at https://night.example/$i.</p>]]></description></item>'].join()}</channel></rss>';
  }

  net
    ..on('GET', 'https://art.example/(\\w+)\\.png', (_, m) => covers[m[1]])
    ..on(
      'GET',
      'https://feeds.example/night',
      (_, _) => feed('Night Reading', 'Canto Radio', 'show'),
    )
    ..on(
      'GET',
      'https://feeds.example/field',
      (_, _) => feed('Field Notes', 'The Meadow', 'show2'),
    )
    ..on(
      'GET',
      'https://feeds.example/slow',
      (_, _) => feed('Slow Engines', 'M. Okafor', 'show3'),
    )
    ..on(
      'GET',
      'https://itunes.apple.com/(search|lookup)',
      (_, _) => {
        'results': [
          for (final (t, by, f, a) in const [
            ('Night Reading', 'Canto Radio', 'night', 'show'),
            ('Field Notes', 'The Meadow', 'field', 'show2'),
            ('Slow Engines', 'M. Okafor', 'slow', 'show3'),
          ])
            {
              'collectionName': t,
              'artistName': by,
              'feedUrl': 'https://feeds.example/$f',
              'artworkUrl600': 'https://art.example/$a.png',
            },
        ],
      },
    )
    ..on(
      'GET',
      'https://rss.marketingtools.apple.com/.*',
      (_, _) => {
        'feed': {
          'results': [
            {'id': '1'},
            {'id': '2'},
            {'id': '3'},
          ],
        },
      },
    )
    ..on(
      'GET',
      'https://static.pocketcasts.com/discover/images/webp/\\d+/(\\w+).webp',
      (_, m) => covers[m[1]],
    )
    ..on(
      'GET',
      'https://static.pocketcasts.com/discover/ios/content_v2.json',
      (_, _) => {
        'regions': {
          'us': {'name': 'United States', 'code': 'us'},
          'vn': {'name': 'Vietnam', 'code': 'vn'},
        },
        'default_region_code': 'us',
        'layout': [
          {
            'type': 'categories',
            'source': 'https://lists.pocketcasts.com/categories.json',
          },
          for (final (title, style, open, sponsored) in const [
            ('Featured', 'carousel', 'plain_list', false),
            ('Paid For', 'single_podcast', 'plain_list', true),
            ('Trending', 'small_list', 'ranked_list', false),
            ('Quiet Evenings', 'large_list', 'plain_list', false),
            ('Popular in [regionName]', 'small_list', 'ranked_list', false),
          ])
            {
              'type': 'podcast_list',
              'title': title,
              'summary_style': style,
              'expanded_style': open,
              'sponsored': sponsored,
              'source': 'https://lists.pocketcasts.com/some-[regionCode].json',
              'regions': ['us', 'vn'],
            },
        ],
      },
    )
    ..on(
      'GET',
      'https://lists.pocketcasts.com/categories.json',
      (_, _) => [
        for (final (i, n) in const [
          'Arts', 'Business', 'Comedy', 'History', 'Science', 'Fiction', //
        ].indexed)
          {
            'id': i,
            'name': n,
            'source': 'https://lists.pocketcasts.com/some-[regionCode].json',
          },
      ],
    )
    ..on(
      'GET',
      'https://lists.pocketcasts.com/some-us.json',
      (_, _) => {
        'title': 'Some',
        'description': 'Shows to end the day with.',
        'podcasts': [
          for (final (i, n) in const [
            'Night Reading', 'Field Notes', 'Slow Engines', 'The Long Way', //
            'Two Lamps', 'Paper Birds', 'Low Tide', 'A Room of Maps',
          ].indexed)
            {
              'uuid': const ['show', 'show2', 'show3'][i % 3],
              'title': n,
              'author': 'Canto Radio',
            },
        ],
      },
    );
}
