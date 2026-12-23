import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/text.dart';
import '../podcasts/choices.dart';
import '../podcasts/models.dart';
import '../podcasts/playlists.dart';
import '../podcasts/podcasts.dart';
import 'episodes.dart';
import 'podcasts_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// Pocket Casts numbers its pictures by kind and colour, five colours each.
const _pictures = [
  CupertinoIcons.list_bullet,
  CupertinoIcons.play_circle,
  CupertinoIcons.sparkles,
  CupertinoIcons.cloud_download,
  CupertinoIcons.circle_grid_3x3,
  CupertinoIcons.headphones,
  CupertinoIcons.videocam,
  CupertinoIcons.star,
];

IconData pictureOf(Playlist p) => switch (p.id) {
  // Theirs look alike; the names tell what they are.
  _ when p.id == Playlist.starters[0].id => CupertinoIcons.sparkles,
  _ when p.id == Playlist.starters[1].id => CupertinoIcons.play_circle,
  _ when p.byHand => CupertinoIcons.music_note_list,
  _ => _pictures[(p.icon ~/ 5).clamp(0, _pictures.length - 1)],
};

/// The episodes of a playlist.
class PlaylistPage extends StatefulWidget {
  const PlaylistPage(this.id, {super.key});
  final String id;
  @override
  State<PlaylistPage> createState() => _PlaylistPageState();
}

class _PlaylistPageState extends State<PlaylistPage> {
  final _selection = Selection();
  bool _ordering = false;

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
        final p = pods.playlist(widget.id);
        if (p == null) {
          return const LargePage(
            title: 'Playlist',
            slivers: [
              SliverToBoxAdapter(
                child: Empty('Gone', 'This playlist was deleted.'),
              ),
            ],
          );
        }
        final list = pods.episodesOf(p), from = 'playlist:${p.id}';
        return LargePage(
          title: p.title,
          onRefresh: pods.refresh,
          trailing: _ordering
              ? Tap(
                  minSize: 36,
                  onTap: () => setState(() => _ordering = false),
                  child: Text('Done', style: context.strong),
                )
              : MoreButton(round: true, items: () => _menu(p, list)),
          footer: _selection.on
              ? SelectionBar(_selection, list, playlist: p.byHand ? p : null)
              : null,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!p.byHand)
                      Text(
                        p.about((id) => pods.show(id)?.title ?? '1 show'),
                        style: context.note,
                      ),
                    if (list.isNotEmpty) ...[
                      Text(linesOf(pods, list), style: context.note),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: PillButton(
                              'Play All',
                              icon: CupertinoIcons.play_fill,
                              wide: true,
                              onTap: () => playAll(context, list, from: from),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: PillButton(
                              p.byHand ? 'Add' : 'Edit',
                              icon: p.byHand
                                  ? CupertinoIcons.plus
                                  : CupertinoIcons.slider_horizontal_3,
                              quiet: true,
                              wide: true,
                              onTap: () => p.byHand
                                  ? showPages(context, AddEpisodes(p.id))
                                  : editPlaylist(context, p),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (list.isEmpty)
              SliverToBoxAdapter(
                child: pods.isReady
                    ? Empty(
                        'Nothing here',
                        p.byHand
                            ? 'Add episodes here, or from the menu of any '
                                  'episode.'
                            : 'No episode fits right now.',
                        action: p.byHand ? 'Add Episodes' : 'Edit',
                        onAction: () => p.byHand
                            ? showPages(context, AddEpisodes(p.id))
                            : editPlaylist(context, p),
                      )
                    : const Waiting(),
              )
            else
              EpisodeSliver(
                list,
                from: from,
                selection: _selection,
                onMove: _ordering
                    ? (a, b) => pods.moveWithin(pods.playlist(p.id)!, a, b)
                    : null,
                menu: p.byHand
                    ? (e) => [
                        MenuItem(
                          'Remove from Playlist',
                          () => pods.removeFrom(pods.playlist(p.id)!, e),
                          icon: CupertinoIcons.minus_circle,
                        ),
                      ]
                    : null,
              ),
          ],
        );
      },
    );
  }

  List<MenuItem> _menu(Playlist p, List<Episode> list) {
    final app = App.of(context), pods = app.podcasts;
    return [
      if (list.isNotEmpty) ...[
        MenuItem(
          'Select Episodes',
          _selection.start,
          icon: CupertinoIcons.checkmark_circle,
        ),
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
              mounted) {
            archive(context, list, true);
          }
        }, icon: CupertinoIcons.archivebox),
      ],
      if (p.byHand && list.length > 1)
        MenuItem(
          'Put in Order',
          () => setState(() => _ordering = true),
          icon: CupertinoIcons.line_horizontal_3,
        ),
      for (final (i, o) in ListOrder.values.indexed)
        if (o != ListOrder.own || p.byHand)
          MenuItem(
            o.label,
            () => pods.savePlaylist(p.copyWith(order: o)),
            checked: p.order == o,
            apart: i == 0,
          ),
      MenuItem(
        'Edit…',
        () => editPlaylist(context, p),
        icon: CupertinoIcons.slider_horizontal_3,
        apart: true,
      ),
      MenuItem(
        'Delete…',
        () async {
          if (!await confirm(
            context,
            'Delete ${p.title}?',
            'The episodes stay with their shows.',
            'Delete',
          )) {
            return;
          }
          pods.deletePlaylist(p);
          if (mounted) Navigator.pop(context);
        },
        icon: CupertinoIcons.trash,
        destructive: true,
      ),
    ];
  }
}

