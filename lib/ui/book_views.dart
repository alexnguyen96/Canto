import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/library.dart';
import 'book_edit.dart';
import 'book_page.dart';
import 'home.dart';
import 'player.dart';
import 'podcast_pages.dart' show openLink;
import 'reader.dart';
import 'theme.dart';
import 'widgets.dart';

/// Reads or plays a book: whichever it is, or else what was done last.
Future<void> openBook(BuildContext context, Book b) async {
  final app = App.of(context), p = app.library.place(b.id);
  if (b.opens && (!b.audio || (p?.read ?? 0) > 0 && p!.read >= p.heard)) {
    return openReader(context, b);
  }
  if (b.audio) return listen(context, b);
  await push(context, BookPage(b));
}

Future<void> listen(BuildContext context, Book b, {double? at}) async {
  unawaited(App.of(context).player.playBook(b, at: at));
  await openPlayer(context);
}

/// What the three dots beside a book offer. The book's own [page] has the ones
/// that are not needed often as well.
List<MenuItem> bookMenu(BuildContext context, Book b, {bool page = true}) {
  final app = App.of(context), lib = app.library;
  final p = lib.place(b.id), status = lib.status(b);
  final done = p?.finished ?? false;
  final want = status == ReadStatus.want;
  final local = b.account == Account.device.id;
  final may = lib.desk(b)?.known;
  final here =
      app.downloads.has('audio:${b.id}') ||
      !local && app.downloads.has('text:${b.id}');
  return [
    if (page)
      MenuItem(
        'About This Book',
        () => Home.open(BookPage(b)),
        icon: CupertinoIcons.info_circle,
        about: lib.origin(b),
      ),
    if (b.audio)
      MenuItem(
        'Listen',
        () => listen(context, b),
        icon: CupertinoIcons.headphones,
      ),
    if (b.opens)
      MenuItem('Read', () => openReader(context, b), icon: CupertinoIcons.book),
    MenuItem(
      want ? 'Remove from Want to Read' : 'Want to Read',
      () => lib.setStatus(b, want ? ReadStatus.unread : ReadStatus.want),
      icon: want
          ? CupertinoIcons.minus_circle
          : CupertinoIcons.arrow_right_circle,
      apart: true,
    ),
    MenuItem(
      done ? 'Mark as Not Finished' : 'Mark as Finished',
      () => lib.setFinished(b, !done),
      icon: done
          ? CupertinoIcons.arrow_counterclockwise
          : CupertinoIcons.checkmark_circle,
    ),
    if (status.open)
      MenuItem(
        'Remove from Reading Now',
        () => lib.setStatus(b, ReadStatus.onHold),
        icon: CupertinoIcons.pause_circle,
      ),
    MenuItem(
      'Status…',
      () => showPages(context, StatusSheet(b)),
      icon: CupertinoIcons.flag,
      about: status.label,
    ),
    MenuItem(
      'Add to Collection…',
      () => showSheet<void>(context, (_) => CollectionSheet(b), height: .6),
      icon: CupertinoIcons.folder_badge_plus,
    ),
    if (!local) ...[
      if (b.audio && !app.downloads.has('audio:${b.id}'))
        MenuItem(
          'Download Audiobook',
          () => download(context, b, audio: true),
          icon: CupertinoIcons.cloud_download,
          apart: true,
        ),
      if (b.opens && !app.downloads.has('text:${b.id}'))
        MenuItem(
          'Download Book',
          () => download(context, b, audio: false),
          icon: CupertinoIcons.cloud_download,
          apart: !b.audio,
        ),
    ],
    if (here)
      MenuItem(
        'Remove Download',
        () => lib.removeDownloads(b),
        icon: CupertinoIcons.trash,
        apart: true,
      ),
    if (may?.edit ?? false) ...[
      MenuItem(
        'Edit Details…',
        () => showPages(context, EditSheet(b)),
        icon: CupertinoIcons.pencil,
        apart: true,
      ),
      if (b.audio)
        MenuItem(
          'Edit Chapters…',
          () => showPages(context, ChapterSheet(b)),
          icon: CupertinoIcons.list_number,
        ),
    ],
    if (p != null && p.fraction > 0)
      MenuItem(
        'Reset Progress…',
        () => resetProgress(context, b),
        icon: CupertinoIcons.gobackward,
        apart: !(may?.edit ?? false),
      ),
    if (!page) ...[
      if ((may?.send ?? false) && b.readable)
        MenuItem(
          'Send to E-Reader…',
          () => showPages(context, SendSheet(b)),
          icon: CupertinoIcons.paperplane,
        ),
      MenuItem(
        b.audio && !b.readable ? 'Look Up on Audible' : 'Look Up on Goodreads',
        () => openLink(
          '${b.audio && !b.readable ? 'https://www.audible.com/search?keywords=' : 'https://www.goodreads.com/search?q='}'
          '${Uri.encodeQueryComponent('${b.title} ${b.authors.firstOrNull ?? ''}'.trim())}',
        ),
        icon: CupertinoIcons.globe,
      ),
      if (may?.delete ?? false)
        MenuItem(
          'Delete from Server…',
          () => deleteFromServer(context, b),
          icon: CupertinoIcons.trash,
          destructive: true,
          apart: true,
        ),
    ],
    if (local)
      MenuItem(
        'Delete…',
        () async {
          if (await confirm(
            context,
            'Delete “${b.title}”?',
            'The file, its place and its highlights are removed from this '
                'device.',
            'Delete',
          )) {
            await lib.removeLocal(b);
          }
        },
        icon: CupertinoIcons.trash,
        destructive: true,
        apart: true,
      ),
  ];
}

