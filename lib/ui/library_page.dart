import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/library.dart';
import '../data/opened.dart';
import '../data/settings.dart';
import 'eink.dart';
import 'book_views.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// Lets someone pick book files from the device.
Future<void> addFiles(BuildContext context) async {
  final lib = App.of(context).library;
  final List<PlatformFile> files;
  try {
    files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['epub', 'pdf', 'cbz', 'kepub'],
    );
  } catch (e) {
    if (context.mounted) say(context, 'The files cannot be opened here.');
    return;
  }
  var n = 0;
  for (final f in files) {
    try {
      await addFile(lib, f.name, await f.readAsBytes());
      n++;
    } on FormatException catch (e) {
      if (context.mounted) say(context, e.message);
    }
  }
  if (n > 0 && context.mounted) say(context, '${plural(n, 'book')} added');
}

/// The shelf with everything, or with everything to listen to.
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key, this.audio = false});
  final bool audio;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library, s = app.settings;
    return ListenableBuilder(
      listenable: Listenable.merge([lib, s]),
      builder: (context, _) {
        final books = lib.sorted(
          audio ? lib.books.where((b) => b.audio) : lib.books,
        );
        final problem = lib.problems.entries.firstOrNull;
        return LargePage(
          title: audio ? 'Audiobooks' : 'Library',
          back: false,
          onRefresh: app.refresh,
          trailing: MoreButton(
            round: true,
            items: () => [
              MenuItem(
                'Grid',
                () => s.list = false,
                icon: CupertinoIcons.square_grid_2x2,
                checked: !s.list,
              ),
              MenuItem(
                'List',
                () => s.list = true,
                icon: CupertinoIcons.list_bullet,
                checked: s.list,
              ),
              for (final (i, b) in BookSort.values.indexed)
                MenuItem(
                  b.label,
                  () => s.sort = b,
                  checked: s.sort == b,
                  apart: i == 0,
                ),
              MenuItem(
                'Open Files…',
                () => addFiles(context),
                icon: CupertinoIcons.folder,
                apart: true,
              ),
              MenuItem(
                'Settings',
                () => openSettings(context),
                icon: CupertinoIcons.gear,
              ),
            ],
          ),
          slivers: [
            if (problem != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Tap(
                    onTap: () => openSettings(context),
                    child: Text(
                      '${lib.accounts.where((a) => a.id == problem.key).firstOrNull?.serverName ?? 'A server'}: '
                      '${problem.value}',
                      style: context.note.copyWith(color: red),
                    ),
                  ),
                ),
              ),
            if (!audio && context.room != Room.sidebar)
              const SliverToBoxAdapter(child: _CollectionsRow()),
            if (books.isEmpty)
              SliverToBoxAdapter(child: _Nothing(audio: audio))
            else
              BookShelf(books, square: audio),
          ],
        );
      },
    );
  }
}

class _Nothing extends StatelessWidget {
  const _Nothing({required this.audio});
  final bool audio;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    if (lib.syncing.isNotEmpty) {
      return const Padding(padding: EdgeInsets.all(60), child: Spinner());
    }
    if (lib.hasServer) {
      return Empty(
        audio ? 'No audiobooks yet' : 'No books yet',
        'What you add to your server shows up here. '
        '${onDesk ? 'Press the arrow above' : 'Pull down'} to look again.',
        icon: audio ? CupertinoIcons.headphones : CupertinoIcons.book,
      );
    }
    return Column(
      children: [
        Empty(
          audio ? 'Your audiobooks' : 'Your books',
          'Connect Audiobookshelf or BookOrbit to see your library here.',
          icon: audio ? CupertinoIcons.headphones : CupertinoIcons.book,
          action: 'Connect a Server',
          onAction: () => openSignIn(context),
        ),
        if (!audio)
          PillButton(
            'Open Files…',
            quiet: true,
            onTap: () => addFiles(context),
          ),
      ],
    );
  }
}

class _CollectionsRow extends StatelessWidget {
  const _CollectionsRow();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tap(
      onTap: () => push(context, const CollectionsPage()),
      child: Container(
        margin: const EdgeInsets.fromLTRB(20, 2, 20, 18),
        padding: const EdgeInsets.symmetric(vertical: 13),
        decoration: BoxDecoration(
          border: Border.symmetric(
            horizontal: BorderSide(color: c.hair, width: .5),
          ),
        ),
        child: Row(
          children: [
            Icon(CupertinoIcons.folder, size: 21, color: c.ink),
            const SizedBox(width: 12),
            Expanded(child: Text('Collections', style: context.body)),
            Icon(CupertinoIcons.chevron_right, size: 16, color: c.dim),
          ],
        ),
      ),
    );
  }
}