/// Plays a list from its start, with the rest behind in Up Next.
Future<void> playAll(
  BuildContext context,
  List<Episode> list, {
  String? from,
}) async {
  if (list.isEmpty) return;
  final app = App.of(context), pods = app.podcasts;
  final line = pods.upNext;
  if (line.length > 1 &&
      !await confirm(
        context,
        'Replace Up Next?',
        '${plural(line.length, 'episode')} in it make way for '
            '${plural(list.length, 'episode')}.',
        'Replace',
      )) {
    return;
  }
  final some = list.take(200).toList();
  pods.setLine(some);
  await app.player.playEpisode(some.first, from: from);
}

/// Makes a playlist, or changes one.
Future<void> editPlaylist(BuildContext context, [Playlist? p]) =>
    showPages(context, _Editor(p));

class _Editor extends StatefulWidget {
  const _Editor(this.playlist);
  final Playlist? playlist;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late Playlist _p =
      widget.playlist ??
      Playlist(id: newId(), title: '', unplayed: true, partly: true);
  late final _name = TextEditingController(text: _p.title);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _set(Playlist p) => setState(() => _p = p);

  void _save() {
    final name = _name.text.trim();
    App.of(context).podcasts
        .savePlaylist(_p.copyWith(title: name.isEmpty ? 'Playlist' : name));
    if (_p.download > 0) {
      unawaited(App.of(context).podcasts.keepOffline());
    }
    Navigator.of(context, rootNavigator: true).pop();
  }

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts, p = _p;
    final isNew = widget.playlist == null;
    final fits = pods.pickedBy(p);
    return SheetPage(
      isNew ? 'New Playlist' : 'Edit Playlist',
      root: true,
      done: 'Save',
      onDone: _save,
      [
        if (isNew)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: Choice<bool>(
              value: p.byHand,
              options: const {false: 'By Rules', true: 'By Hand'},
              onChanged: (v) => _set(
                Playlist(
                  id: p.id,
                  title: '',
                  byHand: v,
                  order: v ? ListOrder.own : ListOrder.newest,
                  unplayed: !v,
                  partly: !v,
                ),
              ),
            ),
          ),
        Group(
          footer: p.byHand && isNew
              ? 'Add episodes from their menus, or on the playlist itself.'
              : null,
          children: [Field(_name, 'Name', last: true, autofocus: isNew)],
        ),
        if (!p.byHand) ...[
          Group(
            title: 'Episodes',
            children: [
              GroupRow(
                'Shows',
                value: p.shows.isEmpty ? 'All' : '${p.shows.length}',
                onTap: () => push(
                  context,
                  ShowPicker(
                    title: 'Shows',
                    picked: p.shows.toSet(),
                    all: 'All Shows, Also New Ones',
                    onChanged: (ids) => _set(p.copyWith(shows: [...ids])),
                  ),
                ),
              ),
              SwitchRow(
                'Unplayed',
                p.unplayed,
                (v) => _set(p.copyWith(unplayed: v)),
              ),
              SwitchRow(
                'In Progress',
                p.partly,
                (v) => _set(p.copyWith(partly: v)),
              ),
              SwitchRow('Played', p.played, (v) => _set(p.copyWith(played: v))),
              SwitchRow(
                'Only Starred',
                p.starred,
                (v) => _set(p.copyWith(starred: v)),
              ),
              Pick(
                'Came Out',
                {
                  for (final h in {...Playlist.spans, p.hours})
                    h: Playlist.spanOf(h),
                },
                p.hours,
                (v) => _set(p.copyWith(hours: v)),
              ),
              Pick(
                'Downloaded',
                const {0: 'Either Way', 1: 'Yes', 2: 'No'},
                p.downloaded == p.notDownloaded
                    ? 0
                    : p.downloaded
                    ? 1
                    : 2,
                (v) =>
                    _set(p.copyWith(downloaded: v == 1, notDownloaded: v == 2)),
              ),
              Pick(
                'Media',
                {for (final m in Medium.values) m: m.label},
                p.medium,
                (v) => _set(p.copyWith(medium: v)),
              ),
            ],
          ),
          Group(
            children: [
              SwitchRow(
                'By Length',
                p.byLength,
                (v) => _set(
                  p.copyWith(
                    byLength: v,
                    longer: v && p.longer == 0 && p.shorter == 0 ? 20 : null,
                    shorter: v && p.longer == 0 && p.shorter == 0 ? 40 : null,
                  ),
                ),
              ),
              if (p.byLength) ...[
                StepRow(
                  'Longer Than',
                  '${p.longer} min',
                  onLess: p.longer < 5
                      ? null
                      : () => _set(p.copyWith(longer: p.longer - 5)),
                  onMore: p.longer + 5 >= p.shorter
                      ? null
                      : () => _set(p.copyWith(longer: p.longer + 5)),
                ),
                StepRow(
                  'Shorter Than',
                  '${p.shorter} min',
                  onLess: p.shorter - 5 <= p.longer
                      ? null
                      : () => _set(p.copyWith(shorter: p.shorter - 5)),
                  onMore: () => _set(p.copyWith(shorter: p.shorter + 5)),
                ),
              ],
            ],
          ),
        ],
        Group(
          footer: 'Keeping episodes offline is for this device only.',
          children: [
            Pick(
              'Order',
              {
                for (final o in ListOrder.values)
                  if (p.byHand || o != ListOrder.own) o: o.label,
              },
              p.order,
              (v) => _set(p.copyWith(order: v)),
            ),
            SwitchRow(
              'Show Archived',
              p.archived,
              (v) => _set(p.copyWith(archived: v)),
            ),
            Pick(
              'Keep Offline',
              {
                0: 'Off',
                for (final n in const [3, 5, 10, 20, 50]) n: 'First $n',
              },
              p.download,
              (v) => _set(p.copyWith(download: v)),
            ),
          ],
        ),
        if (!p.byHand)
          Group(
            title: fits.isEmpty
                ? 'No episode fits right now'
                : '${plural(fits.length, 'episode')} '
                      '${fits.length == 1 ? 'fits' : 'fit'} right now',
            children: [
              for (final e in fits.take(5))
                GroupRow(e.title, about: pods.show(e.show)?.title),
            ],
          ),
      ],
    );
  }
}

