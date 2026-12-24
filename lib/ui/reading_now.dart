import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/library.dart';
import 'book_page.dart';
import 'book_views.dart';
import 'eink.dart';
import 'home.dart';
import 'library_page.dart';
import 'reader.dart';
import 'servers.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// The books being read, and what to read next.
class ReadingNow extends StatelessWidget {
  const ReadingNow({super.key});

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    return WhileSeen(
      listenable: Listenable.merge([lib, app.settings]),
      builder: (context) {
        final current = lib.current;
        const lens = Lens();
        return LargePage(
          title: 'Reading Now',
          back: false,
          onRefresh: app.refresh,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ServerSign(),
              IconTap(
                CupertinoIcons.person_crop_circle,
                label: 'Settings',
                size: 28,
                onTap: () => openSettings(context),
              ),
            ],
          ),
          slivers: [
            SliverList.list(
              children: [
                if (lib.length == 0 && lib.syncing.isNotEmpty)
                  const Padding(padding: EdgeInsets.all(60), child: Spinner())
                else if (lib.length == 0 && !lib.hasServer) ...[
                  Empty(
                    'Welcome to Canto',
                    'Books, audiobooks and podcasts in one place. Connect '
                        'your Audiobookshelf or BookOrbit server, or open '
                        'files from this device.',
                    icon: CupertinoIcons.book,
                    action: 'Connect a Server',
                    onAction: () => openSignIn(context),
                  ),
                  Center(
                    child: PillButton(
                      'Open Files…',
                      quiet: true,
                      onTap: () => addFiles(context),
                    ),
                  ),
                ] else if (current.isEmpty)
                  Empty(
                    'What will you read next?',
                    'The book you open appears here.',
                    icon: CupertinoIcons.book,
                    action: 'Go to Books',
                    onAction: () => Home.show(1),
                  )
                else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                    child: Text('Current', style: context.section),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: _Current(current.first),
                  ),
                ],
                for (final x in Section.forReading)
                  // The one above is not worth a row of its own.
                  if (x != Section.reading && x != Section.listening ||
                      current.length > 1)
                    SectionRow(x, lens, page: 'now'),
                if (lib.length > 0)
                  Center(
                    child: Tap(
                      minSize: 44,
                      padding: const EdgeInsets.fromLTRB(20, 26, 20, 10),
                      onTap: () =>
                          chooseSections(context, 'now', Section.forReading),
                      child: Text(
                        'Choose Sections…',
                        style: context.small.copyWith(
                          color: context.colors.dim,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _Current extends StatelessWidget {
  const _Current(this.book);
  final Book book;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), c = context.colors;
    final p = app.library.place(book.id);
    final both = book.audio && book.opens;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: c.fill,
        border: c.edge,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Tap(
            label: 'Open ${book.title}',
            onTap: () => openBook(context, book),
            child: SizedBox(
              width: 112,
              height: 160,
              child: CoverView(
                app.library.cover(book),
                title: book.title,
                author: book.author,
                square: book.audio && !book.readable,
              ),
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tap(
                  onTap: () => push(context, BookPage(book)),
                  child: Text(
                    book.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: context.section.copyWith(fontSize: 20, height: 1.2),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  book.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.small.copyWith(color: c.dim),
                ),
                const SizedBox(height: 8),
                for (final line in _state(app.library, p))
                  Text(
                    line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.note,
                  ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: Row(
                    children: [
                      if (book.opens)
                        Expanded(
                          child: _Go(
                            'Read',
                            CupertinoIcons.book_fill,
                            () => openReader(context, book),
                          ),
                        ),
                      if (both) const SizedBox(width: 8),
                      if (book.audio)
                        Expanded(
                          child: _Go(
                            'Listen',
                            CupertinoIcons.headphones,
                            () => listen(context, book),
                            quiet: both,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<String> _state(Library lib, Place? p) => [
    p == null || !p.started
        ? '${book.kindLabel}, not opened here yet'
        : '${book.kindLabel}, ${(p.fraction * 100).clamp(1, 99).round()}%',
    if (book.audio && book.duration > 0 && (p?.heard ?? 0) > 0)
      '${span(book.duration * (1 - p!.heard))} left',
    if (lib.manyOrigins) lib.nameOf(lib.accountOf(book)),
  ];
}

class _Go extends StatelessWidget {
  const _Go(this.text, this.icon, this.onTap, {this.quiet = false});
  final String text;
  final IconData icon;
  final VoidCallback onTap;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, ink = quiet ? c.ink : c.paper;
    return Tap(
      onTap: onTap,
      child: Container(
        height: 36,
        width: double.infinity,
        decoration: BoxDecoration(
          color: !quiet
              ? c.ink
              : c.eink
              ? null
              : c.ink.withValues(alpha: .1),
          border: c.edge,
          borderRadius: BorderRadius.circular(18),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: ink),
                const SizedBox(width: 6),
                Text(
                  text,
                  style: context.strong.copyWith(fontSize: 14, color: ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
