import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/text.dart';
import '../player/player.dart';
import '../podcasts/ads/sponsor.dart' show Cue;
import 'paint.dart';
import 'podcast_pages.dart';
import 'theme.dart';
import 'widgets.dart';

/// Chapters, bookmarks, what plays next and what is said, in the player's own
/// two colours.
Future<void> openContents(BuildContext context, Player p) => showSheet<void>(
  context,
  (_) => _Contents(p),
  height: .8,
  color: const Color(0x00000000),
);

class _Contents extends StatefulWidget {
  const _Contents(this.player);
  final Player player;
  @override
  State<_Contents> createState() => _ContentsState();
}

class _ContentsState extends State<_Contents> {
  String? _tab;

  @override
  Widget build(BuildContext context) {
    final p = widget.player, app = App.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([p, app.library, app.podcasts]),
      builder: (context, _) => PlayerPaint(
        cover: p.cover,
        builder: (context, c) {
          final tabs = {
            if (p.chapters.isNotEmpty || !p.isPodcast) 'chapters': 'Chapters',
            if (!p.isPodcast) 'marks': 'Bookmarks',
            if (p.isPodcast) 'next': 'Up Next',
            if (p.cues.isNotEmpty) 'words': 'Transcript',
          };
          final tab = tabs.containsKey(_tab) ? _tab! : tabs.keys.first;
          // Menus and fields inside take after the player, not after the app.
          return CupertinoTheme(
            data: themeOf(c.dark ? Brightness.dark : Brightness.light),
            child: ColoredBox(
              color: c.ground,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 8, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              for (final MapEntry(key: k, value: text)
                                  in tabs.entries)
                                Tap(
                                  padding: const EdgeInsets.only(right: 18),
                                  minSize: 40,
                                  onTap: () => setState(() => _tab = k),
                                  child: Text(
                                    text,
                                    style: context.strong.copyWith(
                                      color: k == tab
                                          ? c.ink
                                          : c.ink.withValues(alpha: .4),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconTap(
                          CupertinoIcons.xmark,
                          label: 'Close',
                          size: 19,
                          color: c.ink,
                          onTap: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
                  Container(height: .5, color: c.faint),
                  Expanded(
                    child: switch (tab) {
                      'chapters' => _Chapters(p, c),
                      'marks' => _Marks(p, c),
                      'words' => TranscriptView(p, c),
                      _ => _UpNext(p, c),
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.c, {required this.child, required this.onTap});
  final PlayerColors c;
  final Widget child;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.faint, width: .5)),
      ),
      child: child,
    ),
  );
}

class _Chapters extends StatefulWidget {
  const _Chapters(this.player, this.c);
  final Player player;
  final PlayerColors c;
  @override
  State<_Chapters> createState() => _ChaptersState();
}

class _ChaptersState extends State<_Chapters> {
  static const _height = 48.0;
  late final _scroll = ScrollController(
    initialScrollOffset:
        (widget.player.chapterIndex - 3).clamp(0, 1 << 20) * _height,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player, c = widget.c;
    if (p.chapters.isEmpty) {
      return _Nothing(c, 'This recording has no chapters.');
    }
    final now = p.chapterIndex;
    return ListView.builder(
      controller: _scroll,
      itemExtent: _height,
      padding: const EdgeInsets.only(bottom: 40),
      itemCount: p.chapters.length,
      itemBuilder: (context, i) {
        final ch = p.chapters[i];
        return _Line(
          c,
          onTap: () => p.seek(ch.start + .01),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  ch.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (i == now ? context.strong : context.body).copyWith(
                    color: i < now ? c.dim : c.ink,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                clock(ch.length),
                style: context.note.copyWith(color: c.dim),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Marks extends StatelessWidget {
  const _Marks(this.player, this.c);
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    if (player.now case PlayingBook(:final book)) {
      final marks = [
        for (final m in lib.marks(book.id))
          if (m.isAudio) m,
      ]..sort((a, b) => a.seconds!.compareTo(b.seconds!));
      return ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          _Line(
            c,
            onTap: () async {
              final at = player.position.value;
              final text = await ask(
                context,
                'Bookmark at ${clock(at)}',
                text: player.chapter?.title ?? '',
                hint: 'Name',
              );
              if (text != null) await player.addBookmark(title: text);
            },
            child: Row(
              children: [
                Icon(CupertinoIcons.plus, size: 19, color: c.ink),
                const SizedBox(width: 10),
                Text(
                  'Add a bookmark here',
                  style: context.body.copyWith(color: c.ink),
                ),
              ],
            ),
          ),
          for (final m in marks)
            _Line(
              c,
              onTap: () => player.seek(m.seconds!),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.text.isEmpty ? 'Bookmark' : m.text,
                          style: context.body.copyWith(color: c.ink),
                        ),
                        Text(
                          '${clock(m.seconds!)}, ${day(m.created)}',
                          style: context.note.copyWith(color: c.dim),
                        ),
                      ],
                    ),
                  ),
                  IconTap(
                    CupertinoIcons.trash,
                    label: 'Remove the bookmark',
                    size: 19,
                    room: 36,
                    color: c.dim,
                    onTap: () => lib.removeMark(book, m),
                  ),
                ],
              ),
            ),
        ],
      );
    }
    return const SizedBox();
  }
}

class _UpNext extends StatelessWidget {
  const _UpNext(this.player, this.c);
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    final line = [
      for (final e in pods.upNext)
        if (!player.isNow(e.id)) e,
    ];
    if (line.isEmpty) {
      return _Nothing(c, 'Episodes you add play after this one.');
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 40),
      itemCount: line.length,
      itemBuilder: (context, i) {
        final e = line[i], show = pods.show(e.show);
        return _Line(
          c,
          onTap: () => player.playEpisode(e),
          child: Row(
            children: [
              SizedBox(
                width: 42,
                height: 42,
                child: CoverView(
                  pods.art(show, e),
                  title: show?.title ?? e.title,
                  square: true,
                  shadow: false,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.small.copyWith(color: c.ink),
                    ),
                    Text(
                      episodeLine(pods, e),
                      style: context.note.copyWith(color: c.dim),
                    ),
                  ],
                ),
              ),
              IconTap(
                CupertinoIcons.minus_circle,
                label: 'Remove from Up Next',
                size: 20,
                room: 36,
                color: c.dim,
                onTap: () => pods.unqueue(e),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Nothing extends StatelessWidget {
  const _Nothing(this.c, this.text);
  final PlayerColors c;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(40),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: context.body.copyWith(color: c.dim),
    ),
  );
}

/// What is said, following along.
class TranscriptView extends StatefulWidget {
  const TranscriptView(this.player, this.c, {super.key});
  final Player player;
  final PlayerColors c;
  @override
  State<TranscriptView> createState() => _TranscriptViewState();
}

class _TranscriptViewState extends State<TranscriptView> {
  late final List<Cue> _lines = _join(widget.player.cues);
  final _scroll = ScrollController();
  final _keys = <int, GlobalKey>{};
  int _now = -1;
  DateTime _touched = DateTime(2000);

  /// Captions come in scraps of a few words; sentences read better.
  static List<Cue> _join(List<Cue> cues) {
    final out = <Cue>[];
    for (final c in cues) {
      final last = out.lastOrNull;
      if (last != null &&
          c.from - last.to < 1.5 &&
          last.text.length < 220 &&
          !(last.text.length > 60 && RegExp(r'[.?!]$').hasMatch(last.text))) {
        out.last = Cue(last.from, c.to, '${last.text} ${c.text}');
      } else {
        out.add(c);
      }
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    widget.player.position.addListener(_follow);
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
  }

  @override
  void dispose() {
    widget.player.position.removeListener(_follow);
    _scroll.dispose();
    super.dispose();
  }

  void _follow() {
    final at = widget.player.position.value;
    final i = _lines.lastIndexWhere((c) => c.from <= at + .2);
    if (i == _now || !mounted) return;
    final first = _now < 0;
    setState(() => _now = i);
    // Someone reading ahead is left alone for a while.
    if (DateTime.now().difference(_touched).inSeconds < 6 || i < 0) return;
    if (_keys[i]?.currentContext case final c?) {
      unawaited(
        Scrollable.ensureVisible(
          c,
          alignment: .35,
          duration: Duration(milliseconds: first ? 0 : 300),
        ),
      );
    } else if (_scroll.hasClients) {
      _scroll.jumpTo(
        (_scroll.position.maxScrollExtent * i / _lines.length).clamp(
          0,
          _scroll.position.maxScrollExtent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerMove: (_) => _touched = DateTime.now(),
    child: ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 60),
      itemCount: _lines.length,
      itemBuilder: (context, i) => Tap(
        key: _keys[i] ??= GlobalKey(),
        onTap: () => widget.player.seek(_lines[i].from),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _lines[i].text,
              style: context.body.copyWith(
                fontFamily: serif,
                fontSize: 19,
                height: 1.35,
                color: i == _now
                    ? widget.c.ink
                    : widget.c.ink.withValues(alpha: .45),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