/// Picks some of the followed shows.
class ShowPicker extends StatefulWidget {
  const ShowPicker({
    super.key,
    required this.title,
    required this.picked,
    required this.onChanged,
    this.all,
  });
  final String title;
  final Set<String> picked;
  final ValueChanged<Set<String>> onChanged;

  /// What picking none is called, where that means something.
  final String? all;
  @override
  State<ShowPicker> createState() => _ShowPickerState();
}

class _ShowPickerState extends State<ShowPicker> {
  late final _ids = {...widget.picked};

  void _change(VoidCallback what) {
    setState(what);
    widget.onChanged({..._ids});
  }

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    return SheetPage(
      widget.title,
      const [],
      slivers: [
        if (widget.all != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Group(
                children: [
                  SwitchRow(
                    widget.all!,
                    _ids.isEmpty,
                    (v) => _change(() {
                      _ids.clear();
                      if (!v) _ids.addAll(pods.shows.map((s) => s.id));
                    }),
                  ),
                ],
              ),
            ),
          ),
        SliverList.builder(
          itemCount: pods.shows.length,
          itemBuilder: (context, i) {
            final s = pods.shows[i], on = _ids.contains(s.id);
            return CheckRow(
              s,
              on: on,
              onTap: () =>
                  _change(() => on ? _ids.remove(s.id) : _ids.add(s.id)),
            );
          },
        ),
      ],
    );
  }
}

