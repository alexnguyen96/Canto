import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:canto/app.dart';
import 'package:canto/data/files.dart';
import 'package:canto/podcasts/ahead.dart';
import 'package:canto/podcasts/ads/mp3.dart';
import 'package:canto/podcasts/choices.dart';
import 'package:canto/podcasts/models.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

/// Files in a folder, as on a phone.
class FolderFiles extends MemoryFiles {
  FolderFiles(this.root);
  final Directory root;
  File _file(String name) {
    final f = File('${root.path}/$name');
    f.parent.createSync(recursive: true);
    return f;
  }

  @override
  Future<bool> has(String name) async => _file(name).existsSync();
  @override
  Future<Uint8List?> read(String name) async =>
      _file(name).existsSync() ? _file(name).readAsBytesSync() : null;
  @override
  Future<void> put(String name, Uint8List bytes) async =>
      _file(name).writeAsBytesSync(bytes);
  @override
  Future<void> remove(String name) async {
    if (_file(name).existsSync()) _file(name).deleteSync();
  }

  @override
  Future<String?> path(String name) async => _file(name).path;
  @override
  Future<String> url(String name) async => _file(name).uri.toString();
}

/// A podcast host that puts other ads into every copy. A copy's own address,
/// to which the feed's leads, always gives the same.
class Host {
  Host(this.copies, {this.parts = true, this.tag = true});
  final List<Uint8List> copies;
  final bool parts, tag;
  final asked = <String>[];

  /// Bytes after which a connection breaks, one for each that does.
  final breaks = <int>[];

  /// Lets go of one piece at a time.
  Completer<void>? gate;
  int sent = 0;

  static const piece = 4096;

  late final client = MockClient.streaming((r, _) async {
    if (!r.url.path.startsWith('/e')) {
      return http.StreamedResponse(const Stream.empty(), 404);
    }
    final range = r.headers['Range'];
    asked.add(range ?? 'all');
    final other = r.headers['User-Agent']!.contains('copy');
    final bytes = copies[other ? 1 : 0];
    var from = 0, to = bytes.length;
    if (range != null && parts) {
      final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
      from = int.parse(m[1]!);
      to = math.min(to, int.parse(m[2]!) + 1);
    }
    final fails = breaks.isEmpty || other ? null : breaks.removeAt(0);
    Stream<List<int>> body() async* {
      for (var at = from; at < to; at += piece) {
        if (!other) await gate?.future;
        if (fails != null && at - from >= fails) {
          throw const SocketException('reset');
        }
        if (!other) sent += piece;
        yield bytes.sublist(at, math.min(at + piece, to));
        await Future<void>.delayed(Duration.zero);
      }
    }

    return http.StreamedResponse(
      body(),
      range != null && parts ? 206 : 200,
      contentLength: to - from,
      headers: {
        'content-type': 'audio/mpeg',
        if (parts) 'accept-ranges': 'bytes',
        if (tag) 'etag': '"${bytes.length}"',
        if (range != null && parts)
          'content-range': 'bytes $from-${to - 1}/${bytes.length}',
      },
    );
  });
}

Uint8List file(String name) => File('test/data/$name.mp3').readAsBytesSync();

/// The episode with [ad] after its frame [at]: its bytes, and when the ad is.
(Uint8List, double, double) copyWith(String ad, int at) {
  final c = file('content'), cs = Mp3Scanner.scan(c)!;
  final a = file(ad), s = Mp3Scanner.scan(a)!;
  final whole =
      (BytesBuilder()
            ..add(c.sublist(0, cs.offsets[at]))
            ..add(Uint8List.sublistView(a, s.offsets[s.info]))
            ..add(c.sublist(cs.offsets[at])))
          .takeBytes();
  final w = Mp3Scanner.scan(whole)!;
  return (whole, w.at(at), w.at(at + s.length - s.info));
}

Future<Uint8List> gather(Stream<List<int>> s) async =>
    (BytesBuilder()..add([await for (final p in s) ...p])).takeBytes();

