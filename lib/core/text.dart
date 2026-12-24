import 'dart:convert';
import 'dart:math' as math;

import 'package:html/parser.dart' as html;

final _random = math.Random.secure();

/// A random UUID, version 4.
String newId() {
  final b = List.generate(16, (_) => _random.nextInt(256));
  b[6] = b[6] & 0x0f | 0x40;
  b[8] = b[8] & 0x3f | 0x80;
  final h = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// `1:02:03`, or `2:03` below an hour.
String clock(double seconds) {
  final s = seconds.isFinite ? math.max(0, seconds.round()) : 0;
  final m = s ~/ 60 % 60, h = s ~/ 3600;
  final tail = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$tail' : '$m:$tail';
}

/// `3 hr 12 min`, `12 min`, or `Less than 1 min`.
String span(double seconds) {
  final m = (seconds / 60).round();
  if (m < 1) return 'Less than 1 min';
  final h = m ~/ 60;
  if (h == 0) return '$m min';
  return m % 60 == 0 ? '$h hr' : '$h hr ${m % 60} min';
}

String bytes(int n) {
  if (n < 1000 * 1000) return '${(n / 1000).ceil()} KB';
  if (n < 1000 * 1000 * 1000) return '${(n / 1e6).toStringAsFixed(1)} MB';
  return '${(n / 1e9).toStringAsFixed(2)} GB';
}

String speedLabel(double v) {
  final s = v.toStringAsFixed(2);
  return '${s.replaceFirst(RegExp(r'\.?0+$'), '')}×';
}

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];

/// `Today`, `Yesterday`, `12 March`, or `12 March 2024` in another year.
String day(DateTime d, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final days = DateTime(
    t.year,
    t.month,
    t.day,
  ).difference(DateTime(d.year, d.month, d.day)).inHours;
  if (days >= 0 && days < 12) return 'Today';
  if (days >= 12 && days < 36) return 'Yesterday';
  final text = '${d.day} ${_months[d.month - 1]}';
  return d.year == t.year ? text : '$text ${d.year}';
}

/// The same within a sentence: `today`, `12 March`.
String dayWithin(DateTime d) {
  final t = day(d);
  return t == 'Today' || t == 'Yesterday' ? t.toLowerCase() : t;
}

/// `just now`, `5 min ago`, or the day.
String ago(DateTime d) {
  final n = DateTime.now().difference(d);
  if (n.inMinutes < 1) return 'just now';
  if (n.inMinutes < 60) return '${n.inMinutes} min ago';
  return n.inHours < 12 ? '${n.inHours} hr ago' : dayWithin(d);
}

String plural(int n, String one, [String? many]) =>
    n == 1 ? '1 $one' : '$n ${many ?? '${one}s'}';

/// `23:45`, or `11:45 PM` where the clock is not [long].
String timeOfDay(DateTime d, {required bool long}) {
  final m = '${d.minute}'.padLeft(2, '0');
  return long
      ? '${d.hour}:$m'
      : '${(d.hour + 11) % 12 + 1}:$m ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// `1,234`.
String thousands(int n) =>
    '$n'.replaceAllMapped(RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');

/// The text of a description, with its paragraphs kept.
String plain(String source) {
  if (!source.contains('<') && !source.contains('&')) return source.trim();
  final spaced = source
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(
        RegExp(r'</(p|div|li|h[1-6]|ul|ol)>', caseSensitive: false),
        '\n\n',
      )
      .replaceAll(RegExp(r'<li[^>]*>', caseSensitive: false), '• ');
  final text = html.parseFragment(spaced).text ?? '';
  return text
      .replaceAll('\u00a0', ' ')
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r' *\n *'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .replaceAll(RegExp(r'(?<=•[^\n]*)\n\n(?=•)'), '\n')
      .trim();
}

/// The other way around: plain text as HTML.
String paragraphs(String text) => [
  for (final p in text.split(RegExp(r'\n\s*\n')))
    if (p.trim().isNotEmpty)
      '<p>${const HtmlEscape(HtmlEscapeMode.element).convert(p.trim()).replaceAll('\n', '<br>')}</p>',
].join();

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ç': 'c', //
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i', 'î': 'i',
  'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
  'ø': 'o', 'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y',
  'đ': 'd', 'ß': 'ss', 'ă': 'a', 'ơ': 'o', 'ư': 'u',
};

/// Lower case without accents, for searching.
String fold(String s) {
  final out = StringBuffer();
  for (final c in s.toLowerCase().split('')) {
    out.write(_accents[c] ?? c);
  }
  return out.toString();
}

/// Whether every typed word is somewhere in [text].
bool matches(String query, String text) {
  final t = fold(text);
  return fold(query).split(RegExp(r'\s+')).every(t.contains);
}

/// A title as shelves sort it, without its article.
String sortTitle(String t) =>
    fold(t)
        .replaceFirst(RegExp(r'^(the|a|an) '), '')
        .replaceAll(RegExp(r'[^\w ]'), '');
