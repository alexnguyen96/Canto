/// Trims silence and evens out the volume of an MP3 without decoding it. How
/// loud a frame is can be told from its header fields: the step size of its
/// numbers and the size of the largest. Frames of a long pause are left out,
/// and quiet speech gets a larger step size.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'ads/mp3.dart';
import 'choices.dart';

class Trimmed {
  const Trimmed(this.bytes, this.cuts);
  final Uint8List bytes;

  /// The stretches left out, in seconds of the original.
  final List<(double, double)> cuts;
}

/// Null when it is not an MP3, or has nothing to do.
Trimmed? applyEffects(Uint8List file, Trim trim, bool boost) {
  if (trim == Trim.off && !boost) return null;
  final m = Mp3Scanner.scan(file);
  if (m == null || m.layer != 3 || m.length < 50) return null;
  final side = _Side(file, m);
  final levels = Float32List(m.length);
  for (var i = m.info; i < m.length; i++) {
    levels[i] = side.level(i);
  }

  final sorted = [
    for (var i = m.info; i < m.length; i += 7)
      if (levels[i] > -100) levels[i],
  ]..sort();
  if (sorted.isEmpty) return null;
  final speech = sorted[(sorted.length * .8).floor()];

  // Frames to leave out
  final gone = Uint8List(m.length);
  final cuts = <(double, double)>[];
  if (trim != Trim.off) {
    final (longest, stay) = switch (trim) {
      Trim.mild => (.9, .5),
      Trim.medium => (.5, .3),
      _ => (.28, .16),
    };
    final least = (longest * m.perSecond).ceil();
    // The first frames after a cut can lose their sound, so a few stay quiet.
    final edge = math.max(3, (stay / 2 * m.perSecond).round());
    var from = -1;
    for (var i = m.info; i <= m.length; i++) {
      final quiet = i < m.length && _mean(levels, i, 2, m.info) < speech - 20;
      if (quiet) {
        if (from < 0) from = i;
      } else if (from >= 0) {
        if (i - from >= least && i - from > 2 * edge + 1) {
          final a = from + edge, b = i - edge;
          gone.fillRange(a, b, 1);
          cuts.add((m.at(a), m.at(b)));
        }
        from = -1;
      }
    }
  }
  if (cuts.isEmpty && !boost) return null;

  // Steps of 1.5 dB to add to each frame
  final gain = Uint8List(m.length);
  if (boost) {
    var now = 0.0;
    for (var i = m.info; i < m.length; i++) {
      final env = _mean(levels, i, 10, m.info);
      final wish = env < speech - 20
          ? math.min(now, 2.0)
          : ((-20 - env) * .6).clamp(0, 9) / 1.505;
      now += (wish - now).clamp(-1, .5);
      gain[i] = now.round();
    }
  }

  final out = BytesBuilder(copy: false);
  final offsets = <int>[];
  // How much sound data of its own the file holds since the last cut.
  var have = 1 << 20;
  for (var i = m.info; i < m.length; i++) {
    if (gone[i] == 1) {
      have = 0;
      continue;
    }
    final at = m.offsets[i], frame = file.sublist(at, at + side.size(i));
    if (m.reservoir(i) > have) {
      side.mute(frame);
    } else if (gain[i] > 0) {
      side.amplify(frame, gain[i]);
    }
    have += side.room(i);
    offsets.add(out.length);
    out.add(frame);
  }
  final sound = out.takeBytes();
  final head = side.info(offsets, sound.length);
  return Trimmed(
    Uint8List(head.length + sound.length)
      ..setAll(0, head)
      ..setAll(head.length, sound),
    cuts,
  );
}

double _mean(Float32List v, int i, int r, int first) {
  final a = math.max(first, i - r), b = math.min(v.length - 1, i + r);
  var sum = 0.0;
  for (var j = a; j <= b; j++) {
    sum += math.max(-120, v[j]);
  }
  return sum / (b - a + 1);
}

/// The largest number each Huffman table can write.
const _largest = [
  0, 1, 2, 2, 0, 3, 3, 5, 5, 5, 7, 7, 7, 15, 0, 15, //
  17, 19, 23, 31, 79, 271, 1039, 8207,
  31, 47, 79, 143, 271, 527, 2063, 8207,
];

/// The fields between a frame's header and its sound.
class _Side {
  _Side(this.file, this.m) : one = m.version == 1, _start = m.heads[m.info];
  final Uint8List file;
  final Mp3Stream m;
  final bool one;
  final int _start;

  static bool _mono(int head) => head >> 6 & 3 == 3;
  static bool _crc(int head) => head >> 16 & 1 == 0;
  int _length(bool mono) => one ? (mono ? 17 : 32) : (mono ? 9 : 17);

  int size(int i) {
    final kbps = kbpsOf(m.version, 3, m.bitrate(i));
    return (one ? 144000 : 72000) * kbps ~/ m.sampleRate + (m.pad(i) ? 1 : 0);
  }

  /// The bytes of a frame that hold sound, its own or the next ones'.
  int room(int i) {
    final h = m.heads[i];
    return size(i) - 4 - _length(_mono(h)) - (_crc(h) ? 2 : 0);
  }

  static int _get(Uint8List b, int bit, int n) {
    final p = bit >> 3;
    final word =
        b[p] << 16 |
        (p + 1 < b.length ? b[p + 1] << 8 : 0) |
        (p + 2 < b.length ? b[p + 2] : 0);
    return word >> (24 - (bit & 7) - n) & ((1 << n) - 1);
  }

