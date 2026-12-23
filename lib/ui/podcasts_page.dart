import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../app.dart';
import '../core/text.dart';
import '../podcasts/feed.dart';
import '../podcasts/models.dart';
import 'podcast_pages.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// Shows that are followed, the lists, and new ones to find.
class PodcastsPage extends StatelessWidget {
  const PodcastsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads]),
      builder: (context, _) {
        final lists = <(String, IconData, List<Episode>, _List)>[
          ('Up Next', CupertinoIcons.text_insert, pods.upNext, _List.upNext),
          (
            'In Progress',
            CupertinoIcons.play_circle,
            pods.inProgress,
            _List.inProgress,
          ),
          (
            'New Releases',
            CupertinoIcons.sparkles,
            pods.newReleases,
            _List.fresh,
          ),
          ('Starred', CupertinoIcons.star, pods.starred, _List.starred),
          (
            'Downloaded',
            CupertinoIcons.cloud_download,
            pods.downloaded,
            _List.downloaded,
          ),
          ('History', CupertinoIcons.clock, pods.history, _List.history),
        ];
        final c = context.colors;
        return LargePage(
          title: 'Podcasts',
          back: false,
          onRefresh: pods.refresh,
          trailing: MoreButton(round: true, items: () => _menu(context)),
          slivers: [
            if (pods.problem != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
                  child: Text(
                    pods.problem!,
                    style: context.note.copyWith(color: red),
                  ),
                ),
              ),
            if (pods.shows.isEmpty)
              SliverToBoxAdapter(
                child: Empty(
                  'Follow a podcast',
                  kIsWeb
                      ? 'Search for shows, or bring an OPML file along.'
                      : 'Search for shows, bring an OPML file along, or sign '
                            'in to Pocket Casts to have yours here.',
                  icon: CupertinoIcons.antenna_radiowaves_left_right,
                  action: 'Discover',
                  onAction: () => push(context, const DiscoverPage()),
                ),
              ),
            SliverList.list(
              children: [
                for (final (title, icon, list, kind) in lists)
                  _ListRow(title, icon, list.length, () {
                    unawaited(push(context, EpisodesPage._(kind, title)));
                  }),
                if (pods.pocketCasts.isSignedIn)
                  _ListRow('Files', CupertinoIcons.doc, null, () {
                    unawaited(
                      push(context, const EpisodesPage._(_List.files, 'Files')),
                    );
                  }),
                _ListRow('Discover', CupertinoIcons.compass, null, () {
                  unawaited(push(context, const DiscoverPage()));
                }),
              ],
            ),
            if (pods.newReleases.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SectionTitle('Latest')),
              SliverList.builder(
                itemCount: pods.newReleases.take(5).length,
                itemBuilder: (_, i) => EpisodeTile(pods.newReleases[i]),
              ),
            ],
            if (pods.shows.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: SectionTitle(
                  'Shows',
                  trailing: pods.refreshing
                      ? CupertinoActivityIndicator(color: c.dim)
                      : null,
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: ShowGrid(pods.shows),
              ),
            ],
          ],
        );
      },
    );
  }

  List<MenuItem> _menu(BuildContext context) {
    final pods = App.of(context).podcasts;
    return [
      MenuItem('Add by Address…', () async {
        final url = await ask(
          context,
          'Add a Podcast',
          hint: 'https://…/feed.xml',
          action: 'Find',
        );
        if (url == null || url.isEmpty) return;
        try {
          final show = await pods.fromFeed(url);
          if (context.mounted) await push(context, ShowScreen(show));
        } catch (e) {
          if (context.mounted) say(context, '$e');
        }
      }, icon: CupertinoIcons.link),
      MenuItem('Import OPML…', () async {
        final f = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: const ['opml', 'xml'],
        );
        if (f == null) return;
        try {
          final n = await pods.importOpml(
            utf8.decode(await f.readAsBytes(), allowMalformed: true),
          );
          if (context.mounted) say(context, '${plural(n, 'show')} added');
        } catch (e) {
          if (context.mounted) say(context, 'This is not an OPML file.');
        }
      }, icon: CupertinoIcons.square_arrow_down),
      if (pods.shows.isNotEmpty)
        MenuItem('Export OPML…', () async {
          await FilePicker.saveFile(
            fileName: 'Canto Podcasts.opml',
            bytes: utf8.encode(writeOpml(pods.shows)),
            mimeType: 'text/x-opml',
          );
        }, icon: CupertinoIcons.square_arrow_up),
      MenuItem(
        'Look for New Episodes',
        () => pods.refresh(),
        icon: CupertinoIcons.refresh,
      ),
      MenuItem(
        'Settings',
        () => openSettings(context),
        icon: CupertinoIcons.gear,
        apart: true,
      ),
    ];
  }
}

class _ListRow extends StatelessWidget {
  const _ListRow(this.title, this.icon, this.count, this.onTap);
  final String title;
  final IconData icon;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tap(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(left: 20),
        child: Container(
          padding: const EdgeInsets.fromLTRB(0, 12, 20, 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.hair, width: .5)),
          ),
          child: Row(
            children: [
              SizedBox(width: 34, child: Icon(icon, size: 21, color: c.ink)),
              Expanded(child: Text(title, style: context.body)),
              if (count != null) Text('$count', style: context.note),
              const SizedBox(width: 8),
              Icon(CupertinoIcons.chevron_right, size: 15, color: c.dim),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows as a grid of their art.
class ShowGrid extends StatelessWidget {
  const ShowGrid(this.shows, {super.key});
  final List<Show> shows;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    return SliverLayoutBuilder(
      builder: (context, box) {
        final w = box.crossAxisExtent;
        final n = w < 560 ? 3 : (w / 150).floor();
        final tile = (w - 14 * (n - 1)) / n;
        return SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: n,
            crossAxisSpacing: 14,
            mainAxisSpacing: 14,
            mainAxisExtent: tile,
          ),
          itemCount: shows.length,
          itemBuilder: (context, i) => Tap(
            label: shows[i].title,
            onTap: () => push(context, ShowScreen(shows[i])),
            child: CoverView(
              pods.art(shows[i]),
              title: shows[i].title,
              square: true,
              radius: 6,
            ),
          ),
        );
      },
    );
  }
}

