import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:http/http.dart' as http;

import '../../core/models.dart';
import '../../core/text.dart';
import '../../data/files.dart';
import '../../data/storage.dart';
import '../../servers/api.dart';
import '../models.dart';
import 'adfree.dart';
import 'id3.dart';
import 'mp3.dart';
import 'sponsor.dart';

/// What to look for.
class AdWishes {
  const AdWishes({
    this.ads = true,
    this.sponsors = true,
    this.promos = false,
    this.secondCopy = true,
  });
  final bool ads;

  /// Sponsor reads by the hosts, and the show promoting itself.
  final bool sponsors;
  final bool promos;

  /// Fetches the episode again when the server has one with other adverts.
  final bool secondCopy;
}

class CheckedEpisode {
  const CheckedEpisode(this.report, this.cues, this.chapters);
  final AdReport report;

  /// Its transcript, timed on this copy.
  final List<Cue> cues;
  final List<Chapter> chapters;
}

/// Finds what to pass over in a downloaded episode. Nothing is cut from the
/// file: the player jumps, so places stay the same on every device.
class AdChecker {
  AdChecker(this.client, this.files, this.storage);
  final http.Client client;
  final LocalFiles files;
  final Storage storage;

  static const _library = 'ads/known', _index = 'ad-index';

  /// Episodes whose frames are kept to compare with, and how many of them one
  /// check looks at.
  static const _kept = 40, _same = 6, _other = 6;

  /// One at a time: the known adverts are read and written whole.
  Future<void> _tail = Future.value();

  Future<CheckedEpisode> check(
    Show show,
    Episode e,
    String file,
    AdWishes wishes, {
    void Function(String)? onStep,
    Cancel? cancel,
  }) {
    final job = _tail.then(
      (_) => _check(show, e, file, wishes, onStep ?? (_) {}, cancel),
    );
    _tail = job.then((_) {}, onError: (Object _) {});
    return job;
  }

