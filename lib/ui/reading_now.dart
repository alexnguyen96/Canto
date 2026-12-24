import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import 'book_page.dart';
import 'book_views.dart';
import 'covers.dart';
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
                for (final x in app.settings.arranged(
                  'now',
                  Section.forReading,
                ))
                  SectionRow(
                    x,
                    lens,
                    page: 'now',
                    // The one above is not worth a card of its own.
                    but: x == Section.reading || x == Section.listening
                        ? current.firstOrNull
                        : null,
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// The last one opened. Its cover fills the card from top to bottom, whatever
/// shape it has, and the rest keeps to that height.
class _Current extends StatelessWidget {
  const _Current(this.book);
  final Book book;
  static const _cover = 152.0;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library, p = lib.place(book.id);
    final cover = lib.cover(book), ink = HazeCard.ink(context);
    final both = book.audio && book.opens;
    // Larger letters need more room than the cover has.
    final height = math.max(
      _cover,
      MediaQuery.textScalerOf(context).scale(16) / 16 * 98 + 52,
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: HazeCard(
          cover,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: SizedBox(
              height: height,
              child: Row(
                children: [
                  Builder(
                    builder: (context) => Tap(
                      label: 'Open ${book.title}',
                      onTap: () => openBook(context, book),
                      onLongPress: () =>
                          showMenuAt(context, bookMenu(context, book)),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: _cover),
                        child: CoverView(
                          cover,
                          title: book.title,
                          author: book.author,
                          square: book.audio && !book.readable,
                          snug: true,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Tap(
                          onTap: () => push(context, BookPage(book)),
                          child: Text(
                            book.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: context.strong.copyWith(
                              fontSize: 18,
                              height: 1.2,
                              color: ink,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        if (book.author.isNotEmpty)
                          Builder(
                            builder: (context) => Tap(
                              onTap: () => openAuthor(context, book),
                              child: Text(
                                book.author,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.small.copyWith(
                                  fontSize: 14,
                                  color: ink.withValues(alpha: .86),
                                ),
                              ),
                            ),
                          ),
                        const Spacer(),
                        if (p != null && p.started) _Far(p, ink),
                        const SizedBox(height: 10),
                        Row(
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
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How far the book is, as a line and in a hundred parts.
class _Far extends StatelessWidget {
  const _Far(this.place, this.ink);
  final Place place;
  final Color ink;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Container(
          height: 4,
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: ink.withValues(alpha: context.isEink ? 0 : .3),
            border: context.isEink ? Border.all(color: ink, width: .5) : null,
            borderRadius: BorderRadius.circular(2),
          ),
          child: FractionallySizedBox(
            widthFactor: place.fraction.clamp(.03, 1),
            heightFactor: 1,
            child: ColoredBox(color: ink),
          ),
        ),
      ),
      const SizedBox(width: 10),
      Text(percentOf(place), style: context.note.copyWith(color: ink)),
    ],
  );
}

/// A button on the card, in white or in glass.
class _Go extends StatelessWidget {
  const _Go(this.text, this.icon, this.onTap, {this.quiet = false});
  final String text;
  final IconData icon;
  final VoidCallback onTap;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, on = HazeCard.ink(context);
    final ink = quiet
        ? on
        : c.eink
        ? c.paper
        : const Color(0xff000000);
    return Tap(
      onTap: onTap,
      child: Container(
        height: 36,
        width: double.infinity,
        decoration: BoxDecoration(
          color: !quiet
              ? on
              : c.eink
              ? null
              : on.withValues(alpha: .24),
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
                  style: context.label.copyWith(fontSize: 14, color: ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
