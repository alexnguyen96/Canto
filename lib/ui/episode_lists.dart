import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/text.dart';
import '../podcasts/models.dart';
import 'episodes.dart';
import 'files_page.dart';
import 'podcasts_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// What plays after this, in the order it will.
class UpNextPage extends StatefulWidget {
  const UpNextPage({super.key});
  @override
  State<UpNextPage> createState() => _UpNextPageState();
}

class _UpNextPageState extends State<UpNextPage> {
  final _selection = Selection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads, _selection]),
      builder: (context, _) {
        final list = pods.upNext;
        return LargePage(
          title: 'Up Next',
          onRefresh: pods.refresh,
          footer: _selection.on ? SelectionBar(_selection, list) : null,
          trailing: list.isEmpty
              ? null
              : MoreButton(
                  round: true,
                  items: () => lineMenu(context, selection: _selection),
                ),
          slivers: [
            if (list.isEmpty)
              const SliverToBoxAdapter(
                child: Empty(
                  'Nothing here',
                  'Swipe an episode to the right to put it in line, or use '
                      'its menu.',
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(linesOf(pods, list), style: context.note),
                ),
              ),
              EpisodeSliver(list, selection: _selection, onMove: pods.move),
            ],
          ],
        );
      },
    );
  }
}

/// What can be done with the whole line.
List<MenuItem> lineMenu(BuildContext context, {Selection? selection}) {
  final app = App.of(context), pods = app.podcasts, list = pods.upNext;
  List<Episode> by(int Function(Episode, Episode) order) {
    // What plays stays first.
    final now = list.where((e) => app.player.isNow(e.id)).toList();
    return [
      ...now,
      ...[
        for (final e in list)
          if (!now.contains(e)) e,
      ]..sort(order),
    ];
  }

  return [
    if (selection != null)
      MenuItem(
        'Select Episodes',
        selection.start,
        icon: CupertinoIcons.checkmark_circle,
      ),
    MenuItem(
      'Newest First',
      () => pods.setLine(by((a, b) => b.published.compareTo(a.published))),
      icon: CupertinoIcons.arrow_up_arrow_down,
      apart: selection != null,
    ),
    MenuItem(
      'Oldest First',
      () => pods.setLine(by((a, b) => a.published.compareTo(b.published))),
      icon: CupertinoIcons.arrow_up_arrow_down,
    ),
    MenuItem(
      'Shortest First',
      () => pods.setLine(by((a, b) => a.duration.compareTo(b.duration))),
      icon: CupertinoIcons.arrow_up_arrow_down,
    ),
    MenuItem(
      'Longest First',
      () => pods.setLine(by((a, b) => b.duration.compareTo(a.duration))),
      icon: CupertinoIcons.arrow_up_arrow_down,
    ),
    MenuItem(
      'Shuffle',
      () => app.settings.shuffles = !app.settings.shuffles,
      icon: CupertinoIcons.shuffle,
      checked: app.settings.shuffles,
      apart: true,
    ),
    MenuItem(
      'Download All',
      () => downloadEpisodes(context, list),
      icon: CupertinoIcons.cloud_download,
      apart: true,
    ),
    MenuItem(
      'Clear Up Next…',
      () async {
        if (await confirm(
          context,
          'Clear Up Next?',
          'What plays now goes on playing.',
          'Clear',
        )) {
          pods.clearLine();
        }
      },
      icon: CupertinoIcons.trash,
      destructive: true,
      apart: true,
    ),
  ];
}

