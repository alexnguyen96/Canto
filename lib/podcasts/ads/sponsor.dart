/// Finds the sponsor reads recorded into an episode itself: from its
/// transcript, from chapters and show notes that name them, and from
/// SponsorBlock.
///
/// Ported from q2-pocket's package sponsor, see NOTICE.md.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../core/models.dart';
import '../../servers/api.dart';
import '../choices.dart' show Piece;

class Segment {
  const Segment(this.from, this.to, this.why, [this.piece = Piece.sponsor]);
  final double from;
  final double to;
  final String why;
  final Piece piece;
}

/// A line of a transcript.
class Cue {
  const Cue(this.from, this.to, this.text, {this.speaker = ''});
  final double from;
  final double to;
  final String text;
  final String speaker;
}

/// Reads WebVTT, SubRip and the JSON of Podcasting 2.0.
List<Cue> parseTranscript(String source, String type) {
  final s = source.replaceFirst('\ufeff', '').trim();
  if (type.contains('html') || s.startsWith('<')) return const [];
  if (type.contains('json') || s.startsWith('{')) return _jsonCues(s);
  return _timedCues(s);
}

final _stamp = RegExp(
  r'((?:\d+:)?\d{1,2}:\d{2}[.,]\d{1,3})\s*-->\s*((?:\d+:)?\d{1,2}:\d{2}[.,]\d{1,3})',
);
final _voice = RegExp(r'<v(?:\.[^ >]*)? ([^>]*)>');
final _tags = RegExp('<[^>]*>');

List<Cue> _timedCues(String s) {
  final out = <Cue>[];
  final lines = const LineSplitter().convert(s);
  for (var i = 0; i < lines.length; i++) {
    final m = _stamp.firstMatch(lines[i]);
    if (m == null) continue;
    final text = <String>[];
    var speaker = '';
    for (i++; i < lines.length && lines[i].trim().isNotEmpty; i++) {
      speaker = _voice.firstMatch(lines[i])?[1]?.trim() ?? speaker;
      text.add(lines[i].replaceAll(_tags, '').trim());
    }
    final from = _clock(m[1]!), to = _clock(m[2]!);
    final line = text.join(' ').trim();
    if (to >= from && line.isNotEmpty) {
      out.add(Cue(from, to, line, speaker: speaker));
    }
  }
  return out;
}

double _clock(String s) => s
    .replaceAll(',', '.')
    .split(':')
    .fold(0, (v, p) => v * 60 + (double.tryParse(p) ?? 0));

List<Cue> _jsonCues(String s) {
  try {
    return [
      for (final c
          in ((jsonDecode(s) as Json)['segments'] as List).cast<Json>())
        if ((c['body'] as String? ?? '').trim().isNotEmpty)
          Cue(
            (c['startTime'] as num).toDouble(),
            (c['endTime'] as num? ?? c['startTime'] as num).toDouble(),
            (c['body'] as String).trim(),
            speaker: c['speaker'] as String? ?? '',
          ),
    ];
  } catch (_) {
    return const [];
  }
}

double endOf(List<Cue> cues) => cues.fold(0, (e, c) => math.max(e, c.to));

final _starts = RegExp(
  r"\b("
  r"(this|today'?s|the) (episode|show|podcast|program|programme|video)( is| was| has been)?( also)? (brought to you|sponsored|supported|made possible|presented|powered|underwritten) by|"
  r"support (for|of) (this|the|today'?s|our) (show|podcast|episode|program|programme) (comes?|is coming) from|"
  r"(this|the following) (message|podcast) (comes from|is supported by|is sponsored by)|"
  r"(is|are|was) (proudly )?(sponsored|brought to you) by|"
  r"(a|this|today'?s) (word|message) from (our|this week'?s|today'?s|one of our) sponsors?|"
  r"thanks? (you )?to (our sponsor|.{2,40}? for (sponsoring|supporting) (this|the|today'?s))|"
  r"(today'?s|this week'?s|our) (episode )?sponsor (is|this week)|"
  r"(let'?s|we'?ll|we'?re going to|gonna) take a (quick |short )?(break|pause)|"
  r"we'?ll be right back|after (the|this|a quick) break"
  r")",
  caseSensitive: false,
);
final _offers = RegExp(
  r"("
  r"\b(promo|discount|offer|coupon) code\b|\b(use|with|enter) (the |my )?code\b|\bcode at checkout\b|"
  r"\b\d+ ?(%|percent) off\b|\bfree (trial|shipping|month)\b|\bfirst (month|order|box)\b|money[- ]back guarantee|risk[- ]free|"
  r"\b[a-z0-9-]{2,}(\.| dot )(com|co|io|net|org|ai|app|fm|tv|us|uk)\b|"
  r"\bterms (and conditions )?apply\b|\blimited time\b|\bexclusive offer\b|\blink (is )?in the (show notes|description)\b"
  r")",
  caseSensitive: false,
);
final _backs = RegExp(
  r"\b("
  r"(and )?(now|so|ok(ay)?|alright|all right),? (back to|let'?s get back to|on with) (the|our|today'?s) (show|episode|conversation|interview|program)|"
  r"back to the (show|episode|interview|conversation)|and we'?re back|welcome back|"
  r"now,? back to|let'?s get back (into it|to it)"
  r")",
  caseSensitive: false,
);

