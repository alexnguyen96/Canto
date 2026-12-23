import 'dart:convert';

import '../core/models.dart';
import '../data/saver.dart';
import '../data/storage.dart';
import 'pocketcasts.dart';

/// How much was listened to on this device, by day and show, and what the
/// player saved.
class Stats {
  Stats(this._storage);
  final Storage _storage;

  final _days = <String, Map<String, int>>{};
  final _left = <String, double>{};
  final _totals = <String, int>{};
  int _since = 0;

  /// Grows with everything noted, so that the server hears of news only.
  int changes = 0;
  late final _saver = Saver(
    _storage,
    'stats',
    () => {'days': _days, 'totals': _totals, 'since': _since},
  );

  Future<void> load() async {
    final text = await _storage.read('stats');
    if (text == null) return;
    final j = jsonDecode(text) as Json;
    (j['days'] as Json).forEach(
      (day, shows) => _days[day] = (shows as Json).cast<String, int>(),
    );
    _totals.addAll((j['totals'] as Json).cast<String, int>());
    _since = j['since'] as int? ?? 0;
  }

  static String key(DateTime d) =>
      '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

  /// Counts whole seconds and keeps the rest for the next time.
  int _whole(String what, double seconds) {
    final all = (_left[what] ?? 0) + seconds, n = all.floor();
    _left[what] = all - n;
    return n;
  }

  void _add(String what, double seconds) {
    if (seconds <= 0) return;
    final n = _whole(what, seconds);
    if (n > 0) _totals.update(what, (v) => v + n, ifAbsent: () => n);
  }

  /// [seconds] on the clock, [audio] seconds of the episode.
  void listened(String show, double seconds, double audio, {DateTime? now}) {
    final t = now ?? DateTime.now();
    if (_since == 0) _since = t.millisecondsSinceEpoch;
    _add('listened', seconds);
    _add('speed', audio - seconds);
    final n = _whole('show $show', seconds);
    if (n > 0) {
      (_days[key(t)] ??= {}).update(show, (v) => v + n, ifAbsent: () => n);
    }
    changes++;
    _saver.soon();
  }

  /// [what] is `silence`, `skipping`, `intro` or `ads`.
  void saved(String what, double seconds) {
    _add(what, seconds);
    changes++;
    _saver.soon();
  }

  int total(String what) => _totals[what] ?? 0;
  DateTime? get since =>
      _since == 0 ? null : DateTime.fromMillisecondsSinceEpoch(_since);

  Totals get totals => Totals(
    listened: total('listened'),
    speed: total('speed'),
    silence: total('silence'),
    skipping: total('skipping') + total('ads'),
    intro: total('intro'),
    since: _since,
  );

  /// Seconds listened on a day.
  int on(DateTime day) =>
      (_days[key(day)] ?? const {}).values.fold(0, (a, b) => a + b);

  /// Shows by seconds, most first, of the last [days].
  List<(String, int)> top(int days, {DateTime? now}) {
    final t = now ?? DateTime.now(), sum = <String, int>{};
    for (var i = 0; i < days; i++) {
      _days[key(DateTime(t.year, t.month, t.day - i))]?.forEach(
        (show, n) => sum.update(show, (v) => v + n, ifAbsent: () => n),
      );
    }
    return [for (final e in sum.entries) (e.key, e.value)]
      ..sort((a, b) => b.$2.compareTo(a.$2));
  }

  Future<void> flush() => _saver.flush();
}