/// A show with a circle to tick.
class CheckRow extends StatelessWidget {
  const CheckRow(this.show, {super.key, required this.on, required this.onTap});
  final Show show;

  /// Null for a row that leads on.
  final bool? on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 7),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            height: 44,
            child: CoverView(
              App.of(context).podcasts.art(show),
              title: show.title,
              square: true,
              shadow: false,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              show.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.body,
            ),
          ),
          Icon(
            switch (on) {
              true => CupertinoIcons.checkmark_circle_fill,
              false => CupertinoIcons.circle,
              null => CupertinoIcons.chevron_right,
            },
            size: on == null ? 15 : 23,
            color: on ?? false ? context.colors.ink : context.colors.dim,
          ),
        ],
      ),
    ),
  );
}

/// Shows, then their episodes, to put into a playlist made by hand.
class AddEpisodes extends StatelessWidget {
  const AddEpisodes(this.playlist, {super.key});
  final String playlist;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    return SheetPage(
      'Add Episodes',
      const [],
      root: true,
      slivers: [
        SliverList.builder(
          itemCount: pods.shows.length,
          itemBuilder: (context, i) => CheckRow(
            pods.shows[i],
            on: null,
            onTap: () => push(context, _AddFrom(playlist, pods.shows[i])),
          ),
        ),
      ],
    );
  }
}

class _AddFrom extends StatefulWidget {
  const _AddFrom(this.playlist, this.show);
  final String playlist;
  final Show show;
  @override
  State<_AddFrom> createState() => _AddFromState();
}

class _AddFromState extends State<_AddFrom> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, _text]),
      builder: (context, _) {
        final p = pods.playlist(widget.playlist), q = _text.text.trim();
        final there = {
          for (final e in p?.entries ?? const <Entry>[]) e.episode.id,
        };
        final list = [
          for (final e
              in pods.pageNow(widget.show.id)?.episodes ?? const <Episode>[])
            if (q.isEmpty || matches(q, e.title)) e,
        ];
        return SheetPage(
          widget.show.title,
          const [],
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: CupertinoSearchTextField(
                  controller: _text,
                  placeholder: 'Search Episodes',
                  style: context.body,
                ),
              ),
            ),
            SliverList.builder(
              itemCount: list.length,
              itemBuilder: (context, i) {
                final e = list[i], on = there.contains(e.id);
                return Tap(
                  onTap: p == null
                      ? null
                      : () => on ? pods.removeFrom(p, e) : pods.addTo(p, [e]),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 9,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                e.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: context.small,
                              ),
                              Text(episodeLine(pods, e), style: context.note),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Icon(
                          on
                              ? CupertinoIcons.checkmark_circle_fill
                              : CupertinoIcons.plus_circle,
                          size: 23,
                          color: on ? context.colors.ink : context.colors.dim,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }
}

/// Makes a folder, or changes one.
Future<void> editFolder(BuildContext context, [Folder? f]) =>
    showPages(context, _FolderEditor(f));

class _FolderEditor extends StatefulWidget {
  const _FolderEditor(this.folder);
  final Folder? folder;
  @override
  State<_FolderEditor> createState() => _FolderEditorState();
}

class _FolderEditorState extends State<_FolderEditor> {
  late final _name = TextEditingController(text: widget.folder?.name);
  Set<String>? _ids;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save(Podcasts pods) {
    final f = widget.folder, name = _name.text.trim();
    pods.saveFolder(
      f == null
          ? Folder(
              id: newId(),
              name: name.isEmpty ? 'Folder' : name,
              position: pods.home.length,
              added: DateTime.now().millisecondsSinceEpoch,
              order: App.of(context).settings.showOrder,
            )
          : f.copyWith(name: name.isEmpty ? f.name : name),
      _ids,
    );
    Navigator.of(context, rootNavigator: true).pop();
  }

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts, f = widget.folder;
    final ids = _ids ??= {
      if (f != null)
        for (final s in pods.showsIn(f)) s.id,
    };
    return SheetPage(
      f == null ? 'New Folder' : 'Edit Folder',
      const [],
      root: true,
      done: 'Save',
      onDone: () => _save(pods),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Group(
              children: [
                Field(_name, 'Name', last: true, autofocus: f == null),
              ],
            ),
          ),
        ),
        SliverList.builder(
          itemCount: pods.shows.length,
          itemBuilder: (context, i) {
            final s = pods.shows[i], on = ids.contains(s.id);
            return CheckRow(
              s,
              on: on,
              onTap: () =>
                  setState(() => on ? ids.remove(s.id) : ids.add(s.id)),
            );
          },
        ),
      ],
    );
  }
}