/// The episodes someone did something with.
class YourEpisodes extends StatelessWidget {
  const YourEpisodes({super.key});

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads]),
      builder: (context, _) => LargePage(
        title: 'Your Episodes',
        slivers: [
          SliverList.list(
            children: [
              NavRow(
                'Downloads',
                CupertinoIcons.cloud_download,
                () => push(context, const DownloadsPage()),
                count: pods.downloaded.length,
              ),
              NavRow(
                'Starred',
                CupertinoIcons.star,
                () => push(context, const StarredPage()),
                count: pods.starred.length,
              ),
              NavRow(
                'History',
                CupertinoIcons.clock,
                () => push(context, const HistoryPage()),
              ),
              if (pods.pocketCasts.isSignedIn)
                NavRow(
                  'Files',
                  CupertinoIcons.doc,
                  () => push(context, const FilesPage()),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A list of episodes that needs nothing special.
class _Plain extends StatefulWidget {
  const _Plain({
    required this.title,
    required this.list,
    required this.empty,
    this.from,
    this.menu,
    this.more,
    this.above,
    this.under,
  });
  final String title;
  final List<Episode> Function() list;
  final String empty;
  final String? from;

  /// For the page, beside selecting.
  final List<MenuItem> Function(List<Episode>)? menu;

  /// For each episode.
  final List<MenuItem> Function(Episode)? more;
  final Widget Function()? above;
  final String Function(Episode)? under;
  @override
  State<_Plain> createState() => _PlainState();
}

class _PlainState extends State<_Plain> {
  final _selection = Selection();
  final _text = TextEditingController();

  @override
  void dispose() {
    _selection.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads, _selection, _text]),
      builder: (context, _) {
        final all = widget.list(), q = _text.text.trim();
        final list = q.isEmpty
            ? all
            : [
                for (final e in all)
                  if (matches(q, '${e.title} ${pods.show(e.show)?.title}')) e,
              ];
        return LargePage(
          title: widget.title,
          onRefresh: pods.refresh,
          footer: _selection.on ? SelectionBar(_selection, list) : null,
          trailing: all.isEmpty
              ? null
              : MoreButton(
                  round: true,
                  items: () => [
                    MenuItem(
                      'Select Episodes',
                      _selection.start,
                      icon: CupertinoIcons.checkmark_circle,
                    ),
                    ...?widget.menu?.call(list),
                  ],
                ),
          slivers: [
            if (widget.above != null)
              SliverToBoxAdapter(child: widget.above!()),
            if (all.length > 15)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
                  child: SearchField(_text, 'Search ${widget.title}'),
                ),
              ),
            if (list.isEmpty)
              SliverToBoxAdapter(
                child: q.isEmpty
                    ? Empty('Nothing here', widget.empty)
                    : const Empty('Nothing found', 'Try other words.'),
              )
            else
              EpisodeSliver(
                list,
                from: widget.from,
                selection: _selection,
                menu: widget.more,
                under: widget.under,
              ),
          ],
        );
      },
    );
  }
}

/// What the followed shows brought in the last two weeks.
class NewReleases extends StatelessWidget {
  const NewReleases({super.key});

  @override
  Widget build(BuildContext context) => _all(
    context,
    'New Releases',
    'fresh',
    () => App.of(context).podcasts.fresh,
    'New episodes of the shows you follow are here for two weeks.',
  );
}

/// What was begun.
class InProgress extends StatelessWidget {
  const InProgress({super.key});

  @override
  Widget build(BuildContext context) => _all(
    context,
    'In Progress',
    'begun',
    () => App.of(context).podcasts.begun,
    'Episodes you began to hear are here until their end.',
  );
}

Widget _all(
  BuildContext context,
  String title,
  String from,
  List<Episode> Function() list,
  String empty,
) => _Plain(
  title: title,
  from: from,
  list: list,
  empty: empty,
  above: () {
    final all = list();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
      child: all.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  linesOf(App.of(context).podcasts, all),
                  style: context.note,
                ),
                const SizedBox(height: 14),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: PillButton(
                    'Play All',
                    icon: CupertinoIcons.play_fill,
                    wide: true,
                    onTap: () => playAll(context, all, from: from),
                  ),
                ),
              ],
            ),
    );
  },
  menu: (list) => [
    if (list.isNotEmpty) ...[
      MenuItem(
        'Download All',
        () => downloadEpisodes(context, list),
        icon: CupertinoIcons.cloud_download,
      ),
      MenuItem('Archive All', () async {
        if (await confirm(
              context,
              'Archive ${plural(list.length, 'episode')}?',
              'They leave this list and their downloads go.',
              'Archive',
            ) &&
            context.mounted) {
          archive(context, list, true);
        }
      }, icon: CupertinoIcons.archivebox),
    ],
  ],
);

