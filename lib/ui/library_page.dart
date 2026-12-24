import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/library.dart';
import '../data/opened.dart';
import '../data/settings.dart';
import 'book_page.dart';
import 'book_views.dart';
import 'eink.dart';
import 'servers.dart';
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

/// The books, or the audiobooks: every way they are grouped, then all of them.
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key, this.audio = false});
  final bool audio;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library, s = app.settings;
    return WhileSeen(
      listenable: Listenable.merge([lib, s, app.downloads]),
      builder: (context) {
        final lens = Lens(audio: audio, origin: _origin(lib, s));
        final books = lib.sorted(lib.sections.all(lens));
        return LargePage(
          title: audio ? 'Audiobooks' : 'Books',
          back: false,
          onRefresh: app.refresh,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ServerSign(),
              MoreButton(round: true, items: () => _menu(context, s)),
            ],
          ),
          slivers: [
            SliverList.list(
              children: [
                _Origins(audio: audio, now: lens.origin),
                if (books.isNotEmpty) ...[
                  _Tiles(_tiles(app, lens), lens),
                  if (audio)
                    for (final x in Section.forAudio)
                      SectionRow(x, lens, page: 'audio'),
                  _Shelves(lens),
                  SectionTitle(
                    audio ? 'All Audiobooks' : 'All Books',
                    trailing: Tap(
                      minSize: 34,
                      onTap: () => showMenuAt(context, _sorts(s)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(s.sort.label, style: context.note),
                          const SizedBox(width: 4),
                          Icon(
                            CupertinoIcons.chevron_down,
                            size: 12,
                            color: context.colors.dim,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (books.isEmpty)
              SliverToBoxAdapter(child: _Nothing(audio: audio))
            else
              BookShelf(books, square: audio),
          ],
        );
      },
    );
  }

  /// What was chosen, as long as it is still there.
  String _origin(Library lib, Settings s) {
    final origin = s.origin(audio: audio);
    return lib.accounts.any((a) => a.id == origin.split('/').first)
        ? origin
        : '';
  }

  static List<MenuItem> _sorts(Settings s) => [
    for (final b in BookSort.values)
      MenuItem(b.label, () => s.sort = b, checked: s.sort == b),
  ];

  List<MenuItem> _menu(BuildContext context, Settings s) => [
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
    if (audio)
      MenuItem(
        'Choose Sections…',
        () => chooseSections(context, 'audio', Section.forAudio),
        icon: CupertinoIcons.rectangle_grid_1x2,
        apart: true,
      ),
    MenuItem(
      'Open Files…',
      () => addFiles(context),
      icon: CupertinoIcons.folder,
      apart: !audio,
    ),
    MenuItem(
      'Settings',
      () => openSettings(context),
      icon: CupertinoIcons.gear,
    ),
  ];

  List<_Tile> _tiles(Services app, Lens lens) {
    final x = app.library.sections;
    return [
      for (final k in _Kind.values)
        if (k.belongs(audio: audio))
          // The two that people look for are there from the start.
          if (k.of(app, lens).length case final n
              when n > 0 || k == _Kind.want || k == _Kind.finished)
            _Tile(k.label, k.icon, n, ShelfPage._(kind: k, lens: lens)),
      for (final g in Facet.values)
        if (g != Facet.narrators || audio)
          if (x.bundles(g, lens).length case final n when n > 0)
            _Tile(g.label, iconOf(g), n, NamesPage(g, lens: lens)),
      if (!audio)
        if (app.library.highlighted.where(lens.holds).length case final n
            when n > 0)
          _Tile(
            'Highlights',
            CupertinoIcons.pencil_outline,
            n,
            const HighlightsPage(),
          ),
    ];
  }
}

IconData iconOf(Facet g) => switch (g) {
  Facet.series => CupertinoIcons.square_stack_3d_up,
  Facet.authors => CupertinoIcons.person,
  Facet.narrators => CupertinoIcons.mic,
  Facet.genres => CupertinoIcons.book_circle,
  Facet.tags => CupertinoIcons.tag,
};

IconData iconOfShelf(Shelf s) => switch (s.kind) {
  ShelfKind.collection => CupertinoIcons.folder,
  ShelfKind.playlist => CupertinoIcons.music_note_list,
  ShelfKind.smart => CupertinoIcons.wand_stars,
};

/// Which server's books to show, and which of its libraries.
class _Origins extends StatelessWidget {
  const _Origins({required this.audio, required this.now});
  final bool audio;
  final String now;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    final all = lib.sections.all(Lens(audio: audio));
    final accounts = [
      for (final a in lib.accounts)
        if (all.any((b) => b.account == a.id)) a,
    ];
    if (accounts.isEmpty) return const SizedBox();
    void pick(String origin) => app.settings.setOrigin(origin, audio: audio);
    // With a single server, its libraries are what there is to choose from.
    final account = accounts.length == 1
        ? accounts.single
        : accounts.where((a) => a.id == now.split('/').first).firstOrNull;
    final libraries = [
      if (account != null)
        for (final l in lib.librariesOf(account))
          if (all.any((b) => b.account == account.id && b.library == l.id)) l,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        children: [
          if (accounts.length > 1)
            Chips(
              {'': 'All', for (final a in accounts) a.id: lib.nameOf(a)},
              now.split('/').first,
              pick,
            ),
          if (libraries.length > 1) ...[
            if (accounts.length > 1) const SizedBox(height: 8),
            Chips(
              {
                accounts.length > 1 ? account!.id : '': 'All Libraries',
                for (final l in libraries) '${account!.id}/${l.id}': l.name,
              },
              now,
              pick,
            ),
          ],
        ],
      ),
    );
  }
}

class _Tile {
  const _Tile(this.name, this.icon, this.count, this.page);
  final String name;
  final IconData icon;
  final int count;
  final Widget page;
}

class _Tiles extends StatelessWidget {
  const _Tiles(this.tiles, this.lens);
  final List<_Tile> tiles;
  final Lens lens;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: LayoutBuilder(
        builder: (context, box) {
          final n = (box.maxWidth / 200).floor().clamp(2, 6);
          final width = ((box.maxWidth - 10 * (n - 1)) / n).floorToDouble();
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final t in tiles)
                Tap(
                  onTap: () => push(context, t.page),
                  child: Container(
                    width: width,
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: c.fill,
                      border: c.edge,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(t.icon, size: 19, color: c.ink),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            t.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.small.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Text(thousands(t.count), style: context.note),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The collections, smart scopes and playlists, each kind in a row.
class _Shelves extends StatelessWidget {
  const _Shelves(this.lens);
  final Lens lens;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    final account = lens.origin.split('/').first;
    List<(Shelf, List<Book>)> of(ShelfKind kind) => [
      for (final s in lib.shelves)
        if (s.kind == kind &&
            (account.isEmpty || s.account == null || s.account == account))
          if (lib.on(s).where(lens.holds).toList() case final books
              // An empty one is new, and waits for books of any kind.
              when books.isNotEmpty || s.books.isEmpty)
            (s, books),
    ];
    final own = of(ShelfKind.collection);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          'Collections',
          trailing: Builder(
            builder: (context) => IconTap(
              CupertinoIcons.plus,
              label: 'New collection',
              size: 20,
              onTap: () => startCollection(context, const []),
            ),
          ),
        ),
        if (own.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              'Press + to begin one. Books are added from their menu.',
              style: context.small.copyWith(color: context.colors.dim),
            ),
          ),
        for (final (kind, title) in [
          (ShelfKind.collection, null),
          (ShelfKind.smart, 'Smart Scopes'),
          (ShelfKind.playlist, 'Playlists'),
        ])
          if (kind == ShelfKind.collection ? own : of(kind) case final shelves
              when shelves.isNotEmpty) ...[
            if (title != null) SectionTitle(title),
            StackStrip([
              for (final (s, books) in shelves)
                (
                  name: s.name,
                  books: books,
                  open: () => push(context, ShelfPage.of(s)),
                ),
            ]),
          ],
      ],
    );
  }
}