/// The shows of a folder.
class FolderPage extends StatelessWidget {
  const FolderPage(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.settings]),
      builder: (context, _) {
        final f = pods.folder(id);
        final shows = f == null ? const <Show>[] : pods.showsIn(f);
        return LargePage(
          title: f?.name ?? 'Folder',
          onRefresh: pods.refresh,
          trailing: f == null
              ? null
              : MoreButton(
                  round: true,
                  items: () => [
                    MenuItem(
                      'Edit…',
                      () => editFolder(context, f),
                      icon: CupertinoIcons.pencil,
                    ),
                    if (shows.length > 1)
                      MenuItem(
                        'Put in Order…',
                        () => arrangeShows(context, within: f),
                        icon: CupertinoIcons.line_horizontal_3,
                      ),
                    for (final (i, o) in ShowOrder.values.indexed)
                      MenuItem(
                        o.label,
                        () => pods.saveFolder(f.copyWith(order: o)),
                        checked: f.order == o,
                        apart: i == 0,
                      ),
                    MenuItem(
                      'Delete…',
                      () async {
                        if (!await confirm(
                          context,
                          'Delete ${f.name}?',
                          'Its shows stay followed.',
                          'Delete',
                        )) {
                          return;
                        }
                        pods.deleteFolder(f);
                        if (context.mounted) Navigator.pop(context);
                      },
                      icon: CupertinoIcons.trash,
                      destructive: true,
                      apart: true,
                    ),
                  ],
                ),
          slivers: [
            if (shows.isEmpty)
              SliverToBoxAdapter(
                child: Empty(
                  'Nothing here',
                  'Put some of your shows into it.',
                  action: f == null ? null : 'Add Shows',
                  onAction: () => editFolder(context, f),
                ),
              )
            else
              ShowsSliver(shows),
          ],
        );
      },
    );
  }
}

/// Lets the user drag shows and folders into an order of their own.
Future<void> arrangeShows(BuildContext context, {Folder? within}) =>
    showSheet<void>(context, (_) => _Arrange(within));

class _Arrange extends StatefulWidget {
  const _Arrange(this.within);
  final Folder? within;
  @override
  State<_Arrange> createState() => _ArrangeState();
}

class _ArrangeState extends State<_Arrange> {
  List<Object>? _list;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    final list = _list ??= widget.within == null
        ? [...pods.home]
        : [...pods.showsIn(widget.within!)];
    return SheetPage(
      'Put in Order',
      const [],
      root: true,
      onDone: () {
        pods.arrange(list, within: widget.within);
        Navigator.of(context, rootNavigator: true).pop();
      },
      slivers: [
        SliverReorderableList(
          itemCount: list.length,
          onReorderItem: (a, b) =>
              setState(() => list.insert(b, list.removeAt(a))),
          proxyDecorator: (child, _, _) =>
              ColoredBox(color: context.colors.card, child: child),
          itemBuilder: (context, i) {
            final x = list[i];
            return Padding(
              key: ValueKey(x is Show ? x.id : (x as Folder).id),
              padding: const EdgeInsets.fromLTRB(20, 6, 8, 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: x is Show
                        ? CoverView(
                            pods.art(x),
                            title: x.title,
                            square: true,
                            shadow: false,
                          )
                        : FolderFace(x as Folder, small: true),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      x is Show ? x.title : (x as Folder).name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.body,
                    ),
                  ),
                  Handle(i),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