class StarredPage extends StatelessWidget {
  const StarredPage({super.key});

  @override
  Widget build(BuildContext context) => _Plain(
    title: 'Starred',
    from: 'starred',
    list: () => App.of(context).podcasts.starred,
    empty: 'Star an episode to keep it at hand.',
    menu: (list) => [
      MenuItem(
        'Download All',
        () => downloadEpisodes(context, list),
        icon: CupertinoIcons.cloud_download,
      ),
    ],
  );
}

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    return _Plain(
      title: 'History',
      list: () => pods.history,
      empty: 'What you listened to.',
      under: (e) {
        final s = pods.state(e.id);
        return [
          if (s.heardAt != null) 'Heard ${dayWithin(s.heardAt!)}',
          if (!s.played && e.duration > s.seconds)
            '${span(e.duration - s.seconds)} left',
        ].join(', ');
      },
      more: (e) => [
        MenuItem(
          'Remove from History',
          () => pods.forget(e),
          icon: CupertinoIcons.clear_circled,
        ),
      ],
      menu: (_) => [
        MenuItem(
          'Clear History…',
          () async {
            if (await confirm(
              context,
              'Clear your history?',
              pods.pocketCasts.isSignedIn
                  ? 'On Pocket Casts too. Where you are in episodes stays.'
                  : 'Where you are in episodes stays.',
              'Clear',
            )) {
              pods.forgetAll();
            }
          },
          icon: CupertinoIcons.trash,
          destructive: true,
          apart: true,
        ),
      ],
    );
  }
}

/// What is offline, on its way, and what went wrong.
class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts, d = app.downloads;
    List<Episode> named(Iterable<String> keys) => [
      for (final k in keys)
        if (k.startsWith('episode:')) ?pods.episode(k.substring(8)),
    ];
    return _Plain(
      title: 'Downloads',
      from: 'downloads',
      list: () => [...named(d.active), ...named(d.failed), ...pods.downloaded],
      empty: 'Downloaded episodes play offline, and their ads are skipped.',
      above: () {
        final size = pods.downloaded.fold(
          0,
          (n, e) => n + (d['episode:${e.id}']?.size ?? 0),
        );
        final active = named(d.active).length;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
            [
              if (size > 0) bytes(size),
              if (active > 0) '$active on the way',
            ].join(', '),
            style: context.note,
          ),
        );
      },
      menu: (list) {
        final active = named(d.active), failed = named(d.failed);
        final played = [
          for (final e in pods.downloaded)
            if (pods.state(e.id).played) e,
        ];
        return [
          if (active.isNotEmpty)
            MenuItem('Stop All', () {
              for (final e in active) {
                d.stop('episode:${e.id}');
              }
            }, icon: CupertinoIcons.stop_circle),
          if (failed.isNotEmpty) ...[
            MenuItem('Try Failed Again', () {
              for (final e in failed) {
                unawaited(pods.download(e));
              }
            }, icon: CupertinoIcons.refresh),
            MenuItem('Forget Failed', () {
              for (final e in failed) {
                d.forgetProblem('episode:${e.id}');
              }
            }, icon: CupertinoIcons.xmark),
          ],
          if (played.isNotEmpty)
            MenuItem(
              'Remove Played Ones',
              () {
                for (final e in played) {
                  unawaited(pods.removeDownload(e));
                }
              },
              icon: CupertinoIcons.trash,
              destructive: true,
              apart: true,
            ),
        ];
      },
    );
  }
}