  Future<CheckedEpisode> _check(
    Show show,
    Episode e,
    String file,
    AdWishes wishes,
    void Function(String) step,
    Cancel? cancel,
  ) async {
    void stop() {
      if (cancel?.isCancelled ?? false) throw const Cancelled();
    }

    step('Checking for ads');
    final used = <String>[];
    final cues = await _transcript(e);
    final opening = reads(cues);
    final index = [
      ...?(jsonDecode(await storage.read(_index) ?? '[]') as List?),
    ].cast<List>();
    final peers = <Uint32List>[];
    if (wishes.ads) {
      var same = 0, other = 0;
      for (final [from, id] in index) {
        if (id == e.id) continue;
        if (from == show.id ? same++ >= _same : other++ >= _other) continue;
        final b = await files.read('ads/$id');
        if (b != null) peers.add(Uint32List.sublistView(b));
      }
    }
    Uint32List? copy;
    if (wishes.ads && wishes.secondCopy && !kIsWeb) {
      step('Comparing with a second copy');
      try {
        copy = await _secondCopy(e.url, await _size(file), cancel);
        if (copy != null) used.add('a second copy with other ads');
      } on Cancelled {
        rethrow;
      } catch (_) {
        used.add('the second copy did not arrive');
      }
    }
    stop();
    step('Checking for ads');
    final path = await files.path(file);
    final found = await compute(
      _scan,
      _Input(
        path: path,
        bytes: path == null ? await files.read(file) : null,
        ads: wishes.ads,
        copy: copy,
        peers: peers,
        library: await files.read(_library),
        budget: e.duration,
        opens: opening.isNotEmpty && opening.first.from <= 5,
      ),
    );
    stop();
    final original = found.duration > 0 ? found.duration : e.duration;
    if (found.frames != null) {
      await files.put(_library, found.library!);
      await files.put('ads/${e.id}', Uint8List.sublistView(found.frames!));
      index
        ..removeWhere((i) => i[1] == e.id)
        ..insert(0, [show.id, e.id]);
      for (final [_, id] in index.skip(_kept)) {
        await files.remove('ads/$id');
      }
      await storage.write(_index, jsonEncode(index.take(_kept).toList()));
    }

    // The episode has two timelines: as downloaded, and without its adverts.
    final ads = found.cuts;
    final clean = ads.fold(original, (d, c) => d - c.length);
    double inFile(double t) {
      for (final c in ads) {
        if (c.from <= t) t += c.length;
      }
      return t;
    }

    final skips = <Skip>[];
    bool add(List<Segment> segments, Timeline line) {
      if (line == Timeline.none || segments.isEmpty) return false;
      for (final s in segments) {
        if (s.to - s.from < 4 || s.to - s.from > 360) continue;
        final (from, to) = line == Timeline.clean
            ? (inFile(s.from), inFile(s.to))
            : (s.from, s.to);
        final promo = s.why.startsWith('the show');
        skips.add(
          Skip(
            from,
            math.min(to, original),
            promo ? 'promo' : 'sponsor',
            s.why,
          ),
        );
      }
      return true;
    }

    Placed? placed;
    var line = Timeline.none;
    if (cues.isNotEmpty) {
      line = fit(endOf(cues), clean, original, transcript: true);
      if (line == Timeline.none) {
        placed = place(cues, [
          for (final c in ads) Slot(c.from, c.to, ad: c.kind != 'slot'),
          for (final s in found.silences) Slot(s.$1, s.$2),
        ], original);
      }
    }
    if (wishes.sponsors && original > 0) {
      step('Looking for sponsor reads');
      final notes = plain(e.notes);
      final (youtube, spotify) = linksIn('${e.notes} ${e.link}');
      for (final (service, ids) in [
        ('Spotify', spotify),
        ('YouTube', youtube),
      ]) {
        for (final id in ids.take(2)) {
          stop();
          try {
            final (segments, length) = await sponsorBlock(
              client,
              service,
              id,
              promos: wishes.promos,
            );
            if (add(segments, fit(length, clean, original))) {
              used.add('SponsorBlock');
              break;
            }
          } catch (_) {
            // One source less.
          }
        }
      }
      if (add(adChapters(found.chapters, original), Timeline.original)) {
        used.add('its chapters');
      }
      if (e.chapters != null && ads.isEmpty) {
        final named = jsonChapters(await _text(e.chapters!));
        if (add(adChapters(named, original), Timeline.original)) {
          used.add('its chapters');
        }
      }
      final listed = notesChapters(notes);
      if (listed.isNotEmpty && listed.last.from < clean) {
        var on = Timeline.clean;
        if (e.duration > 0) {
          final f = fit(e.duration, clean, original);
          if (f != Timeline.none) on = f;
        }
        if (add(adChapters(listed, clean), on)) used.add('its show notes');
      }
      if (line != Timeline.none) {
        if (add(opening, line)) used.add('its transcript');
      } else if (placed != null) {
        if (add(placed.reads, Timeline.original)) used.add('its transcript');
      }
    }
    // A source gone wrong should not take a quarter of the episode.
    final reading = _merge(skips);
    if (reading.fold(0.0, (n, s) => n + s.length) > clean / 4) {
      reading.clear();
    }
    final report = AdReport(
      skips: _merge([
        for (final c in ads) Skip(c.from, c.to, c.kind, c.why),
        ...reading,
      ]),
      sources: used,
      length: original,
      note: found.duration > 0 || !wishes.ads
          ? ''
          : 'Only MP3 files can be checked for inserted ads',
    );
    double? moved(double t) => switch (line) {
      Timeline.original => t,
      Timeline.clean => inFile(t),
      Timeline.none => placed?.at(t),
    };
    return CheckedEpisode(report, [
      for (final c in cues)
        if (moved(c.from) case final from?)
          Cue(
            from,
            math.max(from, moved(c.to) ?? from),
            c.text,
            speaker: c.speaker,
          ),
    ], chaptersOf(found.chapters, original));
  }

  /// In order, overlapping ones joined. An advert put in by the host is named
  /// before a read, since it comes first.
  static List<Skip> _merge(List<Skip> skips) {
    skips.sort((a, b) => a.from.compareTo(b.from));
    final out = <Skip>[];
    for (final s in skips) {
      if (out.isNotEmpty && s.from <= out.last.to) {
        final l = out.last;
        out.last = Skip(l.from, math.max(l.to, s.to), l.kind, l.why);
      } else {
        out.add(s);
      }
    }
    return out;
  }

  Future<String> _text(String url) async {
    try {
      final r = await client
          .get(Uri.parse(url), headers: agentHeader)
          .timeout(const Duration(seconds: 20));
      return r.statusCode == 200
          ? utf8.decode(r.bodyBytes, allowMalformed: true)
          : '';
    } catch (_) {
      return '';
    }
  }

  /// The episode's transcript, timed as its publisher has it.
  Future<List<Cue>> _transcript(Episode e) async {
    for (final t in e.transcripts) {
      if (t.type.contains('html')) continue;
      final cues = parseTranscript(await _text(t.url), t.type);
      if (cues.length > 20) return cues;
    }
    return const [];
  }

  Future<List<Cue>> transcript(Episode e) => _transcript(e);

