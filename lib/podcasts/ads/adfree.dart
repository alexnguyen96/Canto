/// Finds the adverts a podcast's host stitched into an episode, from its frames
/// alone:
///
/// - Another copy of the episode carries other adverts. What the copies share is
///   the episode, the rest is not.
/// - An advert is the same bytes wherever it is put. Frames shared with another
///   episode, or with an advert found before, or that come twice, are adverts;
///   an episode's own audio never matches anything byte for byte.
/// - Each stitched part starts with a fresh encoder, which shows in its frames.
///   The short parts between long ones are the adverts.
/// - The feed's length is often the episode's without its adverts.
///
/// Ported from q2-pocket's package adfree, see NOTICE.md.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'mp3.dart';

class Span {
  const Span(this.from, this.to);
  final int from;
  final int to;
  int get length => to - from;
}

/// [n] frames of one stream from [a] that are the same as another's from [b].
class Run {
  const Run(this.a, this.b, this.n);
  final int a, b, n;
}

const _shingle = 4;

int _mul(int a, int b) =>
    ((a & 0xffff) * b + ((((a >>> 16) * b) & 0xffff) * 0x10000)) & 0xffffffff;

/// The hash of four frames in a row.
int _shingleAt(Uint32List h, int i) {
  var x = 0x9e3779b9;
  for (var k = 0; k < _shingle; k++) {
    x = _mul(x ^ h[i + k], 0x85ebca6b);
    x ^= x >>> 13;
  }
  x = _mul(x, 0xc2b2ae35);
  return x ^ x >>> 16;
}

/// One shingle in four is indexed; three seconds of audio still have thirty.
bool _sampled(int s) => s & 3 == 0;

class _Index {
  _Index(Uint32List h) {
    final e = <int>[];
    for (var i = 0; i + _shingle <= h.length; i++) {
      final s = _shingleAt(h, i);
      // Hash and place in one number of 53 bits, all JavaScript can hold.
      if (_sampled(s)) e.add(s * _places + i);
    }
    e.sort();
    entries = e;
  }
  static const _places = 1 << 21;
  late final List<int> entries;

  Iterable<int> find(int s) sync* {
    final low = s * _places;
    var a = 0, b = entries.length;
    while (a < b) {
      final m = (a + b) >> 1;
      if (entries[m] < low) {
        a = m + 1;
      } else {
        b = m;
      }
    }
    for (var n = 0; n < 8 && a < entries.length; n++, a++) {
      if (entries[a] >= low + _places) return;
      yield entries[a] - low;
    }
  }
}

/// Whether the frames are varied enough to be sound: silence is the same
/// everywhere.
bool _distinct(Uint32List h, int from, int n) {
  var same = 0;
  for (var i = from + 1; i < from + n; i++) {
    if (h[i] == h[i - 1]) same++;
  }
  return same * 5 < n * 2;
}

/// Every stretch of at least [min] frames of [a] that [b] has too. With [self]
/// the two are one stream, and a stretch does not count as its own copy.
List<Run> runs(Uint32List a, Uint32List b, int min, {bool self = false}) {
  if (a.length < _shingle || b.length < _shingle) return const [];
  return _runsIn(a, b, _Index(b), min, self);
}

List<Run> _runsIn(
  Uint32List a,
  Uint32List b,
  _Index index,
  int min,
  bool self,
) {
  final found = <Run>[];
  for (var i = 0; i + _shingle <= a.length; i++) {
    final s = _shingleAt(a, i);
    if (!_sampled(s)) continue;
    var best = const Run(0, 0, 0);
    for (final j in index.find(s)) {
      if (self && j == i) continue;
      var x = i, y = j;
      while (x > 0 && y > 0 && a[x - 1] == b[y - 1]) {
        x--;
        y--;
      }
      var n = 0;
      while (x + n < a.length && y + n < b.length && a[x + n] == b[y + n]) {
        n++;
      }
      if (self) n = math.min(n, (x - y).abs());
      if (n > best.n) best = Run(x, y, n);
    }
    if (best.n >= min && _distinct(a, best.a, best.n)) {
      found.add(best);
      i = math.max(i, best.a + best.n - _shingle);
    }
  }
  found.sort((p, q) => p.a != q.a ? p.a - q.a : q.n - p.n);
  final out = <Run>[];
  for (final r in found) {
    if (out.isNotEmpty && r.a + r.n <= out.last.a + out.last.n) continue;
    out.add(r);
  }
  return out;
}