const _readMin = 8.0, _readMax = 180.0;

/// The sponsor reads of a transcript: from a line that introduces one to a
/// "back to the show", or to the last line that offers something. One that
/// offers nothing ("we'll be right back") is not a read.
List<Segment> reads(List<Cue> cues) {
  final out = <Segment>[];
  for (var i = 0; i < cues.length; i++) {
    if (!_starts.hasMatch(cues[i].text)) continue;
    final from = cues[i].from;
    var end = -1.0, last = _offers.hasMatch(cues[i].text) ? cues[i].to : -1.0;
    for (
      var j = i + 1;
      j < cues.length && cues[j].from - from <= _readMax;
      j++
    ) {
      final c = cues[j];
      if (_backs.hasMatch(c.text)) {
        end = c.to;
        break;
      }
      if (last >= 0 && _starts.hasMatch(c.text)) break;
      if (_offers.hasMatch(c.text)) {
        last = c.to;
      } else if (last >= 0 && c.from - last > 25) {
        break;
      }
    }
    if (last < 0) continue;
    if (end < 0) end = last;
    if (end - from < _readMin || end - from > _readMax) continue;
    out.add(Segment(from, end, 'a sponsor read in the transcript'));
    while (i + 1 < cues.length && cues[i + 1].from < end) {
      i++;
    }
  }
  return join(out);
}

/// In order, with overlapping ones of the same kind made one.
List<Segment> join(List<Segment> s) {
  s.sort((a, b) => a.from.compareTo(b.from));
  final out = <Segment>[];
  for (final x in s) {
    final at = out.lastIndexWhere((o) => o.piece == x.piece);
    if (at >= 0 && x.from <= out[at].to) {
      final l = out[at];
      out[at] = Segment(l.from, math.max(l.to, x.to), l.why, l.piece);
    } else {
      out.add(x);
    }
  }
  return out;
}

class NamedTime {
  const NamedTime(this.from, this.to, this.title);
  final double from;

  /// 0 when the next one's start ends it.
  final double to;
  final String title;
}

final _adChapter = RegExp(
  r'^\W*(ads?|adverts?|advertisements?|advertising|commercials?|ad break|paid promotion|promo(tion)?s?|sponsors?|sponsored( by)?|sponsor (break|message|read|segment|spot)s?|a word from our sponsors?|message from our sponsors?)\b',
  caseSensitive: false,
);

/// The chapters whose names say that they are adverts.
List<Segment> adChapters(List<NamedTime> chapters, double length) {
  final ch = [...chapters]..sort((a, b) => a.from.compareTo(b.from));
  final out = <Segment>[];
  for (var i = 0; i < ch.length; i++) {
    final c = ch[i];
    if (!_adChapter.hasMatch(c.title.trim())) continue;
    var to = c.to;
    if (to <= c.from) to = i + 1 < ch.length ? ch[i + 1].from : length;
    if (to > c.from && to - c.from <= _readMax * 2) {
      out.add(Segment(c.from, to, 'a chapter named “${c.title.trim()}”'));
    }
  }
  return join(out);
}

final _noteStamp = RegExp(
  r'(?:^|[\s(\[])\(?\[?((?:\d{1,2}:)?\d{1,2}:\d{2})\]?\)?[ \t]*[-–—:|]?[ \t]*',
);