/// Books as covers or as a list, whichever is set.
class BookShelf extends StatelessWidget {
  const BookShelf(this.books, {super.key, this.square = false});
  final List<Book> books;
  final bool square;

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).settings;
    if (s.list) {
      return SliverList.separated(
        itemCount: books.length,
        separatorBuilder: (context, _) => Container(
          margin: const EdgeInsets.only(left: 88),
          height: .5,
          color: context.colors.hair,
        ),
        itemBuilder: (_, i) => BookRow(books[i], key: ValueKey(books[i].id)),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      sliver: SliverLayoutBuilder(
        builder: (context, box) {
          final w = box.crossAxisExtent;
          final n = w < 560 ? 2 : (w / 190).floor();
          final gap = w < 560 ? 28.0 : 32.0;
          final tile = (w - gap * (n - 1)) / n;
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: n,
              crossAxisSpacing: gap,
              mainAxisSpacing: 14,
              mainAxisExtent: tile * (square ? 1 : 1.5) + 34,
            ),
            itemCount: books.length,
            itemBuilder: (_, i) =>
                BookTile(books[i], key: ValueKey(books[i].id), square: square),
          );
        },
      ),
    );
  }
}

/// All the ways the books are grouped.
class CollectionsPage extends StatelessWidget {
  const CollectionsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    return ListenableBuilder(
      listenable: Listenable.merge([lib, app.downloads]),
      builder: (context, _) {
        Widget row(
          String title,
          IconData icon,
          int count,
          Widget page, {
          VoidCallback? onMore,
        }) => Tap(
          onTap: () => push(context, page),
          onLongPress: onMore,
          child: Padding(
            padding: const EdgeInsets.only(left: 20),
            child: Container(
              padding: const EdgeInsets.fromLTRB(0, 13, 20, 13),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: context.colors.hair, width: .5),
                ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 34,
                    child: Icon(icon, size: 21, color: context.colors.ink),
                  ),
                  Expanded(child: Text(title, style: context.body)),
                  Text('$count', style: context.note),
                  const SizedBox(width: 8),
                  Icon(
                    CupertinoIcons.chevron_right,
                    size: 15,
                    color: context.colors.dim,
                  ),
                ],
              ),
            ),
          ),
        );
        final own = lib.shelves.where((s) => s.id != wantShelf);
        return LargePage(
          title: 'Collections',
          trailing: IconTap(
            CupertinoIcons.plus,
            label: 'New collection',
            onTap: () => newCollection(context, const []),
          ),
          slivers: [
            SliverList.list(
              children: [
                row(
                  'Want to Read',
                  CupertinoIcons.arrow_right_circle,
                  lib.shelves.firstWhere((s) => s.id == wantShelf).books.length,
                  ShelfPage.of(
                    lib.shelves.firstWhere((s) => s.id == wantShelf),
                  ),
                ),
                for (final k in _Kind.values)
                  if (k.of(app).isNotEmpty)
                    row(
                      k.label,
                      k.icon,
                      k.of(app).length,
                      ShelfPage._(kind: k),
                    ),
                row(
                  'Series',
                  CupertinoIcons.square_stack_3d_up,
                  {
                    for (final b in lib.books)
                      if (b.series.isNotEmpty) b.series,
                  }.length,
                  const NamesPage(series: true),
                ),
                row(
                  'Authors',
                  CupertinoIcons.person,
                  {
                    for (final b in lib.books)
                      if (b.author.isNotEmpty) b.author,
                  }.length,
                  const NamesPage(series: false),
                ),
                if (own.isNotEmpty) const SectionTitle('My Collections'),
                for (final s in own)
                  row(
                    s.name,
                    CupertinoIcons.folder,
                    lib.on(s).length,
                    ShelfPage.of(s),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

enum _Kind {
  finished('Finished', CupertinoIcons.checkmark_circle),
  books('Books', CupertinoIcons.book),
  audio('Audiobooks', CupertinoIcons.headphones),
  pdf('PDFs', CupertinoIcons.doc),
  comics('Comics', CupertinoIcons.photo),
  downloaded('Downloaded', CupertinoIcons.cloud_download);

  const _Kind(this.label, this.icon);
  final String label;
  final IconData icon;

  List<Book> of(Services app) {
    final lib = app.library;
    return switch (this) {
      finished => lib.finished,
      books => [
        for (final b in lib.books)
          if (b.format == 'epub' || b.format == 'kepub') b,
      ],
      audio => [
        for (final b in lib.books)
          if (b.audio) b,
      ],
      pdf => [
        for (final b in lib.books)
          if (b.format == 'pdf') b,
      ],
      comics => [
        for (final b in lib.books)
          if (b.kindLabel == 'Comic') b,
      ],
      downloaded => [
        for (final b in lib.books)
          if (app.downloads.has('text:${b.id}') ||
              app.downloads.has('audio:${b.id}'))
            b,
      ],
    };
  }
}

/// One collection, series, author or kind.
class ShelfPage extends StatelessWidget {
  const ShelfPage._({this._shelf, this._kind, this._series, this._author});
  factory ShelfPage.of(Shelf s) => ShelfPage._(shelf: s.id);
  factory ShelfPage.series(String name) => ShelfPage._(series: name);
  factory ShelfPage.author(String name) => ShelfPage._(author: name);
  final String? _shelf;
  final _Kind? _kind;
  final String? _series;
  final String? _author;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    return ListenableBuilder(
      listenable: Listenable.merge([lib, app.settings, app.downloads]),
      builder: (context, _) {
        final shelf = lib.shelves.where((s) => s.id == _shelf).firstOrNull;
        final books = shelf != null
            ? lib.on(shelf)
            : _series != null
            ? lib.inSeries(_series)
            : _author != null
            ? lib.sorted(lib.by(_author))
            : _kind == _Kind.finished
            ? lib.finished
            : lib.sorted(_kind?.of(app) ?? const []);
        final own =
            shelf != null && shelf.id != wantShelf && shelf.account == null;
        return LargePage(
          title: shelf?.name ?? _series ?? _author ?? _kind?.label ?? '',
          trailing: own
              ? MoreButton(
                  round: true,
                  items: () => [
                    MenuItem('Rename…', () async {
                      final name = await ask(
                        context,
                        'Rename Collection',
                        text: shelf.name,
                      );
                      if (name != null && name.isNotEmpty) {
                        lib.renameShelf(shelf, name);
                      }
                    }, icon: CupertinoIcons.pencil),
                    MenuItem(
                      'Delete Collection…',
                      () async {
                        if (!await confirm(
                          context,
                          'Delete “${shelf.name}”?',
                          'The books in it stay in the library.',
                          'Delete',
                        )) {
                          return;
                        }
                        lib.removeShelf(shelf);
                        if (context.mounted) Navigator.pop(context);
                      },
                      icon: CupertinoIcons.trash,
                      destructive: true,
                    ),
                  ],
                )
              : null,
          slivers: [
            if (books.isEmpty)
              SliverToBoxAdapter(
                child: Empty(
                  'Nothing here yet',
                  _shelf == wantShelf
                      ? 'Add what you want to read or hear next from the '
                            'menu of any book.'
                      : 'Add books from their menu.',
                ),
              )
            else ...[
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              BookShelf(books, square: _kind == _Kind.audio),
            ],
          ],
        );
      },
    );
  }
}

/// Every series, or every author.
class NamesPage extends StatelessWidget {
  const NamesPage({super.key, required this.series});
  final bool series;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    final groups = <String, List<Book>>{};
    for (final b in lib.books) {
      final name = series ? b.series : b.author;
      if (name.isNotEmpty) (groups[name] ??= []).add(b);
    }
    final names = groups.keys.toList()
      ..sort((a, b) => sortTitle(a).compareTo(sortTitle(b)));
    return LargePage(
      title: series ? 'Series' : 'Authors',
      slivers: [
        SliverList.builder(
          itemCount: names.length,
          itemBuilder: (context, i) {
            final books = groups[names[i]]!;
            return Tap(
              onTap: () => push(
                context,
                series
                    ? ShelfPage.series(names[i])
                    : ShelfPage.author(names[i]),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      height: 60,
                      child: CoverView(
                        lib.cover(books.first),
                        title: books.first.title,
                        radius: 3,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(child: Text(names[i], style: context.body)),
                    Text('${books.length}', style: context.note),
                    const SizedBox(width: 8),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 15,
                      color: context.colors.dim,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