/// The runs in the same order in both that cover the most: two copies of one
/// episode, lined up.
List<Run> chain(List<Run> runs) {
  if (runs.isEmpty) return const [];
  final best = List.filled(runs.length, 0), prev = List.filled(runs.length, -1);
  var top = 0;
  for (var i = 0; i < runs.length; i++) {
    final r = runs[i];
    best[i] = r.n;
    for (var k = 0; k < i; k++) {
      final q = runs[k];
      if (q.a + q.n <= r.a && q.b + q.n <= r.b && best[k] + r.n > best[i]) {
        best[i] = best[k] + r.n;
        prev[i] = k;
      }
    }
    if (best[i] > best[top]) top = i;
  }
  final out = <Run>[];
  for (var i = top; i >= 0; i = prev[i]) {
    out.add(runs[i]);
  }
  return out.reversed.toList();
}

/// The stretches no run covers.
List<Span> _gaps(List<Run> chain, int n, int min, {required bool inB}) {
  final out = <Span>[];
  var at = 0;
  for (final r in [...chain, Run(n, n, 0)]) {
    final start = inB ? r.b : r.a;
    if (start - at >= min) out.add(Span(at, start));
    at = start + r.n;
  }
  return out;
}

// Where stitched parts start

class Splice {
  const Splice(this.at, {this.soft = false});
  final int at;

  /// Only known to a few frames.
  final bool soft;
}

/// An encoder pads some frames by a byte to keep its bitrate, decided by a
/// counter. These are the values the counter can still have.
class _Counters {
  _Counters(this.step, this.mod) {
    reset();
  }
  final int step, mod;
  List<(int, int)> _open = const [];
  void reset() => _open = [(0, mod)];

  /// False when no value allows this frame's padding: another encoder's.
  bool take(bool pad) {
    List<(int, int)> keep() {
      final (lo, hi) = pad ? (0, step) : (step, mod);
      return [
        for (final (a, b) in _open)
          if (math.max(a, lo) < math.min(b, hi))
            (math.max(a, lo), math.min(b, hi)),
      ];
    }

    var next = keep();
    final ok = next.isNotEmpty;
    if (!ok) {
      reset();
      next = keep();
    }
    _open = [
      for (final (a, b) in next)
        if (b <= step)
          (a - step + mod, b - step + mod)
        else if (a >= step)
          (a - step, b - step)
        else ...[
          (a - step + mod, mod),
          (0, b - step),
        ],
    ];
    return ok;
  }
}

(int, int) _padding(Mp3Stream s, int frame) {
  final k = kbpsOf(s.version, s.layer, s.bitrate(frame));
  final per = s.layer == 3 && s.version != 1 ? 72000 : 144000;
  return (per * k % s.sampleRate, s.sampleRate);
}

List<Splice> splices(Mp3Stream s) {
  final lo = s.info;
  if (s.length - lo < 100) return const [];
  final at = <Splice>[];
  if (_steady(s)) {
    _Counters? c;
    final breaks = <int>[];
    for (var i = lo; i < s.length; i++) {
      if (i == lo || s.bitrate(i) != s.bitrate(i - 1)) {
        final (step, mod) = _padding(s, i);
        c = step > 0 ? _Counters(step, mod) : null;
        if (i > lo) at.add(Splice(i));
      }
      if (c != null && !c.take(s.pad(i)) && i > lo) breaks.add(i);
    }
    var bursts = 0;
    for (var k = 0; k < breaks.length; k++) {
      if (k == 0 || s.seconds(breaks[k - 1], breaks[k]) >= 1) bursts++;
    }
    final (step, mod) = _padding(s, lo);
    // More often than every half minute, the encoder has some rule of its own.
    if (step > 0 && (bursts == 0 || s.duration / bursts >= 30)) {
      final period = mod ~/ math.min(step, mod - step);
      for (final i in breaks) {
        at.add(_exact(s, math.max(lo + 1, i - period - 1), i));
      }
    }
  }
  for (var i = lo + 1; i < s.length; i++) {
    if (s.reservoir(i) == 0 &&
            s.reservoir(i - 1) != 0 &&
            s.sig(i) != s.sig(i - 1) ||
        s.tagged(i)) {
      at.add(Splice(i));
    }
  }
  at.sort((a, b) => a.at - b.at);
  final gap = s.perSecond.floor();
  final out = <Splice>[];
  for (final p in at) {
    if (p.at <= lo) continue;
    if (out.isNotEmpty && p.at - out.last.at < gap) {
      if (out.last.soft && !p.soft) out.last = p;
      continue;
    }
    out.add(p);
  }
  return out;
}

