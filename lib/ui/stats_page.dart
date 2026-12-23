import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/text.dart';
import '../podcasts/podcasts.dart';
import '../podcasts/pocketcasts.dart' show Totals;
import 'podcast_pages.dart';
import 'theme.dart';
import 'widgets.dart';

/// How much was listened to, when, and to what.
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});
  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  int _days = 30;
  Totals? _others;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pocket = App.of(context).podcasts.pocketCasts;
    if (_asked || !pocket.isSignedIn) return;
    _asked = true;
    unawaited(
      pocket.totals().then((t) {
        if (mounted) setState(() => _others = t);
      }, onError: (_) {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts, stats = pods.stats;
    final mine = stats.totals, others = _others;
    int sum(int Function(Totals) of) =>
        of(mine) + (others == null ? 0 : of(others));
    final since = [
      if (mine.since > 0) mine.since,
      if (others != null && others.since > 0) others.since,
    ]..sort();
    final saved = [
      ('Playing faster', sum((t) => t.speed)),
      ('Skipping by hand and ads', sum((t) => t.skipping)),
      ('Trimmed silence', sum((t) => t.silence)),
      ('Skipped intros and ends', sum((t) => t.intro)),
    ];
    final top = stats.top(_days), most = top.firstOrNull?.$2 ?? 1;
    final streak = _streak(pods);
    return LargePage(
      title: 'Statistics',
      slivers: [
        SliverList.list(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _long(sum((t) => t.listened)),
                    style: context.headline.copyWith(fontSize: 34),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      since.isEmpty
                          ? 'of podcasts heard'
                          : 'of podcasts heard since '
                                '${dayWithin(DateTime.fromMillisecondsSinceEpoch(since.first))}',
                      if (others != null) 'on all your devices',
                    ].join(', '),
                    style: context.note,
                  ),
                ],
              ),
            ),
            const SectionTitle('Listening'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Heatmap(stats.on),
            ),
            if (streak > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Text('$streak days in a row', style: context.small),
              ),
            SectionTitle(
              'Top Shows',
              trailing: Builder(
                builder: (context) => Tap(
                  minSize: 32,
                  onTap: () => showMenuAt(context, [
                    for (final MapEntry(:key, :value) in _spans.entries)
                      MenuItem(
                        value,
                        () => setState(() => _days = key),
                        checked: _days == key,
                      ),
                  ]),
                  child: Text(_spans[_days]!, style: context.note),
                ),
              ),
            ),
            if (top.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  'Nothing heard in this time on this device.',
                  style: context.note,
                ),
              ),
            for (final (id, seconds) in top.take(10))
              _TopShow(id, seconds, seconds / most),
            const SectionTitle('Time Saved'),
            Group(
              children: [
                for (final (what, n) in saved)
                  GroupRow(what, value: _long(n), chevron: false),
                GroupRow(
                  'Together',
                  value: _long(saved.fold(0, (n, x) => n + x.$2)),
                  chevron: false,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  static const _spans = {
    7: 'Last 7 Days',
    30: 'Last 30 Days',
    365: 'Last Year',
  };

  static int _streak(Podcasts pods) {
    final t = DateTime.now();
    var n = 0;
    // Today does not break it before it is over.
    for (var i = pods.stats.on(t) > 0 ? 0 : 1; ; i++) {
      if (pods.stats.on(DateTime(t.year, t.month, t.day - i)) == 0) return n;
      n++;
    }
  }

  static String _long(int seconds) {
    if (seconds == 0) return '0 min';
    final days = seconds ~/ 86400;
    if (days == 0) return span(seconds.toDouble());
    final hours = (seconds % 86400 / 3600).round();
    return '${plural(days, 'day')}${hours > 0 ? ' $hours hr' : ''}';
  }
}

class _TopShow extends StatelessWidget {
  const _TopShow(this.id, this.seconds, this.part);
  final String id;
  final int seconds;
  final double part;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts, show = pods.show(id);
    final c = context.colors;
    return Tap(
      onTap: show == null ? null : () => push(context, ShowScreen(show)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 7),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              height: 44,
              child: CoverView(
                pods.art(show),
                title: show?.title ?? '',
                square: true,
                shadow: false,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          show?.title ?? 'A show no longer here',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.small,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(span(seconds.toDouble()), style: context.note),
                    ],
                  ),
                  const SizedBox(height: 6),
                  FractionallySizedBox(
                    widthFactor: part.clamp(.01, 1),
                    child: Container(
                      height: 6,
                      decoration: BoxDecoration(
                        color: c.ink,
                        borderRadius: const BorderRadius.horizontal(
                          right: Radius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Days as squares, a column for each week, darker for more. Touching or
/// pointing at one says what it stands for.
class Heatmap extends StatefulWidget {
  const Heatmap(this.on, {super.key, this.now});

  /// Seconds heard on a day.
  final int Function(DateTime) on;
  final DateTime? now;
  @override
  State<Heatmap> createState() => _HeatmapState();
}

class _HeatmapState extends State<Heatmap> {
  static const _gap = 2.0, _left = 30.0, _top = 18.0;
  DateTime? _picked;

  /// Steps that mean the same on every day, not only against the best one.
  static const _steps = [1, 20 * 60, 45 * 60, 90 * 60];
  static int _step(int seconds) => _steps.where((s) => seconds >= s).length;

  static const _names = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.colors, t = widget.now ?? DateTime.now();
    Color shade(int step) => step == 0
        ? (c.eink ? const Color(0xffdddddd) : c.fill)
        : Color.lerp(c.fill, c.ink, const <double>[0, .3, .52, .76, 1][step])!;
    return LayoutBuilder(
      builder: (context, box) {
        final weeks = ((box.maxWidth - _left) / 17).floor().clamp(12, 53);
        final cell = ((box.maxWidth - _left) / weeks - _gap)
            .clamp(8.0, 18.0)
            .toDouble();
        final pitch = cell + _gap;
        // Weeks begin on Monday; the last column is this one.
        final first = DateTime(
          t.year,
          t.month,
          t.day - (t.weekday - 1) - (weeks - 1) * 7,
        );
        DateTime at(int week, int weekday) =>
            DateTime(first.year, first.month, first.day + week * 7 + weekday);
        void pick(Offset p) {
          final w = ((p.dx - _left) / pitch).floor().clamp(0, weeks - 1);
          final d = ((p.dy - _top) / pitch).floor().clamp(0, 6);
          final date = at(w, d);
          setState(() => _picked = date.isAfter(t) ? t : date);
        }

        final shown = _picked ?? t, heard = widget.on(shown);
        final note = context.note.copyWith(fontSize: 11);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${day(shown, now: t)}: '
              '${heard == 0 ? 'nothing' : span(heard.toDouble())}',
              style: context.small,
            ),
            const SizedBox(height: 10),
            MouseRegion(
              onHover: (e) => pick(e.localPosition),
              onExit: (_) => setState(() => _picked = null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => pick(d.localPosition),
                child: SizedBox(
                  height: _top + pitch * 7,
                  width: double.infinity,
                  child: Stack(
                    children: [
                      for (var w = 0; w < weeks; w++)
                        if (at(w, 0).month != at(w - 1, 0).month &&
                            w < weeks - 1)
                          Positioned(
                            left: _left + w * pitch,
                            top: 0,
                            child: Text(
                              _names[at(w, 0).month - 1],
                              style: note,
                            ),
                          ),
                      for (final (d, name) in const [
                        (0, 'Mon'),
                        (2, 'Wed'),
                        (4, 'Fri'),
                      ])
                        Positioned(
                          left: 0,
                          top: _top + d * pitch + (cell - 14) / 2,
                          child: Text(name, style: note),
                        ),
                      Positioned(
                        left: _left,
                        top: _top,
                        child: CustomPaint(
                          size: Size(weeks * pitch, 7 * pitch),
                          painter: _Days(
                            [
                              for (var w = 0; w < weeks; w++)
                                for (var d = 0; d < 7; d++)
                                  at(w, d).isAfter(t)
                                      ? null
                                      : shade(_step(widget.on(at(w, d)))),
                            ],
                            cell,
                            pitch,
                            _picked == null
                                ? null
                                : DateTime.utc(
                                        shown.year,
                                        shown.month,
                                        shown.day,
                                      )
                                      .difference(
                                        DateTime.utc(
                                          first.year,
                                          first.month,
                                          first.day,
                                        ),
                                      )
                                      .inDays,
                            c.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text('Less', style: note),
                const SizedBox(width: 6),
                for (var i = 0; i < 5; i++)
                  Container(
                    width: 11,
                    height: 11,
                    margin: const EdgeInsets.only(right: _gap),
                    decoration: BoxDecoration(
                      color: shade(i),
                      borderRadius: BorderRadius.circular(2.5),
                    ),
                  ),
                const SizedBox(width: 4),
                Text('More', style: note),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _Days extends CustomPainter {
  const _Days(this.shades, this.cell, this.pitch, this.picked, this.ink);
  final List<Color?> shades;
  final double cell;
  final double pitch;
  final int? picked;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint();
    for (final (i, shade) in shades.indexed) {
      if (shade == null) continue;
      final r = RRect.fromRectAndRadius(
        Offset(i ~/ 7 * pitch, i % 7 * pitch) & Size.square(cell),
        const Radius.circular(3),
      );
      canvas.drawRRect(r, p..color = shade);
      if (i == picked) {
        canvas.drawRRect(
          r.inflate(1),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = ink,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Days old) => true;
}