/// One of the rows of a home page, or nothing when it would be empty.
class SectionRow extends StatelessWidget {
  const SectionRow(this.section, this.lens, {super.key, required this.page});
  final Section section;
  final Lens lens;
  final String page;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), all = app.library.sections;
    if (app.settings.hiddenRows.contains('$page:${section.name}')) {
      return const SizedBox();
    }
    final Widget row;
    final Widget? more;
    if (section == Section.series || section == Section.authors) {
      final bundles = all.fresh(section, lens);
      if (bundles.isEmpty) return const SizedBox();
      final by = section == Section.series ? Facet.series : Facet.authors;
      more = NamesPage(by, lens: lens);
      row = StackStrip([
        for (final b in bundles)
          (
            name: b.name,
            books: b.books,
            open: () => push(context, ShelfPage.of1(by, b.name, lens: lens)),
          ),
      ]);
    } else {
      final books = all.books(section, lens);
      if (books.isEmpty) return const SizedBox();
      more = ShelfPage._(section: section, lens: lens);
      row = BookStrip(books.take(30).toList());
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(section.label, onTap: () => push(context, more!)),
        row,
      ],
    );
  }
}

/// Lets someone take rows off a page.
Future<void> chooseSections(
  BuildContext context,
  String page,
  List<Section> rows,
) => showPages(
  context,
  Builder(
    builder: (context) {
      final s = App.of(context).settings;
      return ListenableBuilder(
        listenable: s,
        builder: (context, _) => SheetPage('Sections', root: true, [
          Group(
            footer: 'A section without books does not show.',
            children: [
              for (final r in rows)
                SwitchRow(
                  r.label,
                  !s.hiddenRows.contains('$page:${r.name}'),
                  (on) => s.hideRow('$page:${r.name}', !on),
                ),
            ],
          ),
        ]),
      );
    },
  ),
);