/// Whether nine frames in ten have one bitrate.
bool _steady(Mp3Stream s) {
  final n = List.filled(16, 0);
  for (var i = s.info; i < s.length; i++) {
    n[s.bitrate(i)]++;
  }
  return n.reduce(math.max) * 10 >= (s.length - s.info) * 9;
}

/// Where in [from]..[to] a part started, its padding having stopped fitting at
/// [to].
Splice _exact(Mp3Stream s, int from, int to) {
  for (var i = from; i <= to; i++) {
    if (s.sig(i) != s.sig(i - 1)) return Splice(i);
  }
  for (var i = to; i >= from; i--) {
    if (s.reservoir(i) == 0) {
      while (i > from && s.reservoir(i - 1) == 0) {
        i--;
      }
      return Splice(i);
    }
  }
  return Splice(from, soft: true);
}

class Part extends Span {
  const Part(
    super.from,
    super.to, {
    this.softFrom = false,
    this.softTo = false,
  });
  final bool softFrom, softTo;
}

List<Part> partsOf(Mp3Stream s) {
  final out = <Part>[];
  var at = s.info, soft = false;
  final min = (2 * s.perSecond).floor();
  for (final p in [...splices(s), Splice(s.length)]) {
    final end = p.at == s.length;
    if (p.at - at < min && !end) continue;
    if (p.at - at < min && out.isNotEmpty) {
      out.last = Part(out.last.from, p.at, softFrom: out.last.softFrom);
    } else {
      out.add(Part(at, p.at, softFrom: soft, softTo: p.soft));
    }
    at = p.at;
    soft = p.soft;
  }
  return out;
}

// Bringing it together

enum Why {
  copies('differs between copies'),
  heard('a known ad'),
  peer('also in another episode'),
  twice('plays twice'),
  marked('marked by its encoder'),
  breaks('an ad break'),
  end('added after the episode'),
  length('the length the feed gives'),
  opens('the transcript opens with a sponsor'),
  empty('an empty ad slot');

  const Why(this.text);
  final String text;
}

class Cut extends Span {
  const Cut(super.from, super.to, this.why);
  final Why why;
}

class Detection {
  const Detection(this.cuts, this.learned, this.silences);
  final List<Cut> cuts;

  /// Adverts to know from now on.
  final List<Uint32List> learned;

  /// Where a host may have left an ad slot empty.
  final List<Span> silences;
}

const _maxAd = 180.0, _maxRun = 300.0;
const _learnMin = 5.0, _learnMax = 150.0;

