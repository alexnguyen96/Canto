import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/text.dart';
import '../podcasts/choices.dart';
import '../podcasts/models.dart';
import '../podcasts/podcasts.dart';
import 'episodes.dart';
import 'podcasts_page.dart';
import 'theme.dart';
import 'widgets.dart';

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
      cancel: true,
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
                      style: context.label,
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

/// A show with a circle to tick.
class CheckRow extends StatelessWidget {
  const CheckRow(this.show, {super.key, required this.on, required this.onTap});
  final Show show;
  final bool on;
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
              style: context.label,
            ),
          ),
          Icon(
            on ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
            size: 23,
            color: on ? context.colors.ink : context.colors.dim,
          ),
        ],
      ),
    ),
  );
}