typedef BookStack = ({String name, List<Book> books, VoidCallback open});

/// Collections, series or authors as small stacks of their covers.
class StackStrip extends StatelessWidget {
  const StackStrip(this.stacks, {super.key});
  final List<BookStack> stacks;

  static const _height = 112.0;
  static const _width = 128.0;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _height + 48,
    child: Sideways(
      (controller) => ListView.separated(
        controller: controller,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: stacks.length,
        separatorBuilder: (_, _) => const SizedBox(width: 20),
        itemBuilder: (context, i) {
          final s = stacks[i];
          return Tap(
            label: '${s.name}, ${plural(s.books.length, 'book')}',
            onTap: s.open,
            child: SizedBox(
              width: _width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(height: _height, child: _pile(context, s.books)),
                  const SizedBox(height: 8),
                  Text(
                    s.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.small.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(plural(s.books.length, 'book'), style: context.note),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );

  Widget _pile(BuildContext context, List<Book> books) {
    final c = context.colors, lib = App.of(context).library;
    if (books.isEmpty) {
      return Container(
        width: _height * 2 / 3,
        decoration: BoxDecoration(
          color: c.fill,
          border: c.edge,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Icon(CupertinoIcons.book, color: c.dim),
      );
    }
    final top = books.take(3).toList();
    return Stack(
      children: [
        for (var i = top.length - 1; i >= 0; i--)
          Positioned(
            left: i * 23.0,
            top: i * 8.0,
            bottom: i * 8.0,
            width: (_height - i * 16) * 2 / 3,
            child: Align(
              alignment: Alignment.centerLeft,
              child: CoverView(
                lib.cover(top[i]),
                title: top[i].title,
                square: top[i].audio && !top[i].readable,
                radius: 3,
              ),
            ),
          ),
      ],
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
        '${lib.length > 0 && !audio ? 'What you can hear is under Audiobooks. ' : ''}'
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

enum _Kind {
  want('Want to Read', CupertinoIcons.arrow_right_circle),
  finished('Finished', CupertinoIcons.checkmark_circle),
  onHold('On Hold', CupertinoIcons.pause_circle),
  skimmed('Skimmed', CupertinoIcons.forward),
  abandoned('Did Not Finish', CupertinoIcons.xmark_circle),
  pdf('PDFs', CupertinoIcons.doc),
  comics('Comics', CupertinoIcons.photo),
  both('With Audiobook', CupertinoIcons.headphones),
  text('With Book', CupertinoIcons.book),
  downloaded('Downloaded', CupertinoIcons.cloud_download);

  const _Kind(this.label, this.icon);
  final String label;
  final IconData icon;

  bool belongs({required bool audio}) => switch (this) {
    pdf || comics || both => !audio,
    text => audio,
    _ => true,
  };

  List<Book> of(Services app, Lens lens) {
    final lib = app.library;
    List<Book> where(bool Function(Book) test) =>
        lib.sections.all(lens).where(test).toList();
    List<Book> status(ReadStatus s) =>
        lib.withStatus(s).where(lens.holds).toList();
    return switch (this) {
      want => status(ReadStatus.want),
      finished => status(ReadStatus.read),
      onHold => status(ReadStatus.onHold),
      skimmed => status(ReadStatus.skimmed),
      abandoned => status(ReadStatus.abandoned),
      pdf => where((b) => b.format == 'pdf'),
      comics => where((b) => b.kindLabel == 'Comic'),
      both || text => where((b) => b.audio && b.readable),
      downloaded => where(
        (b) =>
            app.downloads.has('text:${b.id}') ||
            app.downloads.has('audio:${b.id}'),
      ),
    };
  }

  /// These come with an order of their own.
  bool get ordered => index <= abandoned.index;
}

/// One collection, series, author, kind or row.
class ShelfPage extends StatelessWidget {
  const ShelfPage._({
    this._shelf,
    this._kind,
    this._section,
    this._by,
    this._name,
    this._lens = const Lens(),
  });
  factory ShelfPage.of(Shelf s) => ShelfPage._(shelf: s.id);

  /// One [name] of a [by], such as an author.
  factory ShelfPage.of1(Facet by, String name, {Lens lens = const Lens()}) =>
      ShelfPage._(by: by, name: name, lens: lens);
  static const want = ShelfPage._(kind: _Kind.want);
  final String? _shelf;
  final _Kind? _kind;
  final Section? _section;
  final Facet? _by;
  final String? _name;
  final Lens _lens;

  List<Book> _books(Services app, Shelf? shelf) {
    final lib = app.library;
    if (shelf != null) return lib.on(shelf);
    if (_section case final s?) return lib.sections.books(s, _lens);
    if (_by case final by?) {
      final books = [
        for (final g in lib.sections.bundles(by, _lens))
          if (g.name == _name) ...g.books,
      ];
      return by == Facet.series ? books : lib.sorted(books);
    }
    final books = _kind?.of(app, _lens) ?? const <Book>[];
    return _kind?.ordered ?? true ? books : lib.sorted(books);
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    return WhileSeen(
      listenable: Listenable.merge([lib, app.settings, app.downloads]),
      builder: (context) {
        final shelf = lib.shelves.where((s) => s.id == _shelf).firstOrNull;
        final books = _books(app, shelf);
        return LargePage(
          title: shelf?.name ?? _name ?? _kind?.label ?? _section?.label ?? '',
          trailing: shelf != null && shelf.takes
              ? MoreButton(round: true, items: () => _menu(context, shelf))
              : null,
          slivers: [
            if (shelf?.account case final id?)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    '${switch (shelf!.kind) {
                      ShelfKind.collection => 'Collection',
                      ShelfKind.playlist => 'Playlist',
                      ShelfKind.smart => 'Smart scope',
                    }} on ${lib.nameOf(lib.accounts.firstWhere((a) => a.id == id))}',
                    style: context.note,
                  ),
                ),
              ),
            if (books.isEmpty)
              SliverToBoxAdapter(
                child: Empty(
                  'Nothing here yet',
                  _kind == _Kind.want
                      ? 'Add what you want to read or hear next from the '
                            'menu of any book.'
                      : _kind == _Kind.finished
                      ? 'What you finish is kept here.'
                      : 'Add books from their menu.',
                ),
              )
            else ...[
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              BookShelf(books, square: books.every((b) => !b.readable)),
            ],
          ],
        );
      },
    );
  }

  List<MenuItem> _menu(BuildContext context, Shelf shelf) {
    final lib = App.of(context).library;
    final kind = shelf.kind == ShelfKind.playlist ? 'Playlist' : 'Collection';
    Future<void> tryTo(Future<void> Function() what) async {
      try {
        await what();
      } catch (e) {
        if (context.mounted) say(context, '$e');
      }
    }

    return [
      MenuItem('Rename…', () async {
        final name = await ask(context, 'Rename $kind', text: shelf.name);
        if (name != null && name.isNotEmpty) {
          await tryTo(() => lib.renameShelf(shelf, name));
        }
      }, icon: CupertinoIcons.pencil),
      MenuItem(
        'Delete $kind…',
        () async {
          final everyone =
              shelf.account != null && shelf.kind == ShelfKind.collection;
          if (!await confirm(
            context,
            'Delete “${shelf.name}”?',
            'The books in it stay in the library.'
                '${everyone ? ' The collection is deleted on the server too.' : ''}',
            'Delete',
          )) {
            return;
          }
          await tryTo(() async {
            await lib.removeShelf(shelf);
            if (context.mounted) Navigator.pop(context);
          });
        },
        icon: CupertinoIcons.trash,
        destructive: true,
      ),
    ];
  }
}

/// Every series, author, narrator, genre or tag.
class NamesPage extends StatefulWidget {
  const NamesPage(this.by, {super.key, this.lens = const Lens()});
  final Facet by;
  final Lens lens;
  @override
  State<NamesPage> createState() => _NamesPageState();
}

class _NamesPageState extends State<NamesPage> {
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    return WhileSeen(
      listenable: lib,
      builder: (context) {
        final all = lib.sections.bundles(widget.by, widget.lens);
        final words = _words.text.trim();
        final shown = words.isEmpty
            ? all
            : [
                for (final g in all)
                  if (matches(words, g.name)) g,
              ];
        return LargePage(
          title: widget.by.label,
          slivers: [
            if (all.length > 20)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: SearchField(
                    _words,
                    widget.by.label,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ),
            SliverList.builder(
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final (:name, :books) = shown[i];
                final done = books
                    .where((b) => lib.place(b.id)?.finished ?? false)
                    .length;
                return Tap(
                  onTap: () => push(
                    context,
                    ShelfPage.of1(widget.by, name, lens: widget.lens),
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
                            square: books.first.audio && !books.first.readable,
                            radius: 3,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, style: context.body),
                              Text(
                                [
                                  plural(books.length, 'book'),
                                  if (done > 0) '$done finished',
                                ].join(', '),
                                style: context.note,
                              ),
                            ],
                          ),
                        ),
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
      },
    );
  }
}

/// Everything that was marked, book by book.
class HighlightsPage extends StatefulWidget {
  const HighlightsPage({super.key});
  @override
  State<HighlightsPage> createState() => _HighlightsPageState();
}

class _HighlightsPageState extends State<HighlightsPage> {
  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    return WhileSeen(
      listenable: lib,
      builder: (context) => LargePage(
        title: 'Highlights',
        slivers: [
          for (final b in lib.highlighted) ...[
            SliverToBoxAdapter(
              child: SectionTitle(
                b.title,
                onTap: () => push(context, BookPage(b)),
              ),
            ),
            SliverList.list(
              children: [
                for (final m in lib.marks(b.id))
                  if (m.isHighlight) HighlightRow(b, m),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