Detection detect(
  Mp3Stream s, {
  Uint32List? copy,
  List<Uint32List> peers = const [],
  AdLibrary? library,

  /// Seconds the feed gives the episode, or 0.
  double budget = 0,

  /// Whether a transcript opens with a sponsor.
  bool opens = false,

  /// Only its beginning is there. What takes the whole of it to tell waits.
  bool begun = false,
}) {
  final h = s.hashes, f = s.perSecond;
  double secs(int n) => n / f;
  int frames(double sec) => (sec * f).round();
  final total = h.length - s.info;
  final learned = <Uint32List>[];
  final found = <Cut>[];

  if (copy != null) {
    final line = chain(runs(h, copy, frames(2)));
    final covered = line.fold(0, (n, r) => n + r.n);
    // Of two beginnings, an ad in one moves the end out of the other.
    if (covered * (begun ? 4 : 2) >= total) {
      for (final g in _gaps(line, h.length, frames(1), inB: false)) {
        final from = math.max(g.from, s.info);
        if (g.to - from >= frames(1) && secs(g.to - from) <= _maxRun) {
          found.add(Cut(from, g.to, Why.copies));
        }
      }
      for (final g in _gaps(line, copy.length, frames(_learnMin), inB: true)) {
        if (secs(g.length) <= _learnMax) {
          learned.add(Uint32List.sublistView(copy, g.from, g.to));
        }
      }
    }
  }
  for (final p in library?.find(h, frames(3)) ?? const <Span>[]) {
    found.add(Cut(p.from, p.to, Why.heard));
  }
  for (final p in peers) {
    final r = runs(h, p, frames(3));
    // The same episode in another feed says nothing about adverts.
    if (r.any((r) => r.n * 2 > total)) continue;
    for (final r in r) {
      if (secs(r.n) <= _maxRun) found.add(Cut(r.a, r.a + r.n, Why.peer));
    }
  }
  for (final r in runs(h, h, frames(5), self: true)) {
    if (secs(r.n) <= _maxAd) found.add(Cut(r.a, r.a + r.n, Why.twice));
  }

  final parts = partsOf(s);
  bool long(int k) =>
      k >= 0 && k < parts.length && secs(parts[k].length) > _maxAd;
  final anyLong = [for (var k = 0; k < parts.length; k++) k].any(long);
  final sig = _signature(s, [
    for (var k = 0; k < parts.length; k++)
      if (!anyLong || long(k)) parts[k],
  ]);
  var cuts = <Cut>[];
  final guessed = <Cut>[];
  Part? first;
  for (var k = 0; k < parts.length; k++) {
    final p = parts[k];
    if (long(k) || parts.length == 1) continue;
    final c = _cover(found, p);
    if (c != null) {
      cuts.add(c);
    } else if (_signature(s, [p]) != sig && (anyLong || !begun)) {
      cuts.add(Cut(p.from, p.to, Why.marked));
    } else if (anyLong) {
      var i = k, j = k;
      while (i > 0 && !long(i - 1)) {
        i--;
      }
      while (j < parts.length - 1 && !long(j + 1)) {
        j++;
      }
      if (i > 0) {
        guessed.add(
          Cut(p.from, p.to, j < parts.length - 1 ? Why.breaks : Why.end),
        );
      } else if (k > i) {
        guessed.add(Cut(p.from, p.to, Why.breaks));
      } else {
        // An advert, or how the episode opens.
        first = p;
      }
    }
  }
  if (!begun && _sum(guessed) <= 0.35 * total) cuts.addAll(guessed);
  cuts = _union([
    for (final c in [...cuts, ...found])
      // Two beginnings do not end at the same word.
      if (!begun || c.to < h.length - frames(1)) c,
  ]);
  if (first != null && opens) {
    cuts = _union([...cuts, Cut(first.from, first.to, Why.opens)]);
    first = null;
  }
  if (first != null && budget > 0) {
    final left = secs(total - _sum(cuts));
    if ((left - secs(first.length) - budget).abs() <= 3 &&
        (left - budget).abs() > 3) {
      cuts = _union([...cuts, Cut(first.from, first.to, Why.length)]);
    }
  }
  cuts = [
    for (final c in cuts)
      if (secs(c.length) <= 4 && _silentShare(h, c.from, c.to) >= 0.5)
        Cut(c.from, c.to, Why.empty)
      else
        c,
  ];
  for (final c in cuts) {
    final d = secs(c.length);
    if (d >= _learnMin && d <= _learnMax && c.why != Why.heard) {
      learned.add(Uint32List.sublistView(h, c.from, c.to));
    }
  }
  return Detection(cuts, learned, _silences(h, frames(0.5)));
}

/// The part cut, when exact matches cover half of it.
Cut? _cover(List<Cut> found, Part p) {
  var n = 0, lo = p.to, hi = p.from;
  Why? why;
  for (final c in found) {
    final a = math.max(c.from, p.from), b = math.min(c.to, p.to);
    if (b <= a) continue;
    n += b - a;
    lo = math.min(lo, a);
    hi = math.max(hi, b);
    why ??= c.why;
  }
  if (why == null || n * 2 < p.length) return null;
  return Cut(p.softFrom ? lo : p.from, p.softTo ? hi : p.to, why);
}

/// The header bits most of the parts' frames have.
int _signature(Mp3Stream s, List<Span> parts) {
  final n = <int, int>{};
  for (final p in parts) {
    for (var i = p.from; i < p.to; i++) {
      n.update(s.sig(i), (v) => v + 1, ifAbsent: () => 1);
    }
  }
  var best = 0, count = -1;
  n.forEach((sig, c) {
    if (c > count || c == count && sig < best) {
      best = sig;
      count = c;
    }
  });
  return best;
}

int _sum(List<Span> spans) => spans.fold(0, (n, s) => n + s.length);

