import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../player/player.dart';
import '../servers/desk.dart';
import 'eink.dart';
import 'theme.dart';
import 'widgets.dart';

/// Every status there is. Audiobookshelf only knows two of them.
class StatusSheet extends StatelessWidget {
  const StatusSheet(this.book, {super.key});
  final Book book;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    final keeps = lib.serverOf(book)?.keepsOpinions ?? true;
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) => SheetPage('Status', root: true, [
        Group(
          footer: keeps
              ? null
              : '${lib.nameOf(lib.accountOf(book))} knows which books are '
                    'finished or put aside. The rest stays on this device.',
          children: [
            for (final s in ReadStatus.values)
              GroupRow(
                s.label,
                trailing: s == lib.status(book)
                    ? Icon(
                        CupertinoIcons.checkmark,
                        size: 18,
                        color: context.colors.ink,
                      )
                    : const SizedBox(),
                onTap: () => chooseStatus(context, book, s),
              ),
          ],
        ),
      ]),
    );
  }
}

/// Says how far someone is. A book that is not started has no progress either.
Future<void> chooseStatus(BuildContext context, Book b, ReadStatus s) async {
  final lib = App.of(context).library;
  if (s == ReadStatus.unread && (lib.place(b.id)?.fraction ?? 0) > 0) {
    return resetProgress(context, b);
  }
  await lib.setStatus(b, s);
}

/// Starts a book over. One that is read and heard can keep one of the two.
Future<void> resetProgress(BuildContext context, Book b) async {
  final app = App.of(context), p = app.library.place(b.id);
  if (p == null) return;
  var text = b.readable, audio = b.audio;
  if (text && audio && p.read > 0 && p.heard > 0) {
    final which = await showCupertinoModalPopup<(bool, bool)>(
      context: context,
      useRootNavigator: true,
      builder: (context) {
        Widget act(String title, (bool, bool) which) =>
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(context, which),
              child: Text(title),
            );
        return CupertinoActionSheet(
          title: Text('Reset the progress of “${b.title}”?'),
          actions: [
            act('Reading', (true, false)),
            act('Listening', (false, true)),
            act('Both', (true, true)),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        );
      },
    );
    if (which == null) return;
    (text, audio) = which;
  } else if (!await confirm(
    context,
    'Reset the progress of “${b.title}”?',
    'It starts over from the beginning, here and on the server. Bookmarks and '
        'highlights stay.',
    'Reset',
  )) {
    return;
  }
  // What plays would save its place again.
  if (audio) {
    if (app.player.now case PlayingBook(:final book) when book.id == b.id) {
      await app.player.close(save: false);
    }
  }
  await app.library.forget(b, text: text, audio: audio);
  if (context.mounted) say(context, 'Progress reset');
}