/// The chapters that show notes list as timestamps: at least three, rising, the
/// first within a minute.
List<NamedTime> notesChapters(String text) {
  final marks = _noteStamp.allMatches(text).toList();
  final out = <NamedTime>[];
  for (var i = 0; i < marks.length; i++) {
    final end = i + 1 < marks.length ? marks[i + 1].start : text.length;
    final title = text
        .substring(math.min(marks[i].end, end), end)
        .split(RegExp(r'[\r\n]'))
        .first
        .trim();
    if (title.isEmpty) continue;
    final at = _clock(marks[i][1]!);
    if (out.isNotEmpty && at <= out.last.from) return const [];
    out.add(NamedTime(at, 0, title));
  }
  return out.length < 3 || out.first.from > 60 ? const [] : out;
}

List<NamedTime> jsonChapters(String source) {
  try {
    return [
      for (final c
          in ((jsonDecode(source) as Json)['chapters'] as List).cast<Json>())
        if (c['toc'] != false)
          NamedTime(
            (c['startTime'] as num).toDouble(),
            (c['endTime'] as num? ?? 0).toDouble(),
            c['title'] as String? ?? '',
          ),
    ];
  } catch (_) {
    return const [];
  }
}

/// Which copy of the episode a source was timed on.
enum Timeline { none, clean, original }

/// How long an episode may go on after a transcript's last words.
const _tail = 45.0;

Timeline fit(
  double ref,
  double clean,
  double original, {
  bool transcript = false,
}) {
  final slack = math.max(3, 0.003 * clean);
  bool fits(double d) => transcript
      ? ref <= d + slack && ref >= d - _tail
      : (ref - d).abs() <= slack;
  if (ref <= 0) return Timeline.none;
  if (fits(clean)) return Timeline.clean;
  return fits(original) ? Timeline.original : Timeline.none;
}

final _youtube = RegExp(
  r'''(?:youtube\.com/(?:watch\?(?:[^"'\s<>]*&(?:amp;)?)?v=|live/|embed/)|youtu\.be/)([A-Za-z0-9_-]{11})''',
);
final _spotify = RegExp(
  r'open\.spotify\.com/(?:[a-z-]+/)?episode/([A-Za-z0-9]{22})',
);

/// The videos and Spotify episodes that show notes link to.
(Set<String> youtube, Set<String> spotify) linksIn(String notes) => (
  {for (final m in _youtube.allMatches(notes)) m[1]!},
  {for (final m in _spotify.allMatches(notes)) m[1]!},
);

/// SponsorBlock's names for the parts.
const _named = {
  'sponsor': Piece.sponsor,
  'selfpromo': Piece.promo,
  'interaction': Piece.reminder,
  'intro': Piece.intro,
  'outro': Piece.outro,
  'preview': Piece.preview,
  'hook': Piece.preview,
  'filler': Piece.filler,
};

/// Only the links to such episodes, without the times beside them.
String linksOnly(String notes) => [
  for (final m in [
    ..._youtube.allMatches(notes),
    ..._spotify.allMatches(notes),
  ])
    m[0],
].join(' ');

/// What SponsorBlock's listeners marked in a video or a Spotify episode, and
/// how long that was. Only the start of the id's hash is sent.
Future<(List<Segment>, double)> sponsorBlock(
  http.Client client,
  String service,
  String id,
) async {
  final prefix = '${sha256.convert(utf8.encode(id))}'.substring(0, 4);
  final r = await client
      .get(
        Uri.https('sponsor.ajay.app', '/api/skipSegments/$prefix', {
          'categories': jsonEncode([..._named.keys]),
          'actionTypes': '["skip"]',
          'service': service,
        }),
        headers: agentHeader,
      )
      .timeout(const Duration(seconds: 20));
  if (r.statusCode != 200) return (const <Segment>[], 0.0);
  final out = <Segment>[];
  var length = 0.0;
  for (final v in (jsonDecode(utf8.decode(r.bodyBytes)) as List).cast<Json>()) {
    if (v['videoID'] != id) continue;
    for (final s in (v['segments'] as List).cast<Json>()) {
      final at = (s['segment'] as List).cast<num>();
      final votes = s['votes'] as num? ?? 0, locked = s['locked'] as num? ?? 0;
      final part = _named[s['category']];
      if (part == null ||
          (s['actionType'] ?? 'skip') != 'skip' ||
          votes < 0 && locked == 0 ||
          at[1] <= at[0]) {
        continue;
      }
      out.add(
        Segment(
          at[0].toDouble(),
          at[1].toDouble(),
          'marked by listeners (SponsorBlock)',
          part,
        ),
      );
      final d = (s['videoDuration'] as num? ?? 0).toDouble();
      if (d > 0) length = d;
    }
  }
  return (join(out), length);
}