List<Cut> _union(List<Cut> cuts) {
  cuts.sort((a, b) => a.from - b.from);
  final out = <Cut>[];
  for (final c in cuts) {
    if (out.isNotEmpty && c.from <= out.last.to) {
      final l = out.last;
      out.last = Cut(l.from, math.max(l.to, c.to), l.why);
    } else {
      out.add(c);
    }
  }
  return out;
}

bool _silent(Uint32List h, int i) =>
    i > 0 && h[i] == h[i - 1] ||
    i + 1 < h.length && h[i] == h[i + 1] ||
    i > 0 && i + 1 < h.length && h[i - 1] == h[i + 1];

double _silentShare(Uint32List h, int from, int to) {
  if (to <= from) return 0;
  var n = 0;
  for (var i = from; i < to; i++) {
    if (_silent(h, i)) n++;
  }
  return n / (to - from);
}

List<Span> _silences(Uint32List h, int min) {
  final out = <Span>[];
  for (var i = 0; i < h.length;) {
    if (!_silent(h, i)) {
      i++;
      continue;
    }
    var j = i;
    while (j < h.length && _silent(h, j)) {
      j++;
    }
    if (j - i >= min) out.add(Span(i, j));
    i = j;
  }
  return out;
}

/// The adverts found so far. A campaign runs for weeks in many shows, so one
/// heard once is known wherever it turns up again.
class AdLibrary {
  AdLibrary();

  factory AdLibrary.read(Uint8List bytes) {
    final l = AdLibrary();
    final data = ByteData.sublistView(bytes);
    if (bytes.length < 4 || data.getUint32(0) != _magic) return l;
    for (var p = 4; p + 8 <= bytes.length;) {
      final n = data.getUint32(p), last = data.getUint32(p + 4);
      p += 8;
      if (n == 0 || n > _maxLength || p + n * 4 > bytes.length) break;
      final h = Uint32List(n);
      for (var i = 0; i < n; i++, p += 4) {
        h[i] = data.getUint32(p);
      }
      l._ads.add(_Ad(h, last));
    }
    return l;
  }

  static const _magic = 0x43414453;

  /// Frames; a longer one is a file gone wrong.
  static const _maxLength = 1 << 16;

  /// About four hours of adverts.
  static const _maxFrames = 600000;
  static const _shortest = 40;

  final _ads = <_Ad>[];
  int get length => _ads.length;

  static int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// The stretches that are known adverts.
  List<Span> find(Uint32List h, int min) {
    if (_ads.isEmpty) return const [];
    final index = _Index(h);
    final out = <Span>[];
    for (final ad in _ads) {
      for (final r in _runsIn(ad.h, h, index, _shortest, false)) {
        if (r.n >= min || r.n * 10 >= ad.h.length * 8) {
          out.add(Span(r.b, r.b + r.n));
          ad.last = _now();
        }
      }
    }
    return out;
  }

  void learn(Iterable<Uint32List> found) {
    for (final h in found) {
      if (h.length < _shortest || h.length > _maxLength) continue;
      final index = _Index(h);
      final known = _ads
          .where(
            (ad) => _runsIn(
              ad.h,
              h,
              index,
              _shortest,
              false,
            ).any((r) => r.n * 10 >= h.length * 8),
          )
          .firstOrNull;
      if (known != null) {
        known.last = _now();
      } else {
        _ads.add(_Ad(Uint32List.fromList(h), _now()));
      }
    }
    // The least lately heard go first.
    _ads.sort((a, b) => b.last - a.last);
    var frames = 0;
    final keep = _ads.takeWhile((a) => (frames += a.h.length) <= _maxFrames);
    final kept = keep.length;
    _ads.removeRange(kept, _ads.length);
  }

  Uint8List write() {
    final out = ByteData(_ads.fold(4, (n, a) => n + 8 + a.h.length * 4))
      ..setUint32(0, _magic);
    var p = 4;
    for (final a in _ads) {
      out
        ..setUint32(p, a.h.length)
        ..setUint32(p + 4, a.last);
      p += 8;
      for (final v in a.h) {
        out.setUint32(p, v);
        p += 4;
      }
    }
    return out.buffer.asUint8List();
  }
}

class _Ad {
  _Ad(this.h, this.last);
  final Uint32List h;

  /// When it was last heard, in seconds since 1970.
  int last;
}
