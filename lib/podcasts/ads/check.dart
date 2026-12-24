import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:http/http.dart' as http;

import '../../core/models.dart';
import '../../core/text.dart';
import '../../data/files.dart';
import '../../data/secrets.dart';
import '../../data/storage.dart';
import '../../servers/api.dart';
import '../choices.dart' show Piece;
import '../models.dart';
import 'adfree.dart';
import 'id3.dart';
import 'mp3.dart';
import 'sources.dart';
import 'sponsor.dart';

/// What to look for.
class AdWishes {
  const AdWishes({
    this.ads = true,
    this.sponsors = true,
    this.secondCopy = true,
  });
  final bool ads;

  /// Sponsor reads by the hosts, and whatever else SponsorBlock knows.
  final bool sponsors;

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
  AdChecker(this.client, this.files, this.storage, [SecretStore? secrets])
    : sources = SponsorSources(client, secrets);
  final SponsorSources sources;
  final http.Client client;
  final LocalFiles files;
  final Storage storage;

  static const _library = 'ads/known', _index = 'ad-index';

  /// The bytes a first look takes: about five minutes.
  static const beginning = 5 << 20;

  /// Episodes whose frames are kept to compare with, and how many of them one
  /// check looks at.
  static const _kept = 40, _same = 6, _other = 6;

  /// One at a time: the known adverts are read and written whole.
  Future<void> _tail = Future.value();

  /// The frames of [other] are fetched here if nobody has done it yet.
  Future<CheckedEpisode> check(
    Show show,
    Episode e,
    String file,
    AdWishes wishes, {
    void Function(String)? onStep,
    Cancel? cancel,
    Future<Uint32List?>? other,
  }) {
    final job = _tail.then(
      (_) => _check(show, e, file, wishes, onStep ?? (_) {}, cancel, other),
    );
    _tail = job.then((_) {}, onError: (Object _) {});
    return job;
  }

  Future<List<List>> _seen() async =>
      [...?(jsonDecode(await storage.read(_index) ?? '[]') as List?)]
          .cast<List>();

  /// The frames of other episodes, of the same show and of others.
  Future<List<Uint32List>> _peers(
    Show show,
    Episode e,
    List<List> index,
  ) async {
    final peers = <Uint32List>[];
    var same = 0, other = 0;
    for (final [from, id] in index) {
      if (id == e.id) continue;
      if (from == show.id ? same++ >= _same : other++ >= _other) continue;
      final b = await files.read('ads/$id');
      if (b != null) peers.add(Uint32List.sublistView(b));
    }
    return peers;
  }

  /// The inserted ads in the [beginning] of an episode that is still on its
  /// way to the file at [path], with as much of [other], a second copy.
  Future<List<Skip>> glimpse(
    Show show,
    Episode e,
    String path,
    Uint8List? other,
  ) async {
    final found = await compute(
      _scan,
      _Input(
        path: path,
        ads: true,
        other: other,
        begun: true,
        peers: await _peers(show, e, await _seen()),
        library: await files.read(_library),
        budget: 0,
        opens: false,
      ),
    );
    return found.cuts;
  }