Future<void> download(
  BuildContext context,
  Book b, {
  required bool audio,
}) async {
  final app = App.of(context);
  final ok = await (audio
      ? app.library.fetchAudio(b)
      : app.library.fetchText(b));
  final problem = app.downloads.problem('${audio ? 'audio' : 'text'}:${b.id}');
  if (!ok && problem != null && context.mounted) say(context, problem);
}

/// How far a book is, in as few words as Books uses.
class BookState extends StatelessWidget {
  const BookState(this.book, {super.key});
  final Book book;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, p = App.of(context).library.place(book.id);
    if (p?.finished ?? false) {
      return Text('Finished', style: context.note, maxLines: 1);
    }
    if (p != null && p.started) {
      return Text(
        '${(p.fraction * 100).clamp(1, 99).round()}%',
        style: context.note,
      );
    }
    final status = App.of(context).library.status(book);
    if (status != ReadStatus.unread) {
      return Text(
        status.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.note,
      );
    }
    if (DateTime.now().difference(book.added).inDays < 14) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
        decoration: BoxDecoration(
          color: c.ink,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          'NEW',
          style: context.note.copyWith(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: c.paper,
          ),
        ),
      );
    }
    return Text(
      book.audio && !book.readable && book.duration > 0
          ? span(book.duration)
          : '',
      style: context.note,
    );
  }
}

/// The small sign for what is on a server only, or on its way.
class CloudSign extends StatelessWidget {
  const CloudSign(this.book, {super.key});
  final Book book;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    if (book.account == Account.device.id) return const SizedBox();
    return ListenableBuilder(
      listenable: app.downloads,
      builder: (context, _) {
        for (final key in ['audio:${book.id}', 'text:${book.id}']) {
          final p = app.downloads.progress(key);
          if (p != null) {
            return Tap(
              label: 'Stop the download',
              minSize: 30,
              onTap: () => app.downloads.stop(key),
              child: Ring(p, size: 17, stroke: 2, color: context.colors.dim),
            );
          }
        }
        final key = book.audio ? 'audio:${book.id}' : 'text:${book.id}';
        if (app.downloads.has(key) || !book.audio && !book.opens) {
          return const SizedBox();
        }
        return IconTap(
          CupertinoIcons.cloud_download,
          label: 'Download',
          size: 17,
          room: 30,
          color: context.colors.dim,
          onTap: () => download(context, book, audio: book.audio),
        );
      },
    );
  }
}

/// A cover on the shelf, with its state and its menu beneath.
class BookTile extends StatelessWidget {
  const BookTile(this.book, {super.key, this.square = false});
  final Book book;
  final bool square;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Builder(
            builder: (context) => Tap(
              label: [
                book.title,
                book.author,
              ].where((s) => s.isNotEmpty).join(', '),
              onTap: () => openBook(context, book),
              onLongPress: () => showMenuAt(context, bookMenu(context, book)),
              child: CoverView(
                App.of(context).library.cover(book),
                title: book.title,
                author: book.author,
                square: square || book.audio && !book.readable,
              ),
            ),
          ),
        ),
      ),
      SizedBox(
        height: 34,
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: BookState(book),
              ),
            ),
            CloudSign(book),
            MoreButton(
              color: context.colors.dim,
              items: () => bookMenu(context, book),
            ),
          ],
        ),
      ),
    ],
  );
}

/// A book as a line of a list.
class BookRow extends StatelessWidget {
  const BookRow(this.book, {super.key, this.onTap});
  final Book book;
  final VoidCallback? onTap;

  /// What kind of book it is, and from which server when there are several.
  String _about(Library lib) => [
    if (book.kindLabel != 'Book') book.kindLabel,
    if (lib.manyOrigins) lib.nameOf(lib.accountOf(book)),
  ].join(' · ');

