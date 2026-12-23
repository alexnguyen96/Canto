import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/text.dart';
import '../podcasts/choices.dart';
import '../podcasts/models.dart';
import '../podcasts/playlists.dart';
import 'episodes.dart';
import 'files_page.dart';
import 'podcasts_page.dart';
import 'stats_page.dart';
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
    ),
    MenuItem(
      'Oldest First',
      () => pods.setLine(by((a, b) => a.published.compareTo(b.published))),
      icon: CupertinoIcons.arrow_up_arrow_down,
    ),
    MenuItem(
      'Download All',
      () => downloadEpisodes(context, list),
      icon: CupertinoIcons.cloud_download,
      apart: true,
    ),
    MenuItem('Save as Playlist…', () async {
      final name = await ask(
        context,
        'Save as Playlist',
        text: 'Up Next, ${day(DateTime.now())}',
        hint: 'Name',
      );
      if (name == null) return;
      final p = Playlist(
        id: newId(),
        title: name.isEmpty ? 'Up Next' : name,
        byHand: true,
        order: ListOrder.own,
      );
      pods
        ..savePlaylist(p)
        ..addTo(pods.playlist(p.id)!, list);
      if (context.mounted) say(context, 'Saved');
    }, icon: CupertinoIcons.music_note_list),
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

/// Everything about episodes that is not a playlist.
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
                'Bookmarks',
                CupertinoIcons.bookmark,
                () => push(context, const BookmarksPage()),
                count: pods.bookmarks.length,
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
              NavRow(
                'Statistics',
                CupertinoIcons.chart_bar,
                () => push(context, const StatsPage()),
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
                  child: CupertinoSearchTextField(
                    controller: _text,
                    placeholder: 'Search ${widget.title}',
                    style: context.body,
                  ),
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

/// Places in episodes, from everywhere.
class BookmarksPage extends StatefulWidget {
  const BookmarksPage({super.key});
  @override
  State<BookmarksPage> createState() => _BookmarksPageState();
}

class _BookmarksPageState extends State<BookmarksPage> {
  final _text = TextEditingController();
  bool _byShow = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, _text]),
      builder: (context, _) {
        final all = pods.bookmarks, q = _text.text.trim();
        String show(Bookmark b) => pods.show(b.show)?.title ?? '';
        final list = [
          for (final b in all)
            if (q.isEmpty ||
                matches(
                  q,
                  '${b.title} ${pods.episode(b.episode)?.title} ${show(b)}',
                ))
              b,
        ];
        if (_byShow) {
          list.sort((a, b) {
            final n = sortTitle(show(a)).compareTo(sortTitle(show(b)));
            return n != 0 ? n : b.created.compareTo(a.created);
          });
        }
        return LargePage(
          title: 'Bookmarks',
          trailing: all.length < 2
              ? null
              : MoreButton(
                  round: true,
                  items: () => [
                    MenuItem(
                      'Newest First',
                      () => setState(() => _byShow = false),
                      checked: !_byShow,
                    ),
                    MenuItem(
                      'By Show',
                      () => setState(() => _byShow = true),
                      checked: _byShow,
                    ),
                  ],
                ),
          slivers: [
            if (all.length > 10)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
                  child: CupertinoSearchTextField(
                    controller: _text,
                    placeholder: 'Search Bookmarks',
                    style: context.body,
                  ),
                ),
              ),
            if (list.isEmpty)
              const SliverToBoxAdapter(
                child: Empty(
                  'Nothing here',
                  'Add bookmarks in the player while an episode plays.',
                ),
              ),
            SliverList.builder(
              itemCount: list.length,
              itemBuilder: (context, i) => _MarkRow(list[i]),
            ),
          ],
        );
      },
    );
  }
}

class _MarkRow extends StatelessWidget {
  const _MarkRow(this.mark);
  final Bookmark mark;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts, c = context.colors;
    final e = pods.episode(mark.episode), show = pods.show(mark.show);
    void play() => e == null
        ? say(context, 'This episode is no longer known here.')
        : unawaited(app.player.playEpisode(e, at: mark.seconds.toDouble()));
    return Builder(
      builder: (context) => Tap(
        onTap: play,
        onLongPress: () =>
            showMenuAt(context, markMenu(context, mark, onPlay: play)),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.hair, width: .5)),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 48,
                height: 48,
                child: CoverView(
                  pods.art(show, e),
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
                    Text(
                      mark.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.strong.copyWith(fontSize: 15.5),
                    ),
                    Text(
                      e?.title ?? show?.title ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.note,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                clock(mark.seconds.toDouble()),
                style: context.note.copyWith(
                  color: c.ink,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

List<MenuItem> markMenu(
  BuildContext context,
  Bookmark mark, {
  VoidCallback? onPlay,
}) {
  final pods = App.of(context).podcasts, e = pods.episode(mark.episode);
  final address = e == null
      ? null
      : addressOf(pods, e, mark.seconds.toDouble());
  return [
    if (onPlay != null)
      MenuItem('Play from Here', onPlay, icon: CupertinoIcons.play),
    MenuItem('Rename…', () async {
      final t = await ask(
        context,
        'Rename Bookmark',
        text: mark.title,
        hint: 'Name',
      );
      if (t != null && t.isNotEmpty) pods.renameMark(mark, t);
    }, icon: CupertinoIcons.pencil),
    if (address != null)
      MenuItem(
        'Share…',
        () => shareText(context, '${mark.title}\n${e!.title}\n$address'),
        icon: CupertinoIcons.share,
      ),
    MenuItem(
      'Delete',
      () => pods.deleteMark(mark),
      icon: CupertinoIcons.trash,
      destructive: true,
      apart: true,
    ),
  ];
}
