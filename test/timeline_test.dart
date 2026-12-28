import 'package:canto/core/timeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<(String, int, int)> pack(List<TimelineBar<String>> bars) => [
    for (final b in packBars(bars)) (b.item, b.lane, b.beside),
  ];

  test('bars share a lane while they do not touch the same day', () {
    expect(
      pack(const [
        TimelineBar('late', 5, 6),
        TimelineBar('long', 0, 4),
        TimelineBar('inside', 2, 2),
      ]),
      [('long', 0, 0), ('inside', 1, 0), ('late', 0, 0)],
    );
  });

  test('a title beside its bar takes room too', () {
    expect(
      pack(const [
        TimelineBar('a', 0, 0, title: 'Dentist', beside: 2),
        TimelineBar('b', 2, 2, title: 'Lunch', beside: 1),
        TimelineBar('c', 3, 3, title: 'Call'),
      ]),
      [('a', 0, 2), ('b', 1, 1), ('c', 0, 0)],
    );
  });

  test('a daily one only shows its title where nothing follows', () {
    expect(
      pack([
        for (var day = 0; day < 3; day++)
          TimelineBar('$day', day, day, title: 'Standup', beside: 2),
      ]),
      [('0', 0, 0), ('1', 0, 0), ('2', 0, 2)],
    );
  });

  test('counts lanes', () {
    expect(lanesOf(packBars(const <TimelineBar<String>>[])), 0);
    expect(
      lanesOf(packBars(const [TimelineBar('a', 0, 1), TimelineBar('b', 1, 1)])),
      2,
    );
  });

  test('numbers weeks like a calendar', () {
    expect(weekNumber(DateTime(2022, 12, 12)), 50);
    expect(weekNumber(DateTime(2026, 12, 28)), 53);
    expect(weekNumber(DateTime(2027, 1, 3)), 53);
    expect(weekNumber(DateTime(2027, 1, 4)), 1);
  });
}
