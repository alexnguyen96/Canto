import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import 'models.dart';

/// An id for something a feed names in its own way.
String hashId(String s) => sha1.convert(utf8.encode(s)).toString();

/// A podcast's RSS feed.
(Show, List<Episode>) parseFeed(String source, String url) {
  final XmlDocument doc;
  try {
    // Feeds often carry entities only HTML knows.
    doc = XmlDocument.parse(
      source.trimLeft().replaceFirst('\ufeff', ''),
      entityMapping: const XmlDefaultEntityMapping.html5(),
    );
  } on XmlException {
    throw const FormatException('That is not a podcast feed.');
  }
  final channel = doc.rootElement.childElements
      .where((e) => e.localName == 'channel')
      .firstOrNull;
  if (channel == null) {
    throw const FormatException('That is not a podcast feed.');
  }
  final id = hashId(url);
  final show = Show(
    id: id,
    source: ShowSource.feed,
    title: _text(channel, 'title') ?? 'Untitled',
    author: _text(channel, 'author') ?? '',
    about: _text(channel, 'summary') ?? _text(channel, 'description') ?? '',
    art: _image(channel),
    feed: url,
    link: _text(channel, 'link') ?? '',
  );
  final episodes = <Episode>[];
  for (final item in channel.childElements) {
    if (item.localName != 'item') continue;
    final file = item.childElements
        .where((e) => e.localName == 'enclosure')
        .firstOrNull;
    final audio = file?.getAttribute('url')?.trim() ?? '';
    if (audio.isEmpty) continue;
    final notes = [
      _text(item, 'encoded'),
      _text(item, 'description'),
      _text(item, 'summary'),
    ].nonNulls.fold('', (a, b) => b.length > a.length ? b : a);
    final chapters = item.childElements
        .where((e) => e.localName == 'chapters')
        .firstOrNull
        ?.getAttribute('url');
    episodes.add(
      Episode(
        id: hashId('$id ${_text(item, 'guid') ?? audio}'),
        show: id,
        title: _text(item, 'title') ?? 'Untitled',
        url: audio,
        published: parseDate(_text(item, 'pubDate') ?? '') ?? DateTime(1970),
        notes: notes,
        duration: parseDuration(_text(item, 'duration') ?? ''),
        size: int.tryParse(file!.getAttribute('length') ?? '') ?? 0,
        mime: file.getAttribute('type') ?? '',
        art: _image(item),
        link: _text(item, 'link') ?? '',
        season: int.tryParse(_text(item, 'season') ?? '') ?? 0,
        number: int.tryParse(_text(item, 'episode') ?? '') ?? 0,
        trailer: _text(item, 'episodeType') == 'trailer',
        chapters: chapters,
        transcripts: [
          for (final t in item.childElements)
            if (t.localName == 'transcript' && t.getAttribute('url') != null)
              TranscriptLink(
                t.getAttribute('url')!,
                t.getAttribute('type') ?? '',
              ),
        ],
      ),
    );
  }
  episodes.sort((a, b) => b.published.compareTo(a.published));
  return (show, episodes);
}

/// The text of a child, whatever its prefix; the plain one goes first.
String? _text(XmlElement parent, String name) {
  XmlElement? found;
  for (final e in parent.childElements) {
    if (e.localName != name) continue;
    if (e.namespacePrefix == null) {
      found = e;
      break;
    }
    found ??= e;
  }
  final text = found?.innerText.trim();
  return text == null || text.isEmpty ? null : text;
}

String? _image(XmlElement parent) {
  for (final e in parent.childElements) {
    if (e.localName != 'image') continue;
    final url = e.getAttribute('href') ?? _text(e, 'url');
    if (url != null && url.isNotEmpty) return url;
  }
  return null;
}

/// `3723`, `1:02:03` or `62:03`, in seconds.
double parseDuration(String s) {
  var v = 0.0;
  for (final part in s.trim().split(':')) {
    v = v * 60 + (double.tryParse(part) ?? 0);
  }
  return v;
}

const _months = [
  'jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', //
  'oct', 'nov', 'dec',
];
const _zones = {
  'EST': -5, 'EDT': -4, 'CST': -6, 'CDT': -5, 'MST': -7, //
  'MDT': -6, 'PST': -8, 'PDT': -7,
};

/// `Tue, 03 Mar 2026 05:00:00 -0500`, or an ISO date.
DateTime? parseDate(String s) {
  final m = RegExp(
    r'(\d{1,2})\s+([A-Za-z]{3})[a-z]*\s+(\d{2,4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?\s*([+-]\d{4}|[A-Z]{2,4})?',
  ).firstMatch(s);
  if (m == null) return DateTime.tryParse(s.trim())?.toLocal();
  final month = _months.indexOf(m[2]!.toLowerCase()) + 1;
  if (month == 0) return null;
  var year = int.parse(m[3]!);
  if (year < 100) year += 2000;
  int n(int i) => int.parse(m[i] ?? '0');
  var at = DateTime.utc(year, month, n(1), n(4), n(5), n(6));
  final zone = m[7] ?? '';
  if (zone.startsWith(RegExp('[+-]'))) {
    final sign = zone[0] == '-' ? 1 : -1;
    at = at.add(
      Duration(
        hours: sign * int.parse(zone.substring(1, 3)),
        minutes: sign * int.parse(zone.substring(3)),
      ),
    );
  } else {
    at = at.subtract(Duration(hours: _zones[zone] ?? 0));
  }
  return at.toLocal();
}

/// The feeds of an OPML file, as other podcast apps export it.
List<({String title, String url})> parseOpml(String source) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(
      source.trimLeft().replaceFirst('\ufeff', ''),
      entityMapping: const XmlDefaultEntityMapping.html5(),
    );
  } on XmlException {
    throw const FormatException('That is not an OPML file.');
  }
  return [
    for (final o in doc.findAllElements('outline'))
      if ((o.getAttribute('xmlUrl') ?? '').isNotEmpty)
        (
          title: o.getAttribute('text') ?? o.getAttribute('title') ?? '',
          url: o.getAttribute('xmlUrl')!,
        ),
  ];
}

String writeOpml(Iterable<Show> shows) {
  final b = XmlBuilder()..processing('xml', 'version="1.0" encoding="UTF-8"');
  b.element(
    'opml',
    attributes: {'version': '2.0'},
    nest: () {
      b.element('head', nest: () => b.element('title', nest: 'Podcasts'));
      b.element(
        'body',
        nest: () {
          for (final s in shows) {
            if (s.feed == null) continue;
            b.element(
              'outline',
              attributes: {
                'type': 'rss',
                'text': s.title,
                'xmlUrl': s.feed!,
                if (s.link.isNotEmpty) 'htmlUrl': s.link,
              },
            );
          }
        },
      );
    },
  );
  return b.buildDocument().toXmlString(pretty: true);
}