Future<void> deleteFromServer(BuildContext context, Book b) async {
  final app = App.of(context), lib = app.library, desk = lib.desk(b)!;
  final server = lib.nameOf(lib.accountOf(b));
  final choice = await showCupertinoModalPopup<bool>(
    context: context,
    useRootNavigator: true,
    builder: (context) => CupertinoActionSheet(
      title: Text('Delete “${b.title}” from $server?'),
      message: const Text(
        'It is gone for everyone who uses this server. This cannot be undone.',
      ),
      actions: [
        if (desk.canKeepFiles)
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Remove, Keep the Files'),
          ),
        CupertinoActionSheetAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete with Its Files'),
        ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  try {
    if (app.player.now case PlayingBook(:final book) when book.id == b.id) {
      await app.player.close();
    }
    await lib.delete(b, files: choice);
    if (context.mounted) say(context, 'Deleted from $server');
  } catch (e) {
    if (context.mounted) say(context, '$e');
  }
}

/// Mails a book to an e-reader, by way of the server.
class SendSheet extends StatefulWidget {
  const SendSheet(this.book, {super.key});
  final Book book;
  @override
  State<SendSheet> createState() => _SendSheetState();
}

class _SendSheetState extends State<SendSheet> {
  Future<List<(String, String)>>? _all;
  String? _busy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _all ??= App.of(context).library.desk(widget.book)!.readers();
  }

  Future<void> _send(String id, String name) async {
    setState(() => _busy = id);
    try {
      await App.of(context).library.desk(widget.book)!.sendTo(widget.book, id);
      if (!mounted) return;
      say(context, 'Sent to $name');
      Navigator.of(context, rootNavigator: true).pop();
    } catch (e) {
      if (mounted) say(context, '$e');
    }
    if (mounted) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) => SheetPage('Send to E-Reader', [
    _Later(
      _all!,
      (all) => all.isEmpty
          ? const Empty(
              'No e-readers yet',
              'Add their mail addresses in the settings of the server.',
            )
          : Group(
              children: [
                for (final (id, name) in all)
                  GroupRow(
                    name,
                    trailing: _busy == id ? const Spinner() : null,
                    onTap: _busy == null ? () => _send(id, name) : null,
                  ),
              ],
            ),
    ),
  ], root: true);
}

/// Shows what a server answers once it is there, or why it is not.
class _Later<T> extends StatelessWidget {
  const _Later(this.what, this.builder, {super.key});
  final Future<T> what;
  final Widget Function(T) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: what,
    builder: (context, s) => s.hasError
        ? Empty('That did not work', '${s.error}')
        : s.connectionState != ConnectionState.done
        ? const Padding(padding: EdgeInsets.all(60), child: Spinner())
        : builder(s.data as T),
  );
}

/// The names of what can be corrected.
enum _Line {
  title('Title'),
  subtitle('Subtitle'),
  authors('Authors'),
  narrators('Narrators'),
  series('Series'),
  number('Number in Series'),
  description('Description'),
  publisher('Publisher'),
  year('Year'),
  language('Language'),
  genres('Genres'),
  tags('Tags'),
  isbn('ISBN'),
  asin('ASIN');

  const _Line(this.label);
  final String label;

  String of(Details d) => switch (this) {
    title => d.title,
    subtitle => d.subtitle,
    authors => d.authors.join(', '),
    narrators => d.narrators.join(', '),
    series => d.series,
    number => d.seriesIndex,
    description => d.description,
    publisher => d.publisher,
    year => d.year,
    language => d.language,
    genres => d.genres.join(', '),
    tags => d.tags.join(', '),
    isbn => d.isbn,
    asin => d.asin,
  };
}

