/// Reads the frames of an MP3 without decoding it. What tells a podcast's own
/// sound from an advert its host put in is in the frames themselves: the
/// episode's are the same bytes in every copy served, each stitched part starts
/// with a fresh encoder, and an advert is the same bytes wherever it is put.
///
/// Ported from q2-pocket's package mp3, see NOTICE.md.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// A growing list of numbers kept in few bytes; an episode has up to half a
/// million frames.
class _Numbers {
  Uint32List _data = Uint32List(1 << 12);
  int length = 0;
  void add(int v) {
    if (length == _data.length) {
      _data = Uint32List(length * 2)..setAll(0, _data);
    }
    _data[length++] = v;
  }

  Uint32List take() => Uint32List.sublistView(_data, 0, length);
}

class Mp3Stream {
  Mp3Stream(
    this.offsets,
    this.hashes,
    this.heads,
    this._marks,
    this.version,
    this.layer,
    this.sampleRate,
    this.samples,
    this.info,
  );

  /// Where each frame starts in the file, the hash of its bytes, its header.
  final Uint32List offsets;
  final Uint32List hashes;
  final Uint32List heads;

  /// How far back a frame's audio starts, and whether it carries a Xing tag.
  final Uint32List _marks;

  /// 1, 2, or 25 for MPEG 2.5.
  final int version;
  final int layer;
  final int sampleRate;

  /// Per frame.
  final int samples;

  /// 1 when the first frame only tells the length, else 0.
  final int info;

  int get length => heads.length;
  bool pad(int i) => heads[i] >> 9 & 1 == 1;
  int bitrate(int i) => heads[i] >> 12 & 15;

  /// The header bits a stitched part may differ in from the episode around it.
  int sig(int i) => heads[i] & 0x1cf;
  int reservoir(int i) => _marks[i] & 0xffff;
  bool tagged(int i) => _marks[i] & 0x10000 != 0;

  double get perSecond => sampleRate / samples;
  double seconds(int from, int to) => (to - from) / perSecond;
  double get duration => seconds(info, length);

  /// When a frame plays.
  double at(int frame) => seconds(info, math.max(frame, info));
}

const _bitrates = {
  // Layer II and III of MPEG 1, then of 2 and 2.5.
  12: [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 0],
  13: [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0],
  2: [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0],
};
const _rates = {
  1: [44100, 48000, 32000],
  2: [22050, 24000, 16000],
  25: [11025, 12000, 8000],
};

int kbpsOf(int version, int layer, int index) =>
    _bitrates[version == 1 ? 10 + layer : 2]![index];

class _Header {
  _Header(
    this.version,
    this.layer,
    this.rate,
    this.samples,
    this.length,
    this.crc,
    this.mono,
  );
  final int version, layer, rate, samples, length;
  final bool crc, mono;

  static _Header? parse(int h) {
    if (h >>> 21 != 0x7ff) return null;
    final version = switch (h >> 19 & 3) {
      0 => 25,
      2 => 2,
      3 => 1,
      _ => 0,
    };
    final layer = switch (h >> 17 & 3) {
      1 => 3,
      2 => 2,
      _ => 0,
    };
    final b = h >> 12 & 15, r = h >> 10 & 3;
    if (version == 0 ||
        layer == 0 ||
        b == 0 ||
        b == 15 ||
        r == 3 ||
        h & 3 == 2) {
      return null;
    }
    final kbps = kbpsOf(version, layer, b);
    final rate = _rates[version]![r];
    final half = version != 1 && layer == 3;
    final length = (half ? 72000 : 144000) * kbps ~/ rate + (h >> 9 & 1);
    if (length <= 4) return null;
    return _Header(
      version,
      layer,
      rate,
      half ? 576 : 1152,
      length,
      h >> 16 & 1 == 0,
      h >> 6 & 3 == 3,
    );
  }

  int get _side => version == 1 ? (mono ? 17 : 32) : (mono ? 9 : 17);
  int get mainData => 4 + _side + (crc ? 2 : 0);

  bool same(_Header o) =>
      version == o.version && layer == o.layer && rate == o.rate;

  int reservoir(Uint8List b, int at) {
    if (layer != 3) return 0;
    final p = at + (crc ? 6 : 4);
    return version == 1 ? b[p] << 1 | b[p + 1] >> 7 : b[p];
  }

