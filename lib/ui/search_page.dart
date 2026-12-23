import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../podcasts/models.dart';
import 'book_page.dart';
import 'book_views.dart';
import 'library_page.dart';
import 'podcast_pages.dart';
import 'theme.dart';
import 'widgets.dart';

/// Books here at once; podcasts from the directory once the typing stops.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _text = TextEditingController();
  Timer? _wait;
  List<Show>? _shows;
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
      final found = q.startsWith(RegExp('https?://'))
          ? [await pods.fromFeed(q)]
          : await pods.search(q);
      if (mounted && q == _asked) setState(() => _shows = found);
    } catch (e) {
      if (mounted && q == _asked) setState(() => _problem = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    return ListenableBuilder(
      listenable: lib,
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
        final names = {
          for (final b in books)
            if (b.author.isNotEmpty && matches(q, b.author)) b.author,
        };
        final series = {
          for (final b in books)
            if (b.series.isNotEmpty && matches(q, b.series)) b.series,
        };
        Widget name(String text, IconData icon, Widget page) => Tap(
          onTap: () => push(context, page),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
            child: Row(
              children: [
                Icon(icon, size: 20, color: context.colors.ink),
                const SizedBox(width: 14),
                Expanded(child: Text(text, style: context.body)),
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
                child: CupertinoSearchTextField(
                  controller: _text,
                  placeholder: 'Books, Authors, Podcasts',
                  style: context.body,
                  onChanged: _typed,
                  onSubmitted: (_) => _ask(),
                  onSuffixTap: () {
                    _text.clear();
                    _typed('');
                  },
                ),
              ),
            ),
            if (q.isEmpty)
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
                      name(n, CupertinoIcons.person, ShelfPage.author(n)),
                    for (final n in series.take(3))
                      name(
                        n,
                        CupertinoIcons.square_stack_3d_up,
                        ShelfPage.series(n),
                      ),
                  ],
                ),
              if (books.isNotEmpty)
                const SliverToBoxAdapter(
                  child: SectionTitle('In Your Library', top: 14),
                ),
              SliverList.builder(
                itemCount: books.length > 60 ? 60 : books.length,
                itemBuilder: (context, i) => BookRow(
                  books[i],
                  onTap: () => push(context, BookPage(books[i])),
                ),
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
                          : const CupertinoActivityIndicator(),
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
            ],
          ],
        );
      },
    );
  }
}