/// Corrects what the server says about a book.
class EditSheet extends StatefulWidget {
  const EditSheet(this.book, {super.key});
  final Book book;
  @override
  State<EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<EditSheet> {
  final _fields = {for (final l in _Line.values) l: TextEditingController()};
  Details? _was;
  String? _problem;

  /// A picture that was found, and whether to take it.
  String? _cover;
  bool _useCover = false;
  bool _busy = false;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final d = await App.of(context).library
          .desk(widget.book)!
          .details(widget.book);
      if (!mounted) return;
      _fill(d);
      setState(() => _was = d);
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    }
  }

  void _fill(Details d) => _fields.forEach((l, c) => c.text = l.of(d));

  Details get _now {
    String text(_Line l) => _fields[l]!.text.trim();
    List<String> list(_Line l) => [
      for (final s in text(l).split(','))
        if (s.trim().isNotEmpty) s.trim(),
    ];
    return Details(
      title: text(_Line.title),
      subtitle: text(_Line.subtitle),
      authors: list(_Line.authors),
      narrators: list(_Line.narrators),
      series: text(_Line.series),
      seriesIndex: text(_Line.number),
      description: text(_Line.description),
      publisher: text(_Line.publisher),
      year: text(_Line.year),
      language: text(_Line.language),
      genres: list(_Line.genres),
      tags: list(_Line.tags),
      isbn: text(_Line.isbn),
      asin: text(_Line.asin),
    );
  }

  Future<void> _save() async {
    final was = _was, now = _now;
    if (was == null) return Navigator.of(context, rootNavigator: true).pop();
    if (now.title.isEmpty) return say(context, 'A book needs a title.');
    setState(() => _busy = true);
    final lib = App.of(context).library, b = widget.book;
    try {
      if (_Line.values.any((l) => l.of(was) != l.of(now))) {
        await lib.correct(b, was, now);
        _was = now;
      }
      if (_useCover && _cover != null) await lib.useCover(b, _cover!);
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    } catch (e) {
      if (mounted) say(context, '$e');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _match() async {
    final found = await Navigator.of(context).push<Match>(
      PageRouteBuilder(
        pageBuilder: (_, _, _) => _MatchPage(
          widget.book,
          _fields[_Line.title]!.text,
          _fields[_Line.authors]!.text.split(',').first,
        ),
      ),
    );
    if (found == null || !mounted) return;
    setState(() {
      _fill(_now.filled(found.details));
      _cover = found.cover;
      _useCover = found.cover != null && widget.book.cover == null;
    });
    say(context, 'Filled in. Look it over, then save.');
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _row(_Line l) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 13, 0, 0),
        child: SizedBox(
          width: 92,
          child: Text(
            l == _Line.number ? 'Number' : l.label,
            style: context.small.copyWith(color: context.colors.dim),
          ),
        ),
      ),
      Expanded(
        child: CupertinoTextField(
          controller: _fields[l],
          maxLines: l == _Line.description ? 8 : null,
          minLines: 1,
          keyboardType: l == _Line.year ? TextInputType.number : null,
          textCapitalization: TextCapitalization.sentences,
          cursorColor: context.colors.ink,
          style: context.body.copyWith(fontSize: 16),
          padding: const EdgeInsets.fromLTRB(8, 11, 16, 11),
          decoration: null,
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    return SheetPage(
      'Edit Details',
      root: true,
      done: _busy ? 'Saving…' : 'Save',
      onDone: _busy ? () {} : _save,
      [
        if (_problem != null)
          Empty('The server does not say', _problem!)
        else if (_was == null)
          const Padding(padding: EdgeInsets.all(60), child: Spinner())
        else ...[
          Group(
            footer:
                'Changes are made on ${lib.nameOf(lib.accountOf(widget.book))}, '
                'for everyone who uses it.',
            children: [
              GroupRow('Look the Book Up…', onTap: _match),
              if (_cover != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: SizedBox(
                    height: 130,
                    child: Image.network(
                      _cover!,
                      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                      errorBuilder: (_, _, _) => const SizedBox(),
                    ),
                  ),
                ),
              if (_cover != null)
                SwitchRow(
                  'Use This Cover',
                  _useCover,
                  (v) => setState(() => _useCover = v),
                ),
              GroupRow(
                'Cover from an Address…',
                onTap: () async {
                  final url = await ask(
                    context,
                    'Address of the Picture',
                    hint: 'https://',
                    action: 'Show',
                  );
                  if (url == null || !url.startsWith('http')) return;
                  setState(() {
                    _cover = url;
                    _useCover = true;
                  });
                },
              ),
            ],
          ),
          Group(
            children: [
              for (final l in _Line.values)
                if (widget.book.audio ||
                    l != _Line.narrators && l != _Line.asin)
                  _row(l),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 32),
            child: _Hint('Separate several names with commas.'),
          ),
        ],
      ],
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Text(text, style: context.note);
}

/// Looks a book up in the shops and catalogues that the server can ask.
class _MatchPage extends StatefulWidget {
  const _MatchPage(this.book, this.title, this.author);
  final Book book;
  final String title;
  final String author;
  @override
  State<_MatchPage> createState() => _MatchPageState();
}

class _MatchPageState extends State<_MatchPage> {
  late final _title = TextEditingController(text: widget.title);
  late final _author = TextEditingController(text: widget.author);
  List<(String, String)> _sources = const [];
  String? _source;
  Future<List<Match>>? _found;
  bool _asked = false;

  Desk get _desk => App.of(context).library.desk(widget.book)!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final all = await _desk.sources();
      if (!mounted) return;
      setState(() {
        _sources = all;
        _source =
            (widget.book.audio
                    ? all.where((s) => s.$1.startsWith('audible')).firstOrNull
                    : null)
                ?.$1 ??
            all.firstOrNull?.$1;
      });
      if (_source != null) _look();
    } catch (e) {
      if (mounted) setState(() => _found = Future.error(e));
    }
  }

  void _look() {
    final f = _desk.find(
      widget.book,
      _source ?? '',
      _title.text.trim(),
      _author.text.trim(),
    );
    setState(() => _found = f);
  }

  @override
  void dispose() {
    _title.dispose();
    _author.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SheetPage('Look Up', [
    Group(
      children: [
        Field(_title, 'Title', onSubmitted: (_) => _look()),
        Field(_author, 'Author', last: true, onSubmitted: (_) => _look()),
        if (_sources.isNotEmpty)
          Pick('Where', {for (final (k, v) in _sources) k: v}, _source, (v) {
            _source = v;
            _look();
          }),
      ],
    ),
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: PillButton('Look Up', wide: true, onTap: _look),
    ),
    if (_found != null)
      _Later(
        key: ValueKey(_found),
        _found!,
        (all) => all.isEmpty
            ? const Empty('Nothing found', 'Try fewer words, or another place.')
            : Column(children: [for (final m in all) _row(m)]),
      ),
  ]);

  Widget _row(Match m) {
    final d = m.details, c = context.colors;
    return Tap(
      onTap: () => Navigator.pop(context, m),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 54,
              height: 76,
              child: m.cover == null
                  ? ColoredBox(color: c.fill)
                  : Image.network(
                      m.cover!,
                      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                      errorBuilder: (_, _, _) => ColoredBox(color: c.fill),
                    ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(d.title, style: context.strong.copyWith(fontSize: 16)),
                  Text(
                    d.authors.join(', '),
                    style: context.small.copyWith(color: c.dim),
                  ),
                  Text(
                    [
                      if (d.year.isNotEmpty) d.year,
                      if (d.series.isNotEmpty)
                        '${d.series} ${d.seriesIndex}'.trim(),
                      if (d.narrators.isNotEmpty)
                        'Read by ${d.narrators.join(', ')}',
                      if (m.seconds > 0) span(m.seconds),
                      if (m.source.isNotEmpty) m.source,
                    ].join(' · '),
                    style: context.note,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Puts the chapters of an audiobook right.
class ChapterSheet extends StatefulWidget {
  const ChapterSheet(this.book, {super.key});
  final Book book;
  @override
  State<ChapterSheet> createState() => _ChapterSheetState();
}

class _ChapterSheetState extends State<ChapterSheet> {
  List<Chapter>? _chapters;
  String? _problem;
  bool _busy = false;
  bool _asked = false;

  double get _length => widget.book.duration > 0
      ? widget.book.duration
      : _chapters?.lastOrNull?.end ?? 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final all = await App.of(context).library
          .desk(widget.book)!
          .chapters(widget.book);
      if (mounted) setState(() => _chapters = all);
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    }
  }

  /// In order, each one until the next.
  void _set(Iterable<(String, double)> all) {
    final sorted = [
      for (final (title, start) in all)
        if (start >= 0 && (_length <= 0 || start < _length)) (title, start),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    final end = _length;
    setState(() {
      _chapters = [
        for (final (i, (title, start)) in sorted.indexed)
          Chapter(
            title.isEmpty ? 'Chapter ${i + 1}' : title,
            start,
            i + 1 < sorted.length ? sorted[i + 1].$2 : end,
          ),
      ];
    });
  }

  List<(String, double)> get _pairs => [
    for (final c in _chapters ?? const <Chapter>[]) (c.title, c.start),
  ];

  Future<void> _edit(int i) async {
    final all = _pairs;
    final title = await ask(context, 'Title', text: all[i].$1);
    if (title == null) return;
    all[i] = (title, all[i].$2);
    _set(all);
  }

  Future<void> _time(int? i) async {
    final all = _pairs;
    final player = App.of(context).player;
    final playing = switch (player.now) {
      PlayingBook(:final book) when book.id == widget.book.id =>
        player.position.value,
      _ => 0.0,
    };
    final text = await ask(
      context,
      i == null ? 'Where It Starts' : 'Start of “${all[i].$1}”',
      text: clock(i == null ? playing : all[i].$2),
      hint: '1:02:03',
    );
    final seconds = _seconds(text);
    if (seconds == null) return;
    i == null ? all.add(('', seconds)) : all[i] = (all[i].$1, seconds);
    _set(all);
  }

  static double? _seconds(String? text) {
    if (text == null || text.isEmpty) return null;
    var n = 0.0;
    for (final part in text.split(':')) {
      final v = double.tryParse(part.trim());
      if (v == null) return null;
      n = n * 60 + v;
    }
    return n;
  }

  Future<void> _shift() async {
    final text = await ask(
      context,
      'Move All Chapters',
      hint: 'Seconds, such as -4 or 12',
      action: 'Move',
    );
    final by = double.tryParse(text ?? '');
    if (by == null) return;
    _set([
      for (final (title, start) in _pairs)
        // The first one always begins with the book.
        (title, start == 0 ? 0 : (start + by).clamp(0, _length)),
    ]);
  }

  Future<void> _find() async {
    final desk = App.of(context).library.desk(widget.book)!;
    String asin = '';
    try {
      asin = (await desk.details(widget.book)).asin;
    } catch (_) {
      // It can be typed.
    }
    if (!mounted) return;
    final typed = await ask(
      context,
      'Chapters from Audible',
      text: asin,
      hint: 'The ASIN of the audiobook',
      action: 'Look Up',
    );
    if (typed == null || typed.isEmpty) return;
    setState(() => _busy = true);
    Object? problem;
    for (final region in const ['us', 'uk', 'ca', 'au', 'de', 'fr']) {
      try {
        final found = await desk.findChapters(
          widget.book,
          typed.toUpperCase(),
          region,
        );
        if (found.isEmpty) continue;
        if (!mounted) return;
        _set([for (final c in found) (c.title, c.start)]);
        problem = null;
        break;
      } catch (e) {
        problem = e;
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (problem != null) say(context, '$problem');
  }

  Future<void> _save() async {
    final all = _chapters;
    if (all == null || all.isEmpty) {
      return Navigator.of(context, rootNavigator: true).pop();
    }
    setState(() => _busy = true);
    try {
      await App.of(context).library
          .desk(widget.book)!
          .saveChapters(widget.book, all);
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    } catch (e) {
      if (mounted) say(context, '$e');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final all = _chapters, player = App.of(context).player;
    return SheetPage(
      'Edit Chapters',
      const [],
      root: true,
      done: _busy ? 'Wait…' : 'Save',
      onDone: _busy ? () {} : _save,
      slivers: [
        if (_problem != null)
          SliverToBoxAdapter(child: Empty('The server does not say', _problem!))
        else if (all == null)
          const SliverToBoxAdapter(
            child: Padding(padding: EdgeInsets.all(60), child: Spinner()),
          )
        else ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Group(
                children: [
                  GroupRow('Look Up on Audible…', onTap: _find),
                  GroupRow('Add a Chapter…', onTap: () => _time(null)),
                  if (all.isNotEmpty) GroupRow('Move All…', onTap: _shift),
                ],
              ),
            ),
          ),
          SliverList.builder(
            itemCount: all.length,
            itemBuilder: (context, i) => Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 8, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Tap(
                      minSize: 44,
                      onTap: () => _edit(i),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(all[i].title, style: context.body),
                      ),
                    ),
                  ),
                  Tap(
                    minSize: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    onTap: () => _time(i),
                    child: Text(
                      clock(all[i].start),
                      style: context.small.copyWith(
                        color: context.colors.dim,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  IconTap(
                    CupertinoIcons.play_circle,
                    label: 'Listen from here',
                    size: 22,
                    onTap: () => player.playBook(widget.book, at: all[i].start),
                  ),
                  IconTap(
                    CupertinoIcons.minus_circle,
                    label: 'Remove this chapter',
                    size: 22,
                    color: context.colors.dim,
                    onTap: () => _set([..._pairs]..removeAt(i)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
