import 'dart:convert';
import 'dart:typed_data';

import 'mp3.dart';
import 'sponsor.dart';

/// The chapters in an MP3's own tag.
List<NamedTime> id3Chapters(Uint8List b) {
  if (b.length < 10 ||
      ascii.decode(b.sublist(0, 3), allowInvalid: true) != 'ID3') {
    return const [];
  }
  final version = b[3], end = id3Size(b, 0).clamp(0, b.length);
  if (version != 3 && version != 4) return const [];
  final out = <NamedTime>[];
  for (final (name, from, to) in _frames(b, 10, end, version)) {
    if (name != 'CHAP') continue;
    final id = b.indexOf(0, from);
    if (id < 0 || id + 17 > to) continue;
    final data = ByteData.sublistView(b);
    var title = '';
    for (final (sub, a, z) in _frames(b, id + 17, to, version)) {
      if (sub == 'TIT2') title = _text(b, a, z);
    }
    out.add(
      NamedTime(
        data.getUint32(id + 1) / 1000,
        data.getUint32(id + 5) / 1000,
        title,
      ),
    );
  }
  return out..sort((a, b) => a.from.compareTo(b.from));
}

Iterable<(String, int, int)> _frames(
  Uint8List b,
  int from,
  int end,
  int version,
) sync* {
  for (var p = from; p + 10 <= end && b[p] != 0;) {
    final size = version == 4
        ? b[p + 4] << 21 | b[p + 5] << 14 | b[p + 6] << 7 | b[p + 7]
        : b[p + 4] << 24 | b[p + 5] << 16 | b[p + 6] << 8 | b[p + 7];
    final to = p + 10 + size;
    if (size <= 0 || to > end) return;
    yield (ascii.decode(b.sublist(p, p + 4), allowInvalid: true), p + 10, to);
    p = to;
  }
}

String _text(Uint8List b, int from, int to) {
  if (to <= from) return '';
  final body = b.sublist(from + 1, to);
  final String s;
  switch (b[from]) {
    case 1 || 2:
      var little = b[from] == 1;
      var at = 0;
      if (body.length >= 2 && body[0] + body[1] == 0xff + 0xfe) {
        little = body[0] == 0xff;
        at = 2;
      }
      s = String.fromCharCodes([
        for (var i = at; i + 1 < body.length; i += 2)
          little ? body[i] | body[i + 1] << 8 : body[i] << 8 | body[i + 1],
      ]);
    case 3:
      s = utf8.decode(body, allowMalformed: true);
    default:
      s = latin1.decode(body);
  }
  return s.split('\u0000').first.trim();
}