// A transcript of another copy

/// Where the host may have put an advert in, in the download's seconds.
class Slot {
  const Slot(this.from, this.to, {this.ad = false});
  final double from;
  final double to;

  /// Cut as an advert: the transcript's copy may lack it.
  final bool ad;
}

/// A stretch where the copies differ.
class _Block {
  const _Block(this.tFrom, this.tTo, this.oFrom, this.oTo);
  final double tFrom, tTo, oFrom, oTo;
}

/// A transcript made from a copy with other adverts, lined up with this one.
class Placed {
  Placed._(this._blocks, this.slots);
  final List<_Block> _blocks;

  /// Its reads that this copy has too.
  final List<Segment> reads = [];
  final int slots;

  /// The download's second for the transcript's, or null where the download
  /// lacks it.
  double? at(double t) {
    var at = t;
    for (final b in _blocks) {
      if (t < b.tFrom) return at;
      if (t < b.tTo) return null;
      at = b.oTo + (t - b.tTo);
    }
    return at;
  }
}

/// Lines a transcript up through the download's ad slots: its copy is taken to
/// be the download with some slots' contents swapped. Null when no way of doing
/// so adds up, or two disagree.
Placed? place(List<Cue> cues, List<Slot> known, double length) {
  final read = reads(cues), end = endOf(cues);
  if (read.isEmpty || end <= 0 || length <= 0) return null;
  final slots = <Slot>[];
  // The start and the end are slots too.
  for (final s in [
    const Slot(0, 0),
    ...known,
    Slot(length, length),
  ]..sort((a, b) => a.from.compareTo(b.from))) {
    if (slots.isNotEmpty && s.from <= slots.last.to) {
      final l = slots.last;
      slots.last = Slot(l.from, math.max(l.to, s.to), ad: l.ad || s.ad);
    } else {
      slots.add(s);
    }
  }
  if (slots.where((s) => s.ad).length > 10) return null;
  final found = <Placed>[];
  void attempt(int k, double shift, Set<int> used, List<_Block> blocks, int n) {
    if (k == slots.length) {
      final total = length + shift;
      if (n > 0 && total >= end - 12 && total <= end + _tail) {
        final p = Placed._(blocks, n);
        for (var i = 0; i < read.length; i++) {
          if (used.contains(i)) continue;
          final a = p.at(read[i].from), b = p.at(read[i].to);
          if (a != null && b != null && b > a) {
            p.reads.add(Segment(a, b, read[i].why));
          }
        }
        found.add(p);
      }
      return;
    }
    final s = slots[k], q = s.from + shift;
    for (var i = 0; i < read.length; i++) {
      final r = read[i];
      if (used.contains(i) || r.from < q - 4 || r.from > q + 15) continue;
      final taken = {...used, i};
      var to = r.to;
      for (var j = i + 1; j < read.length && read[j].from - to <= 6; j++) {
        to = read[j].to;
        taken.add(j);
      }
      final lead = r.from - s.from;
      final before = [...blocks];
      if (before.isNotEmpty) {
        final b = before.last;
        if (b.tTo > b.tFrom && b.oTo + lead > b.tFrom) {
          before.last = _Block(b.tFrom, b.oTo + lead, b.oFrom, b.oTo);
        }
      }
      attempt(k + 1, to - s.to, taken, [
        ...before,
        _Block(r.from, to, s.from, s.to),
      ], n + 1);
      return;
    }
    attempt(k + 1, shift, used, blocks, n);
    if (s.ad) {
      attempt(k + 1, shift - (s.to - s.from), used, [
        ...blocks,
        _Block(q, q, s.from, s.to),
      ], n);
    }
  }

  attempt(0, 0, const {}, const [], 0);
  if (found.isEmpty) return null;
  final best = found.reduce((a, b) => b.slots > a.slots ? b : a);
  bool alike(List<Segment> a, List<Segment> b) =>
      a.length == b.length &&
      [for (var i = 0; i < a.length; i++) i].every(
        (i) =>
            (a[i].from - b[i].from).abs() <= 2 &&
            (a[i].to - b[i].to).abs() <= 2,
      );
  final disputed = found.any(
    (p) => p.slots == best.slots && !alike(p.reads, best.reads),
  );
  return disputed ? null : best;
}
