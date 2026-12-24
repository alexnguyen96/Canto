import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../podcasts/models.dart';
import 'eink.dart';
import 'book_page.dart';
import 'book_views.dart';
import 'episodes.dart';
import 'library_page.dart';
import 'podcast_pages.dart';
import 'theme.dart';
import 'widgets.dart';

/// Books here at once; podcasts from the directory once the typing stops.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  static final _focus = FocusNode();

  /// Puts the cursor where one types, once the page is there.
  static void ask() => WidgetsBinding.instance.addPostFrameCallback(
    (_) => _focus.requestFocus(),
  );

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _text = TextEditingController();
  Timer? _wait;
  List<Show>? _shows;
  List<(Episode, Show)> _episodes = const [];
  String? _problem;
  String _asked = '';

  @override
  void dispose() {
    _wait?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _typed(String s) {
    setState(() {
      _shows = null;
      _episodes = const [];
      _problem = null;
    });
    _wait?.cancel();
    if (s.trim().length < 2) return;
    _wait = Timer(const Duration(milliseconds: 500), _ask);
  }

  Future<void> _ask() async {
    final q = _asked = _text.text.trim();
    final pods = App.of(context).podcasts;
    try {
      final (shows, episodes) = q.startsWith(RegExp('https?://'))
          ? ([await pods.fromFeed(q)], const <(Episode, Show)>[])
          : await pods.search(q);
      if (!mounted || q != _asked) return;
      for (final (e, s) in episodes) {
        pods.meet(s, e);
      }
      setState(() {
        _shows = shows;
        _episodes = episodes;
      });
    } catch (e) {
      if (mounted && q == _asked) setState(() => _problem = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library, pods = app.podcasts;
    final settings = app.settings;
    void note() => settings.searched(_text.text.trim());
    return ListenableBuilder(
      listenable: Listenable.merge([lib, pods, app.downloads, settings]),
      builder: (context, _) {
        final q = _text.text.trim();
        final books = q.isEmpty
            ? const <Book>[]
            : [
                for (final b in lib.books)
                  if (matches(
                    q,
                    '${b.title} ${b.subtitle} ${b.author} ${b.narrator} '
                    '${b.series}',
                  ))
                    b,
              ];
        final mine = [
          if (q.isNotEmpty)
            for (final s in pods.shows)
              if (matches(q, '${s.title} ${s.author}')) s,
        ];
        final names = {
          for (final b in books)
            if (b.author.isNotEmpty && matches(q, b.author)) b.author,
        };
        final series = {
          for (final b in books)
            if (b.series.isNotEmpty && matches(q, b.series)) b.series,
        };
        Widget name(String text, IconData icon, Widget page) => Tap(
          onTap: () {
            note();
            unawaited(push(context, page));
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
            child: Row(
              children: [
                Icon(icon, size: 20, color: context.colors.ink),
                const SizedBox(width: 14),
                Expanded(child: Text(text, style: context.label)),
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 15,
                  color: context.colors.dim,
                ),
              ],
            ),
          ),
        );
        return LargePage(
          title: 'Search',
          back: false,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
                child: SearchField(
                  _text,
                  'Books, Authors, Podcasts',
                  focus: SearchPage._focus,
                  onChanged: _typed,
                  onSubmitted: (_) {
                    note();
                    unawaited(_ask());
                  },
                  onClear: () {
                    _text.clear();
                    _typed('');
                  },
                ),
              ),
            ),
            if (q.isEmpty && settings.searches.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: SectionTitle(
                  'Recently Searched',
                  top: 14,
                  trailing: Tap(
                    minSize: 32,
                    onTap: settings.forgetSearches,
                    child: Text('Clear', style: context.note),
                  ),
                ),
              ),
              SliverList.list(
                children: [
                  for (final s in settings.searches)
                    Tap(
                      onTap: () {
                        _text.text = s;
                        _typed(s);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 11,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              CupertinoIcons.clock,
                              size: 18,
                              color: context.colors.dim,
                            ),
                            const SizedBox(width: 14),
                            Expanded(child: Text(s, style: context.label)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ] else if (q.isEmpty)
              const SliverToBoxAdapter(
                child: Empty(
                  'Find anything',
                  'Search your books and audiobooks, find new podcasts, or '
                      'paste the address of a feed.',
                  icon: CupertinoIcons.search,
                ),
              )
            else ...[
              if (names.isNotEmpty || series.isNotEmpty)
                SliverList.list(
                  children: [
                    for (final n in names.take(3))
                      name(
                        n,
                        CupertinoIcons.person,
                        ShelfPage.of1(Facet.authors, n),
                      ),
                    for (final n in series.take(3))
                      name(
                        n,
                        CupertinoIcons.square_stack_3d_up,
                        ShelfPage.of1(Facet.series, n),
                      ),
                  ],
                ),
              if (books.isNotEmpty || mine.isNotEmpty)
                const SliverToBoxAdapter(
                  child: SectionTitle('In Your Library', top: 14),
                ),
              SliverList.builder(
                itemCount: books.length > 60 ? 60 : books.length,
                itemBuilder: (context, i) => BookRow(
                  books[i],
                  onTap: () {
                    note();
                    unawaited(push(context, BookPage(books[i])));
                  },
                ),
              ),
              SliverList.builder(
                itemCount: mine.length,
                itemBuilder: (_, i) => ShowRow(mine[i], follow: false),
              ),
              const SliverToBoxAdapter(child: SectionTitle('Podcasts')),
              if (_shows == null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: _problem != null
                          ? Text(
                              _problem!,
                              style: context.note,
                              textAlign: TextAlign.center,
                            )
                          : q.length < 2
                          ? null
                          : const Spinner(),
                    ),
                  ),
                )
              else if (_shows!.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text('No podcasts found', style: context.note),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: _shows!.length,
                  itemBuilder: (_, i) => ShowRow(_shows![i]),
                ),
              if (_episodes.isNotEmpty) ...[
                const SliverToBoxAdapter(child: SectionTitle('Episodes')),
                EpisodeSliver([for (final (e, _) in _episodes) e]),
              ],
            ],
          ],
        );
      },
    );
  }
}