Future<void> until(bool Function() done) async {
  for (var i = 0; i < 1000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue);
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('canto'));
  tearDown(() => root.deleteSync(recursive: true));

  final bytes = Uint8List.fromList([
    for (var i = 0; i < 2 << 20; i++) (i * 7 + (i >> 8)) & 255,
  ]);
  Ahead ahead(Host h) =>
      Ahead(h.client, Uri.parse('https://x.example/e'), '${root.path}/part');

  test('it can be read while it arrives, from anywhere', () async {
    final h = Host([bytes]), a = ahead(h);
    await a.start();
    final early = await gather(a.read(0, 9000));
    expect(early, bytes.sublist(0, 9000));
    expect(a.isWhole, isFalse);
    // Going on from last time, the player does not wait for all before.
    const at = 1500000;
    final later = await gather(a.read(at, at + 50000));
    expect(later, bytes.sublist(at, at + 50000));
    expect(h.sent, lessThan(1 << 20));
    await a.whole;
    expect(File(a.path).readAsBytesSync(), bytes);
    // Nothing was fetched twice, but for what was on the line.
    expect(h.asked.length, 3);
    expect(h.sent, lessThan(bytes.length + 8 * Host.piece));
  });

  test('a broken connection is taken up where it broke', () async {
    final h = Host([bytes])..breaks.add(700000);
    final a = ahead(h);
    await a.start();
    await a.whole;
    expect(File(a.path).readAsBytesSync(), bytes);
    expect(h.asked, ['all', startsWith('bytes=7')]);
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('without parts, or with another copy, it ends', () async {
    final h = Host([bytes], parts: false)..breaks.add(700000);
    final a = ahead(h);
    await a.start();
    await expectLater(a.whole, throwsException);
    await expectLater(gather(a.read(0, bytes.length)), throwsException);

    final copies = [bytes], g = Host(copies)..breaks.add(700000);
    final b = ahead(g);
    await b.start();
    copies[0] = bytes.sublist(0, bytes.length - 5000);
    await expectLater(b.whole, throwsException);
  });

  group('playing', () {
    late Services app;
    late FakeEngine engine;
    late Host host;
    late double from, to;
    final episode = Episode(
      id: 'e1',
      show: 'other',
      title: 'With ads',
      url: 'https://host.example/e1.mp3',
      mime: 'audio/mpeg',
      published: DateTime(2026),
    );

    Future<void> begin({bool metered = false}) async {
      final (a, f, t) = copyWith('ad1', 150);
      final (b, _, _) = copyWith('ad2', 150);
      (from, to) = (f, t);
      host = Host([a, b]);
      engine = FakeEngine();
      app = servicesFor(
        FakeNet(),
        through: host.client,
        engine: engine,
        files: FolderFiles(root),
        device: FakeDevice()..metered = metered,
      );
      await app.load();
    }

    /// What the player gets from the address it was given.
    Future<(int, Uint8List)> hear(String url, [String? range]) async {
      final c = HttpClient();
      final r = await c.getUrl(Uri.parse(url));
      if (range != null) r.headers.set('range', range);
      final answer = await r.close();
      final got = await gather(answer);
      c.close();
      return (answer.statusCode, got);
    }

    test('inserted ads are found while it plays, and passed over', () async {
      await begin();
      await app.player.playEpisode(episode);
      final url = engine.urls.single;
      expect(url, startsWith('http://127.0.0.1:'));
      expect(app.player.playing, isTrue);
      // The very copy that is looked into.
      final (all, whole) = await hear(url);
      expect(all, 200);
      expect(whole, host.copies[0]);
      final (some, part) = await hear(url, 'bytes=100-199');
      expect(some, 206);
      expect(part, host.copies[0].sublist(100, 200));

      await until(() => app.downloads.has('stream:e1'));
      await until(() => app.player.skips.isNotEmpty);
      final ad = app.player.skips.single;
      expect(ad.piece, Piece.ad);
      expect(ad.from, closeTo(from, .1));
      expect(ad.to, closeTo(to, .1));
      // It is not shown as a download.
      expect(app.podcasts.isDownloaded('e1'), isFalse);
      expect(app.podcasts.steps, isEmpty);

      // The jump goes on in the finished file.
      engine.position = from + .1;
      app.player.tick();
      await pumpEventQueue();
      expect(engine.urls.single, endsWith('/streams/e1.mp3'));
      expect(engine.position, closeTo(to, .1));
      expect(app.player.playing, isTrue);
      expect(app.player.skipped.value, isNotNull);

      // To keep it takes no other download.
      final asked = host.asked.length;
      expect(await app.podcasts.download(episode), isTrue);
      expect(host.asked.length, asked);
      expect(app.podcasts.isDownloaded('e1'), isTrue);
      expect(app.downloads.has('stream:e1'), isFalse);
      expect(app.podcasts.report('e1')!.skips.length, 1);
      await app.player.close();
      expect(File('${root.path}/streams/e1.mp3').existsSync(), isTrue);
    });

    test('Download, while it plays, takes what the player gets', () async {
      await begin();
      host.gate = Completer();
      await app.player.playEpisode(episode);
      final kept = app.podcasts.download(episode);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(app.downloads.progress('episode:e1'), isNotNull);
      host.gate!.complete();
      expect(await kept, isTrue);
      // This copy, one byte of the other, and that one.
      expect(host.asked, ['all', 'bytes=0-0', 'all']);
      await until(() => app.player.skips.isNotEmpty);
      await app.player.close();
    });

    test('what is heard to the end goes', () async {
      await begin();
      await app.player.playEpisode(episode);
      await until(() => app.downloads.has('stream:e1'));
      app.podcasts.sweep();
      expect(app.downloads.has('stream:e1'), isTrue);
      await app.player.markPlayed();
      app.podcasts.sweep();
      await until(() => !File('${root.path}/streams/e1.mp3').existsSync());
      expect(app.downloads.has('stream:e1'), isFalse);
    });

    test('left early, nothing stays', () async {
      await begin();
      host.gate = Completer();
      await app.player.playEpisode(episode);
      await app.player.close();
      host.gate!.complete();
      await until(
        () => root
            .listSync(recursive: true)
            .whereType<File>()
            .every((f) => !f.path.contains('streams')),
      );
      expect(app.downloads.keys, isEmpty);
    });

    test('on mobile data it streams the plain way, as set', () async {
      await begin(metered: true);
      await app.player.playEpisode(episode);
      expect(engine.urls.single, episode.url);
      await app.player.close();
      app.settings.lookAhead = LookAhead.always;
      await app.player.playEpisode(episode);
      expect(engine.urls.single, startsWith('http://127.0.0.1:'));
      await app.player.close();
      app.settings.lookAhead = LookAhead.never;
      await app.player.playEpisode(episode);
      expect(engine.urls.single, episode.url);
      await app.player.close();
    });

    test('when the rest does not come, the player gets it itself', () async {
      await begin();
      host.breaks.add(8000);
      final plain = Host(host.copies, parts: false)..breaks.add(8000);
      app = servicesFor(
        FakeNet(),
        through: plain.client,
        engine: engine,
        files: FolderFiles(root),
      );
      await app.load();
      await app.player.playEpisode(episode);
      engine.position = 1;
      app.player.tick();
      await until(() => engine.urls.single == episode.url);
      expect(engine.position, 1);
      expect(app.player.playing, isTrue);
      expect(app.player.problem, isNull);
      await app.player.close();
    });
  });
}