enum _List { upNext, inProgress, fresh, starred, downloaded, history, files }

/// One of the lists of episodes.
class EpisodesPage extends StatefulWidget {
  const EpisodesPage._(this._kind, this._title);
  final _List _kind;
  final String _title;
  @override
  State<EpisodesPage> createState() => _EpisodesPageState();
}

class _EpisodesPageState extends State<EpisodesPage> {
  List<Episode>? _files;
  String? _problem;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget._kind == _List.files && _files == null) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final f = await App.of(context).podcasts.pocketFiles();
      if (mounted) setState(() => _files = f);
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads]),
      builder: (context, _) {
        final list = switch (widget._kind) {
          _List.upNext => pods.upNext,
          _List.inProgress => pods.inProgress,
          _List.fresh => pods.newReleases,
          _List.starred => pods.starred,
          _List.downloaded => pods.downloaded,
          _List.history => pods.history,
          _List.files => _files ?? const [],
        };
        return LargePage(
          title: widget._title,
          onRefresh: widget._kind == _List.files ? _load : pods.refresh,
          slivers: [
            if (list.isEmpty)
              SliverToBoxAdapter(
                child:
                    widget._kind == _List.files &&
                        _files == null &&
                        _problem == null
                    ? const Padding(
                        padding: EdgeInsets.all(60),
                        child: CupertinoActivityIndicator(),
                      )
                    : Empty('Nothing here', _problem ?? _why),
              )
            else if (widget._kind == _List.upNext)
              SliverReorderableList(
                itemCount: list.length,
                onReorderItem: pods.move,
                itemBuilder: (context, i) =>
                    ReorderableDelayedDragStartListener(
                      key: ValueKey(list[i].id),
                      index: i,
                      child: ColoredBox(
                        color: context.colors.paper,
                        child: EpisodeTile(list[i]),
                      ),
                    ),
              )
            else
              SliverList.builder(
                itemCount: list.length,
                itemBuilder: (_, i) =>
                    EpisodeTile(list[i], key: ValueKey(list[i].id)),
              ),
          ],
        );
      },
    );
  }

  String get _why => switch (widget._kind) {
    _List.upNext =>
      'Add episodes from their menu. Hold one to move it in the line.',
    _List.inProgress => 'Episodes you started and did not finish.',
    _List.fresh => 'New episodes of the shows you follow.',
    _List.starred => 'Star an episode to keep it at hand.',
    _List.downloaded =>
      'Downloaded episodes play offline, and their ads are skipped.',
    _List.history => 'What you listened to.',
    _List.files => 'Files you added to Pocket Casts.',
  };
}

/// What others listen to.
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key});
  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  final _lists = <String, List<Show>>{};
  String? _problem;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    final pods = App.of(context).podcasts;
    final country =
        WidgetsBinding.instance.platformDispatcher.locale.countryCode
            ?.toLowerCase() ??
        'us';
    Future<void> add(String title, Future<List<Show>> Function() find) async {
      try {
        final l = await find();
        if (mounted) setState(() => _lists[title] = l);
      } catch (e) {
        if (mounted) setState(() => _problem = '$e');
      }
    }

    await Future.wait([
      // Pocket Casts does not answer web pages.
      if (!kIsWeb) ...[
        add('Featured', () => pods.pocketCasts.discover('featured')),
        add('Trending', () => pods.pocketCasts.discover('trending')),
      ],
      add('Most Played', () => pods.directory.top(country: country)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    final names = [
      for (final n in const ['Featured', 'Trending', 'Most Played'])
        if (_lists[n]?.isNotEmpty ?? false) n,
    ];
    return LargePage(
      title: 'Discover',
      onRefresh: _load,
      slivers: [
        if (names.isEmpty)
          SliverToBoxAdapter(
            child: _problem == null
                ? const Padding(
                    padding: EdgeInsets.all(60),
                    child: CupertinoActivityIndicator(),
                  )
                : Empty('Nothing to show', _problem!),
          ),
        for (final (i, n) in names.indexed) ...[
          SliverToBoxAdapter(child: SectionTitle(n, top: i == 0 ? 6 : 28)),
          if (n == 'Most Played')
            SliverList.builder(
              itemCount: _lists[n]!.length,
              itemBuilder: (_, i) => ShowRow(_lists[n]![i], rank: i + 1),
            )
          else
            SliverToBoxAdapter(
              child: SizedBox(
                height: 186,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: _lists[n]!.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 16),
                  itemBuilder: (context, i) {
                    final s = _lists[n]![i];
                    return Tap(
                      onTap: () => push(context, ShowScreen(s)),
                      child: SizedBox(
                        width: 136,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              height: 136,
                              child: CoverView(
                                pods.art(s),
                                title: s.title,
                                square: true,
                                radius: 6,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              s.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: context.note.copyWith(
                                color: context.colors.ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ],
    );
  }
}