  bool tagged(Uint8List b, int at) {
    if (layer != 3) return false;
    bool word(int p, String s) {
      if (p + 4 > length) return false;
      for (var i = 0; i < 4; i++) {
        if (b[at + p + i] != s.codeUnitAt(i)) return false;
      }
      return true;
    }

    return word(mainData, 'Xing') || word(mainData, 'Info') || word(36, 'VBRI');
  }
}

int _be32(Uint8List b, int i) =>
    b[i] * 0x1000000 + (b[i + 1] << 16) + (b[i + 2] << 8) + b[i + 3];

/// Takes a file in pieces, as it is read or downloaded. Tags are passed over,
/// and so is anything between frames.
class Mp3Scanner {
  /// Longer than any frame and the header after it.
  static const _ahead = 4096;

  var _buffer = Uint8List(1 << 17);
  int _start = 0;
  int _end = 0;

  /// The place of [_start] in the file.
  int _offset = 0;
  int _skip = 0;
  bool _tags = true;
  _Header? _lock;
  final _offsets = _Numbers(), _hashes = _Numbers();
  final _heads = _Numbers(), _marks = _Numbers();
  bool _info = false;

  void add(List<int> bytes) {
    var from = 0;
    if (_skip > 0) {
      from = math.min(_skip, bytes.length);
      _skip -= from;
      _offset += from;
      if (from == bytes.length) return;
    }
    final more = bytes.length - from, left = _end - _start;
    if (_end + more > _buffer.length) {
      final next = left + more > _buffer.length
          ? Uint8List((left + more) * 2)
          : _buffer;
      next.setRange(0, left, _buffer, _start);
      _buffer = next;
      _start = 0;
      _end = left;
    }
    _buffer.setRange(_end, _end + more, bytes, from);
    _end += more;
    _read(last: false);
  }

  void _advance(int n) {
    _start += n;
    _offset += n;
  }

  void _read({required bool last}) {
    final need = last ? 4 : _ahead;
    while (_end - _start >= need) {
      final b = _buffer;
      if (_tags) {
        if (_end - _start >= 10 &&
            b[_start] == 0x49 &&
            b[_start + 1] == 0x44 &&
            b[_start + 2] == 0x33) {
          final size = id3Size(b, _start);
          final have = math.min(size, _end - _start);
          _advance(have);
          _skip = size - have;
          continue;
        }
        _tags = false;
      }
      final word = _be32(b, _start);
      var h = _Header.parse(word);
      final lock = _lock;
      if (h != null && lock != null && !h.same(lock)) h = null;
      if (h != null && lock == null) {
        // The next header has to agree before the first is believed.
        final next = _start + h.length;
        if (next + 4 <= _end) {
          final after = _Header.parse(_be32(b, next));
          if (after == null || !after.same(h)) h = null;
        } else if (next > _end) {
          h = null;
        }
      }
      if (h == null) {
        _advance(1);
        continue;
      }
      if (_start + h.length > _end) break; // cut short
      _lock ??= h;
      var hash = 0x811c9dc5;
      for (var i = _start, end = _start + h.length; i < end; i++) {
        hash ^= b[i];
        // Times 0x01000193, in steps that JavaScript's numbers can hold.
        hash = (hash * 0x193 + (hash & 0xff) * 0x1000000) & 0xffffffff;
      }
      final tagged = h.tagged(b, _start);
      if (_heads.length == 0) _info = tagged;
      _offsets.add(_offset);
      _hashes.add(hash);
      _heads.add(word);
      _marks.add(h.reservoir(b, _start) | (tagged ? 0x10000 : 0));
      _advance(h.length);
    }
  }

  /// Null when it was not an MP3.
  Mp3Stream? close() {
    _read(last: true);
    final h = _lock;
    if (h == null || _heads.length < 2) return null;
    return Mp3Stream(
      _offsets.take(),
      _hashes.take(),
      _heads.take(),
      _marks.take(),
      h.version,
      h.layer,
      h.rate,
      h.samples,
      _info ? 1 : 0,
    );
  }

  static Mp3Stream? scan(Uint8List bytes) => (Mp3Scanner()..add(bytes)).close();
}

/// The size of the ID3v2 tag at [at], its header included.
int id3Size(Uint8List b, int at) {
  final n =
      (b[at + 6] & 0x7f) << 21 |
      (b[at + 7] & 0x7f) << 14 |
      (b[at + 8] & 0x7f) << 7 |
      (b[at + 9] & 0x7f);
  return n + 10 + (b[at + 3] == 4 && b[at + 5] & 0x10 != 0 ? 10 : 0);
}