  Future<CheckedEpisode> _check(
    Show show,
    Episode e,
    String file,
    AdWishes wishes,
    void Function(String) step,
    Cancel? cancel,
    Future<Uint32List?>? other,
  ) async {
    void stop() {
      if (cancel?.isCancelled ?? false) throw const Cancelled();
    }

    step('Checking for ads');
    final used = <String>[];
    final cues = await _transcript(e);
    final opening = reads(cues);
    final index = await _seen();
    final peers = wishes.ads
        ? await _peers(show, e, index)
        : const <Uint32List>[];
    Uint32List? copy;
    if (wishes.ads && wishes.secondCopy && !kIsWeb) {
      step('Comparing with a second copy');
      try {
        copy =
            await (other ??
                secondCopy(e.url, await _size(file), cancel: cancel));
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
    var reading = const <Skip>[];
    if (wishes.sponsors && original > 0) {
      step('Looking for sponsor reads');
      reading = await _readings(
        show,
        e,
        clean: clean,
        original: original,
        inFile: inFile,
        used: used,
        stop: stop,
        named: [
          ...adChapters(found.chapters, original),
          if (e.chapters != null && ads.isEmpty)
            ...adChapters(jsonChapters(await _text(e.chapters!)), original),
        ],
        said: line != Timeline.none ? opening : placed?.reads ?? const [],
        saidOn: line != Timeline.none ? line : Timeline.original,
      );
    }
    final report = AdReport(
      skips: _merge([
        for (final c in ads) Skip(c.from, c.to, c.kind, c.why),
      ], reading),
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

  /// The sponsor reads and other parts that others know of. Each source is
  /// only used when its copy is as long as this one, with its ads or without.
  Future<List<Skip>> _readings(
    Show show,
    Episode e, {
    required double clean,
    required double original,
    required double Function(double) inFile,
    required List<String> used,
    required void Function() stop,
    required List<Segment> named,
    required List<Segment> said,
    required Timeline saidOn,
  }) async {
    final skips = <Skip>[];
    bool add(List<Segment> segments, Timeline line) {
      if (line == Timeline.none || segments.isEmpty) return false;
      for (final s in segments) {
        final least = s.piece == Piece.sponsor || s.piece == Piece.promo
            ? 4
            : 1;
        if (s.to - s.from < least || s.to - s.from > 360) continue;
        final (from, to) = line == Timeline.clean
            ? (inFile(s.from), inFile(s.to))
            : (s.from, s.to);
        skips.add(Skip(from, math.min(to, original), s.piece.name, s.why));
      }
      return true;
    }

    for (final service in const ['Spotify', 'YouTube']) {
      await for (final f in sources.on(service, show, e, clean)) {
        stop();
        try {
          final (segments, marked) = await sponsorBlock(client, service, f.id);
          final length = marked > 0 ? marked : f.length;
          if (add(segments, fit(length, clean, original))) {
            used.add('SponsorBlock, by its $service episode');
            break;
          }
        } on Exception {
          // One source less.
        }
      }
    }
    if (add(named, Timeline.original)) used.add('its chapters');
    final listed = notesChapters(plain(e.notes));
    if (listed.isNotEmpty && listed.last.from < clean) {
      var on = Timeline.clean;
      if (e.duration > 0) {
        final f = fit(e.duration, clean, original);
        if (f != Timeline.none) on = f;
      }
      if (add(adChapters(listed, clean), on)) used.add('its show notes');
    }
    if (add(said, saidOn)) used.add('its transcript');
    // A source gone wrong should not take a quarter of the episode.
    for (final part in Piece.values) {
      final own = skips.where((s) => s.piece == part);
      if (own.fold(0.0, (n, s) => n + s.length) > clean / 4) {
        skips.removeWhere((s) => s.piece == part);
      }
    }
    return skips;
  }

  /// What can be told of an episode that is streamed, [length] seconds of it:
  /// all but the ads that its host put in, for they are others every time.
  Future<AdReport?> listen(Show show, Episode e, double length) async {
    if (length <= 0) return null;
    final used = <String>[];
    final cues = await _transcript(e);
    // Its notes and chapters are of the copy that the feed counted.
    final whole =
        e.duration <= 0 || fit(e.duration, length, length) != Timeline.none;
    final skips = await _readings(
      show,
      whole ? e : e.copyWith(notes: linksOnly(e.notes)),
      clean: length,
      original: length,
      inFile: (t) => t,
      used: used,
      stop: () {},
      named: [
        if (whole && e.chapters != null)
          ...adChapters(jsonChapters(await _text(e.chapters!)), length),
      ],
      said: reads(cues),
      saidOn: fit(endOf(cues), length, length, transcript: true),
    );
    return AdReport(
      skips: _merge(const [], skips),
      sources: used,
      length: length,
    );
  }

  /// In order, overlapping ones of a kind joined. What lies within an ad that
  /// was put in is that ad.
  static List<Skip> _merge(List<Skip> ads, List<Skip> reads) {
    final out = [...ads]..sort((a, b) => a.from.compareTo(b.from));
    for (final s in [...reads]..sort((a, b) => a.from.compareTo(b.from))) {
      if (ads.any((a) => s.from >= a.from - .5 && s.to <= a.to + .5)) continue;
      final at = out.lastIndexWhere((o) => o.kind == s.kind);
      if (at >= 0 && s.from <= out[at].to && s.kind != Piece.ad.name) {
        final l = out[at];
        out[at] = Skip(l.from, math.max(l.to, s.to), l.kind, l.why);
      } else {
        out.add(s);
      }
    }
    return out..sort((a, b) => a.from.compareTo(b.from));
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
  /// one byte is asked for first, which tells. [onBegun] gets its [beginning].
  Future<Uint32List?> secondCopy(
    String url,
    int size, {
    Cancel? cancel,
    void Function(Uint8List)? onBegun,
  }) async {
    final uri = Uri.parse(url);
    for (final agent in [
      '$userAgent (second copy)',
      '$userAgent (third copy)',
    ]) {
      final probe = await client
          .send(
            http.Request('GET', uri)
              ..maxRedirects = manyRedirects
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
      final scanner = Mp3Scanner(), begun = BytesBuilder(copy: false);
      var told = onBegun == null;
      await for (final piece in r.stream) {
        if (cancel?.isCancelled ?? false) throw const Cancelled();
        scanner.add(piece);
        if (told) continue;
        begun.add(piece);
        if (begun.length < beginning) continue;
        told = true;
        onBegun!(begun.takeBytes());
      }
      if (!told) onBegun!(begun.takeBytes());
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
    this.other,
    this.begun = false,
    required this.peers,
    this.library,
    required this.budget,
    required this.opens,
  });
  final String? path;
  final Uint8List? bytes;
  final bool ads;
  final Uint32List? copy;

  /// The bytes of another copy, instead of its frames.
  final Uint8List? other;

  /// Only the beginning is there.
  final bool begun;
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

  if (input.path case final path?) {
    var left = input.begun ? AdChecker.beginning : 1 << 52;
    for (final piece in piecesOf(path)) {
      take(left < piece.length ? Uint8List.sublistView(piece, 0, left) : piece);
      if ((left -= piece.length) <= 0) break;
    }
  } else {
    take(input.bytes ?? Uint8List(0));
  }
  final chapters = id3Chapters(head.takeBytes());
  final s = scanner.close();
  if (s == null) return _Output(chapters: chapters);
  if (!input.ads) return _Output(duration: s.duration, chapters: chapters);
  final library = input.library == null
      ? AdLibrary()
      : AdLibrary.read(input.library!);
  final d = detect(
    s,
    copy: switch (input.other) {
      final other? => Mp3Scanner.scan(other)?.hashes,
      null => input.copy,
    },
    peers: input.peers,
    library: library,
    budget: input.budget,
    opens: input.opens,
    begun: input.begun,
  );
  final cuts = [
    for (final c in d.cuts)
      Skip(
        s.at(c.from),
        s.at(c.to),
        c.why == Why.empty ? 'slot' : 'ad',
        c.why.text,
      ),
  ];
  // The whole of it is looked at before long, and learned from.
  if (input.begun) return _Output(duration: s.duration, cuts: cuts);
  library.learn(d.learned);
  return _Output(
    duration: s.duration,
    cuts: cuts,
    silences: [for (final p in d.silences) (s.at(p.from), s.at(p.to))],
    frames: s.hashes,
    library: library.write(),
    chapters: chapters,
  );
}
