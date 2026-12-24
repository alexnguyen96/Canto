import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/library.dart';
import 'book_views.dart';
import 'library_page.dart';
import 'reader.dart';
import 'theme.dart';
import 'widgets.dart';

/// Everything about a book.
class BookPage extends StatefulWidget {
  const BookPage(this.book, {super.key});
  final Book book;
  @override
  State<BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<BookPage> {
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final lib = App.of(context).library;
    unawaited(lib.lookUp(widget.book).catchError((Object _) {}));
    unawaited(lib.refreshMarks(widget.book));
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    return ListenableBuilder(
      listenable: Listenable.merge([lib, app.downloads]),
      builder: (context, _) {
        final b = lib.book(widget.book.id) ?? widget.book;
        final c = context.colors, wide = onDesk && context.isWide;
        final gutter = gutterOf(context);
        final want = lib.isOn(wantShelf, b);
        final marks = lib.marks(b.id).where((m) => m.isHighlight).toList();
        final series = b.series.isEmpty
            ? const <Book>[]
            : lib.inSeries(b.series);
        final more = [
          for (final x in lib.by(b.author))
            if (x.id != b.id && (b.series.isEmpty || x.series != b.series)) x,
        ];
        return CupertinoPageScaffold(
          navigationBar: CupertinoNavigationBar(
            previousPageTitle: 'Back',
            automaticBackgroundVisibility: true,
            transitionBetweenRoutes: false,
            backgroundColor: c.paper.withValues(alpha: .9),
            border: null,
            trailing: MoreButton(
              round: true,
              items: () => bookMenu(context, b, page: false),
            ),
          ),
          child: ListView(
            primary: onDesk ? true : null,
            padding: EdgeInsets.fromLTRB(
              gutter,
              MediaQuery.paddingOf(context).top + 60,
              gutter,
              MediaQuery.paddingOf(context).bottom + 32,
            ),
            children: [
              if (wide)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 0, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 260,
                        height: b.audio && !b.readable ? 260 : 380,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: _cover(b),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 520),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  0,
                                  20,
                                  18,
                                ),
                                child: _head(b, want, wide: true),
                              ),
                            ),
                            if (b.description.isNotEmpty)
                              LongText(plain(b.description), lines: 6),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              else ...[
                SizedBox(height: context.isWide ? 320 : 260, child: _cover(b)),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
                      child: _head(b, want),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 26),
              _Facts(b),
              if (b.description.isNotEmpty && !wide) ...[
                const SectionTitle('About This Book'),
                LongText(plain(b.description)),
              ],
              if (series.length > 1) ...[
                SectionTitle(
                  b.series,
                  onTap: () => push(context, ShelfPage.series(b.series)),
                ),
                BookStrip(series, height: 160),
              ],
              if (marks.isNotEmpty) ...[
                const SectionTitle('Highlights'),
                for (final m in marks.take(20)) _Highlight(b, m),
              ],
              if (more.isNotEmpty) ...[
                SectionTitle(
                  'More by ${b.author}',
                  onTap: () => push(context, ShelfPage.author(b.author)),
                ),
                BookStrip(more.take(20).toList(), height: 160),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _cover(Book b) => CoverView(
    App.of(context).library.cover(b, large: true),
    title: b.title,
    author: b.author,
    square: b.audio && !b.readable,
    radius: 5,
  );

  Widget _head(Book b, bool want, {bool wide = false}) {
    final lib = App.of(context).library, c = context.colors;
    final align = wide ? TextAlign.left : TextAlign.center;
    return Column(
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(b.title, textAlign: align, style: context.headline),
        if (b.subtitle.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              b.subtitle,
              textAlign: align,
              style: context.small.copyWith(color: c.dim),
            ),
          ),
        if (b.author.isNotEmpty)
          Tap(
            minSize: 34,
            onTap: () => push(context, ShelfPage.author(b.author)),
            child: Text(
              b.author,
              textAlign: align,
              style: context.body.copyWith(color: c.dim),
            ),
          ),
        const SizedBox(height: 14),
        _Actions(b, lib.place(b.id)),
        const SizedBox(height: 10),
        PillButton(
          want ? 'In Want to Read' : 'Want to Read',
          icon: want ? CupertinoIcons.checkmark : CupertinoIcons.plus,
          quiet: true,
          wide: true,
          onTap: () => lib.putOn(
            lib.shelves.firstWhere((s) => s.id == wantShelf),
            b,
            !want,
          ),
        ),
        if (b.readable && !b.opens)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text(
              'Canto reads EPUB, PDF and CBZ. This book is '
              '${b.format!.toUpperCase()}.',
              textAlign: align,
              style: context.note,
            ),
          ),
      ],
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions(this.book, this.place);
  final Book book;
  final Place? place;

  @override
  Widget build(BuildContext context) {
    final p = place, done = p?.finished ?? false;
    String percent(double f) => '${(f * 100).clamp(1, 99).round()}%';
    final reading = !done && (p?.read ?? 0) > 0;
    final hearing = !done && (p?.heard ?? 0) > 0;
    // The louder one is what was done last.
    final listenFirst = book.audio && (!book.opens || hearing && !reading);
    final read = book.opens
        ? PillButton(
            reading ? 'Read, ${percent(p!.read)}' : 'Read',
            icon: CupertinoIcons.book_fill,
            quiet: listenFirst,
            wide: true,
            onTap: () => openReader(context, book),
          )
        : null;
    final hear = book.audio
        ? PillButton(
            hearing ? 'Listen, ${percent(p!.heard)}' : 'Listen',
            icon: CupertinoIcons.headphones,
            quiet: !listenFirst,
            wide: true,
            onTap: () => listen(context, book),
          )
        : null;
    return Row(
      children: [
        if (read != null) Expanded(child: read),
        if (read != null && hear != null) const SizedBox(width: 10),
        if (hear != null) Expanded(child: hear),
      ],
    );
  }
}

/// The strip of small facts, as in the Book Store.
class _Facts extends StatelessWidget {
  const _Facts(this.b);
  final Book b;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final facts = <(String, String, String)>[
      if (b.genres.isNotEmpty) ('GENRE', b.genres.first, ''),
      if (b.year > 0) ('RELEASED', '${b.year}', ''),
      if (b.duration > 0) ('LENGTH', span(b.duration), ''),
      if (b.pages > 0) ('LENGTH', '${b.pages}', 'Pages'),
      if (b.narrator.isNotEmpty) ('NARRATOR', b.narrator, ''),
      if (b.series.isNotEmpty)
        ('SERIES', b.seriesIndex.isEmpty ? '–' : b.seriesIndex, b.series),
      if (b.language.isNotEmpty) ('LANGUAGE', b.language.toUpperCase(), ''),
      if (b.publisher.isNotEmpty) ('PUBLISHER', b.publisher, ''),
      if (b.size > 0) ('SIZE', bytes(b.size), (b.format ?? '').toUpperCase()),
    ];
    if (facts.isEmpty) return const SizedBox();
    return SizedBox(
      height: 78,
      child: Sideways(
        (controller) => ListView.separated(
          controller: controller,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: facts.length,
          separatorBuilder: (_, _) => Center(
            child: Container(
              width: .5,
              height: 40,
              margin: const EdgeInsets.symmetric(horizontal: 14),
              color: c.hair,
            ),
          ),
          itemBuilder: (context, i) {
            final (label, value, under) = facts[i];
            return ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 76, maxWidth: 170),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    label,
                    style: context.note.copyWith(
                      fontSize: 10.5,
                      letterSpacing: .4,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.strong.copyWith(fontSize: 16),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    under,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.note.copyWith(fontSize: 11.5),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Highlight extends StatelessWidget {
  const _Highlight(this.book, this.mark);
  final Book book;
  final Mark mark;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: () => openReader(context, book, mark: mark),
    child: Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 10),
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: highlights[mark.color] ?? highlights['yellow']!,
            width: 3,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            mark.text,
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: context.small.copyWith(
              fontFamily: 'Source Serif',
              height: 1.4,
            ),
          ),
          if (mark.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(mark.note, style: context.small),
            ),
          if (mark.chapter.isNotEmpty) Text(mark.chapter, style: context.note),
        ],
      ),
    ),
  );
}

/// A few lines, and all of it when asked.
class LongText extends StatefulWidget {
  const LongText(this.text, {super.key, this.lines = 5});
  final String text;
  final int lines;
  @override
  State<LongText> createState() => _LongTextState();
}

class _LongTextState extends State<LongText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final style = context.small.copyWith(height: 1.45);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: LayoutBuilder(
        builder: (context, box) {
          final painter = TextPainter(
            text: TextSpan(text: widget.text, style: style),
            textDirection: TextDirection.ltr,
            maxLines: widget.lines,
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: box.maxWidth);
          final cut = painter.didExceedMaxLines;
          painter.dispose();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.text,
                maxLines: _open ? null : widget.lines,
                overflow: _open ? null : TextOverflow.ellipsis,
                style: style,
              ),
              if (cut)
                Tap(
                  minSize: 34,
                  onTap: () => setState(() => _open = !_open),
                  child: Text(
                    _open ? 'Less' : 'More',
                    style: context.strong.copyWith(fontSize: 15),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
