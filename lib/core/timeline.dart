/// Bars of whole days, packed below each other.
library;

import 'dart:math';

class TimelineBar<T> {
  const TimelineBar(
    this.item,
    this.from,
    this.to, {
    this.title = '',
    this.beside = 0,
    this.lane = 0,
  });
  final T item;

  /// The first and the last day, counted from the start of the timeline.
  final int from;
  final int to;
  final String title;

  /// How many days the title takes beside the bar, or 0 when it is inside.
  final int beside;
  final int lane;

  int get days => to - from + 1;

  /// The last day that is covered, by the bar or its title.
  int get last => to + beside;
}

/// Puts every bar in the first lane that has room for it and its title. A title
/// beside its bar is left out where the same one follows right away.
List<TimelineBar<T>> packBars<T>(Iterable<TimelineBar<T>> bars) {
  final sorted = [...bars]
    ..sort((a, b) {
      final byStart = a.from.compareTo(b.from);
      return byStart != 0 ? byStart : b.to.compareTo(a.to);
    });
  // From the end, so the next one with the same title is known.
  final next = <String, int>{};
  final beside = List.filled(sorted.length, 0);
  for (var i = sorted.length - 1; i >= 0; i--) {
    final bar = sorted[i];
    final follows = next[bar.title];
    beside[i] = follows != null && follows <= bar.last ? 0 : bar.beside;
    next[bar.title] = bar.from;
  }
  final free = <int>[];
  return [
    for (final (i, bar) in sorted.indexed)
      () {
        final last = bar.to + beside[i];
        var lane = free.indexWhere((day) => day <= bar.from);
        if (lane < 0) {
          lane = free.length;
          free.add(0);
        }
        free[lane] = last + 1;
        return TimelineBar(
          bar.item,
          bar.from,
          bar.to,
          title: bar.title,
          beside: beside[i],
          lane: lane,
        );
      }(),
  ];
}

int lanesOf(Iterable<TimelineBar<Object?>> bars) =>
    bars.fold(0, (most, b) => max(most, b.lane + 1));

/// The number of the week as in ISO 8601: week 1 has the first Thursday.
int weekNumber(DateTime day) {
  final thursday = DateTime.utc(
    day.year,
    day.month,
    day.day + DateTime.thursday - day.weekday,
  );
  return thursday.difference(DateTime.utc(thursday.year)).inDays ~/ 7 + 1;
}