  Future<List<Chapter>> chapters(Episode e) async => e.chapters == null
      ? const []
      : chaptersOf(jsonChapters(await _text(e.chapters!)), e.duration);

  Future<int> _size(String file) async {
    var n = 0;
    final path = await files.path(file);
    if (path == null) return (await files.read(file))?.length ?? 0;
    for (final p in piecesOf(path)) {
      n += p.length;
    }
    return n;
  }

  /// The frames of another copy, when the server sends one of another size:
  /// one byte is asked for first, which tells.
  Future<Uint32List?> _secondCopy(String url, int size, Cancel? cancel) async {
    final uri = Uri.parse(url);
    for (final agent in [
      '$userAgent (second copy)',
      '$userAgent (third copy)',
    ]) {
      final probe = await client
          .send(
            http.Request('GET', uri)
              ..headers['User-Agent'] = agent
              ..headers['Range'] = 'bytes=0-0',
          )
          .timeout(const Duration(seconds: 25));
      final total = switch (probe.statusCode) {
        206 => int.tryParse(
          (probe.headers['content-range'] ?? '').split('/').last,
        ),
        200 => probe.contentLength,
        _ => null,
      };
      await probe.stream.listen(null).cancel();
      if (total == null || total <= 0 || total == size) continue;
      final r = await open(client, uri, {'User-Agent': agent});
      final scanner = Mp3Scanner();
      await for (final piece in r.stream) {
        if (cancel?.isCancelled ?? false) throw const Cancelled();
        scanner.add(piece);
      }
      return scanner.close()?.hashes;
    }
    return null;
  }
}

/// Named times as chapters; fewer than two are none.
List<Chapter> chaptersOf(List<NamedTime> times, double length) {
  final t = [
    for (final c in times)
      if (c.title.isNotEmpty && (length <= 0 || c.from < length)) c,
  ]..sort((a, b) => a.from.compareTo(b.from));
  if (t.length < 2) return const [];
  return [
    for (var i = 0; i < t.length; i++)
      Chapter(
        t[i].title,
        t[i].from,
        i + 1 < t.length
            ? t[i + 1].from
            : math.max(length, math.max(t[i].to, t[i].from)),
      ),
  ];
}

class _Input {
  const _Input({
    this.path,
    this.bytes,
    required this.ads,
    this.copy,
    required this.peers,
    this.library,
    required this.budget,
    required this.opens,
  });
  final String? path;
  final Uint8List? bytes;
  final bool ads;
  final Uint32List? copy;
  final List<Uint32List> peers;
  final Uint8List? library;
  final double budget;
  final bool opens;
}

class _Output {
  const _Output({
    this.duration = 0,
    this.cuts = const [],
    this.silences = const [],
    this.frames,
    this.library,
    this.chapters = const [],
  });

  /// 0 when the file is not an MP3.
  final double duration;
  final List<Skip> cuts;
  final List<(double, double)> silences;
  final Uint32List? frames;
  final Uint8List? library;
  final List<NamedTime> chapters;
}

/// The heavy part, away from the screen's thread.
_Output _scan(_Input input) {
  final scanner = Mp3Scanner();
  final head = BytesBuilder(copy: false);
  var tag = -1;
  void take(Uint8List piece) {
    if (tag < 0) {
      tag =
          piece.length > 10 &&
              piece[0] == 0x49 &&
              piece[1] == 0x44 &&
              piece[2] == 0x33
          ? id3Size(piece, 0)
          : 0;
    }
    if (head.length < tag) head.add(piece);
    scanner.add(piece);
  }

  input.path == null
      ? take(input.bytes ?? Uint8List(0))
      : piecesOf(input.path!).forEach(take);
  final chapters = id3Chapters(head.takeBytes());
  final s = scanner.close();
  if (s == null) return _Output(chapters: chapters);
  if (!input.ads) return _Output(duration: s.duration, chapters: chapters);
  final library = input.library == null
      ? AdLibrary()
      : AdLibrary.read(input.library!);
  final d = detect(
    s,
    copy: input.copy,
    peers: input.peers,
    library: library,
    budget: input.budget,
    opens: input.opens,
  );
  library.learn(d.learned);
  return _Output(
    duration: s.duration,
    cuts: [
      for (final c in d.cuts)
        Skip(
          s.at(c.from),
          s.at(c.to),
          c.why == Why.empty ? 'slot' : 'ad',
          c.why.text,
        ),
    ],
    silences: [for (final p in d.silences) (s.at(p.from), s.at(p.to))],
    frames: s.hashes,
    library: library.write(),
    chapters: chapters,
  );
}