  @override
  Widget build(BuildContext context) => Tap(
    onTap: onTap ?? () => openBook(context, book),
    child: Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            height: 74,
            child: CoverView(
              App.of(context).library.cover(book),
              title: book.title,
              square: book.audio && !book.readable,
              radius: 3,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  book.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.strong.copyWith(fontSize: 16),
                ),
                if (book.author.isNotEmpty)
                  Text(
                    book.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.small.copyWith(color: context.colors.dim),
                  ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    BookState(book),
                    if (_about(App.of(context).library) case final about
                        when about.isNotEmpty)
                      Expanded(
                        child: Text(
                          '  $about',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.note,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          CloudSign(book),
          MoreButton(
            color: context.colors.dim,
            items: () => bookMenu(context, book),
          ),
        ],
      ),
    ),
  );
}

/// Books in a line that scrolls sideways.
class BookStrip extends StatelessWidget {
  const BookStrip(this.books, {super.key, this.height = 190});
  final List<Book> books;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height + 34,
    child: Sideways(
      (controller) => ListView.separated(
        controller: controller,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: books.length,
        separatorBuilder: (_, _) => const SizedBox(width: 20),
        itemBuilder: (context, i) => SizedBox(
          width: books[i].audio && !books[i].readable
              ? height * .8
              : height * 2 / 3,
          child: BookTile(books[i]),
        ),
      ),
    ),
  );
}

/// The shelves, to put a book on.
class CollectionSheet extends StatelessWidget {
  const CollectionSheet(this.book, {super.key});
  final Book book;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) => Column(
        children: [
          const SheetBar('Add to Collection'),
          Expanded(
            child: ListView(
              children: [
                Group(
                  children: [
                    for (final s in lib.shelves)
                      if (s.takes &&
                          (s.account == null || s.account == book.account))
                        GroupRow(
                          s.name,
                          about: s.account == null
                              ? lib.accountOf(book).kind == ServerKind.device
                                    ? null
                                    : 'On this device'
                              : '${s.kind == ShelfKind.playlist ? 'Playlist on ' : ''}'
                                    '${lib.nameOf(lib.accountOf(book))}',
                          trailing: s.books.contains(book.id)
                              ? Icon(
                                  CupertinoIcons.checkmark,
                                  size: 18,
                                  color: context.colors.ink,
                                )
                              : const SizedBox(),
                          onTap: () => lib
                              .putOn(s, book, !s.books.contains(book.id))
                              .catchError((Object e) {
                                if (context.mounted) say(context, '$e');
                              }),
                        ),
                    if (!lib.shelves.any(
                      (s) =>
                          s.takes &&
                          (s.account == null || s.account == book.account),
                    ))
                      const GroupRow('No collections yet'),
                  ],
                ),
                Group(
                  children: [
                    for (final (title, account, kind) in _places(lib, [book]))
                      GroupRow(
                        title,
                        onTap: () => newCollection(
                          context,
                          [book],
                          account: account,
                          kind: kind,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Where a new collection of these books can be.
List<(String, String?, ShelfKind)> _places(Library lib, List<Book> books) {
  final servers = [
    for (final a in lib.accounts)
      if (books.isEmpty
          // Audiobookshelf does not make empty ones.
          ? a.kind == ServerKind.bookorbit
          : a.id == books.first.account && a.kind != ServerKind.device)
        a,
  ];
  return [
    for (final a in servers) ...[
      ('New Collection on ${lib.nameOf(a)}…', a.id, ShelfKind.collection),
      if (a.kind == ServerKind.audiobookshelf)
        ('New Playlist on ${lib.nameOf(a)}…', a.id, ShelfKind.playlist),
    ],
    (
      servers.isEmpty ? 'New Collection…' : 'New Collection on This Device…',
      null,
      ShelfKind.collection,
    ),
  ];
}

/// Asks where, when there is a choice, and then for a name.
Future<void> startCollection(BuildContext anchor, List<Book> books) async {
  final places = _places(App.of(anchor).library, books);
  if (places.length == 1) return newCollection(anchor, books);
  await showMenuAt(anchor, [
    for (final (title, account, kind) in places)
      MenuItem(
        title,
        () => newCollection(anchor, books, account: account, kind: kind),
      ),
  ]);
}

Future<void> newCollection(
  BuildContext context,
  List<Book> books, {
  String? account,
  ShelfKind kind = ShelfKind.collection,
}) async {
  final lib = App.of(context).library;
  final name = await ask(
    context,
    kind == ShelfKind.playlist ? 'New Playlist' : 'New Collection',
    hint: 'Name',
  );
  if (name == null || name.isEmpty) return;
  try {
    await lib.addShelf(name, books, account: account, kind: kind);
  } catch (e) {
    if (context.mounted) say(context, '$e');
  }
}