  static void _put(Uint8List b, int bit, int n, int v) {
    for (var i = 0; i < n; i++) {
      final at = bit + i, mask = 0x80 >> (at & 7);
      if (v >> (n - 1 - i) & 1 == 1) {
        b[at >> 3] |= mask;
      } else {
        b[at >> 3] &= ~mask;
      }
    }
  }

  /// Where each channel's part of each half of the frame starts, in bits.
  Iterable<int> _parts(int head, int at) sync* {
    final mono = _mono(head), channels = mono ? 1 : 2;
    var bit = (at + 4 + (_crc(head) ? 2 : 0)) * 8;
    bit += one ? 9 + (mono ? 5 : 3) + 4 * channels : 8 + channels;
    final wide = one ? 59 : 63;
    for (var i = 0; i < (one ? 2 : 1) * channels; i++) {
      yield bit + i * wide;
    }
  }

  /// About how loud a frame is, in dB below full scale.
  double level(int i) {
    var most = -150.0;
    for (final p in _parts(m.heads[i], m.offsets[i])) {
      if (_get(file, p, 12) == 0) continue;
      final big = _get(file, p + 12, 9), step = _get(file, p + 21, 8);
      final t = p + 29 + (one ? 4 : 9), windows = _get(file, t, 1) == 1;
      var largest = 0;
      for (var k = 0; k < (windows ? 2 : 3); k++) {
        final table = _get(file, t + (windows ? 4 : 1) + 5 * k, 5);
        largest = math.max(largest, _largest[table]);
      }
      final v =
          1.505 * (step - 210) +
          (big > 0 && largest > 0 ? _db(largest * .6) * 4 / 3 : -6) +
          _db(math.max(2, math.min(big, 60) * 2) / 576) / 2;
      if (v > most) most = v;
    }
    return most;
  }

  static double _db(double v) => 20 * math.log(v) / math.ln10;

  /// Leaves the frame without sound of its own. What it holds for the next
  /// frames stays.
  void mute(Uint8List frame) {
    final head = _word(frame), at = 4 + (_crc(head) ? 2 : 0);
    frame.fillRange(at, at + _length(_mono(head)), 0);
    _check(frame, head);
  }

  void amplify(Uint8List frame, int steps) {
    final head = _word(frame);
    for (final p in _parts(head, 0)) {
      if (_get(frame, p, 12) == 0) continue;
      _put(frame, p + 21, 8, math.min(255, _get(frame, p + 21, 8) + steps));
    }
    _check(frame, head);
  }

  static int _word(Uint8List b) => b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3];

  /// Renews the checksum of a frame that has one.
  void _check(Uint8List frame, int head) {
    if (!_crc(head)) return;
    var crc = 0xffff;
    void add(int byte) {
      for (var bit = 7; bit >= 0; bit--) {
        final top = crc >> 15 & 1 ^ byte >> bit & 1;
        crc = crc << 1 & 0xffff;
        if (top == 1) crc ^= 0x8005;
      }
    }

    add(frame[2]);
    add(frame[3]);
    for (var i = 6; i < 6 + _length(_mono(head)); i++) {
      add(frame[i]);
    }
    frame[4] = crc >> 8;
    frame[5] = crc & 0xff;
  }

  /// A first frame that tells players how long the file is and where to find
  /// each hundredth of it.
  Uint8List info(List<int> offsets, int bytes) {
    // 128 kbps, or 64 for the lower rates, has the room.
    final head = (_start & ~0xf200 | (one ? 9 : 8) << 12) | 0x10000;
    final size = (one ? 144000 * 128 : 72000 * 64) ~/ m.sampleRate;
    final f = Uint8List(size), d = ByteData.sublistView(f);
    d.setUint32(0, head);
    final at = 4 + _length(_mono(head));
    f.setAll(at, 'Xing'.codeUnits);
    d
      ..setUint32(at + 4, 7)
      ..setUint32(at + 8, offsets.length)
      ..setUint32(at + 12, bytes + size);
    for (var i = 0; i < 100; i++) {
      final place = offsets[offsets.length * i ~/ 100] + size;
      f[at + 16 + i] = math.min(255, place * 256 ~/ (bytes + size));
    }
    return f;
  }
}

/// Seconds of a trimmed file against those of the original.
class Timeline {
  Timeline(this.cuts) {
    var gone = 0.0;
    for (final (from, to) in cuts) {
      _before.add(gone);
      gone += to - from;
    }
    this.gone = gone;
  }
  final List<(double, double)> cuts;
  final _before = <double>[];

  /// Seconds left out altogether.
  late final double gone;

  int _at(bool Function(int) before) {
    var lo = 0, hi = cuts.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      before(mid) ? lo = mid + 1 : hi = mid;
    }
    return lo;
  }

  double toOriginal(double trimmed) {
    final n = _at((i) => cuts[i].$1 - _before[i] <= trimmed);
    if (n == 0) return trimmed;
    final (from, to) = cuts[n - 1];
    return trimmed + _before[n - 1] + (to - from);
  }

  double toTrimmed(double original) {
    final n = _at((i) => cuts[i].$1 <= original);
    if (n == 0) return original;
    final (from, to) = cuts[n - 1];
    return math.min(original, original < to ? from : original) -
        _before[n - 1] -
        (original < to ? 0 : to - from);
  }
}
