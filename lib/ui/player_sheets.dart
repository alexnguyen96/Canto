import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/text.dart';
import '../player/player.dart';
import '../podcasts/ads/sponsor.dart' show Cue;
import '../podcasts/choices.dart';
import '../podcasts/models.dart';
import 'episode_lists.dart' show lineMenu, markMenu;
import 'episodes.dart';
import 'paint.dart';
import 'podcast_pages.dart';
import 'show_settings.dart' show effectRows;
import 'theme.dart';
import 'widgets.dart';

/// A sheet in the player's own two colours. Menus and fields inside take after
/// the player, not after the app.
Future<void> showPlayerSheet(
  BuildContext context,
  Player p,
  Widget Function(BuildContext, PlayerColors) builder, {
  double height = .8,
}) => showSheet<void>(
  context,
  (_) => _InPlayer(p, builder),
  height: height,
  color: const Color(0x00000000),
);

class _InPlayer extends StatelessWidget {
  const _InPlayer(this.player, this.builder, {this.ground = true});
  final Player player;
  final Widget Function(BuildContext, PlayerColors) builder;
  final bool ground;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([player, app.library, app.podcasts]),
      builder: (context, _) => PlayerPaint(
        cover: player.cover,
        builder: (context, c) => CupertinoTheme(
          data: themeOf(
            c.dark ? Brightness.dark : Brightness.light,
            eink: c.eink,
          ),
          child: ColoredBox(
            color: ground ? c.ground : const Color(0x00000000),
            child: Builder(builder: (context) => builder(context, c)),
          ),
        ),
      ),
    );
  }
}

/// Chapters, bookmarks, what plays next and what is said.
Future<void> openContents(BuildContext context, Player p, {String? tab}) {
  final shown = ValueNotifier(tab);
  return showPlayerSheet(
    context,
    p,
    (context, c) => ValueListenableBuilder(
      valueListenable: shown,
      builder: (context, _, _) => _Contents(p, c, shown),
    ),
  );
}

/// The same, standing beside the player in a wide window.
class ContentsBeside extends StatefulWidget {
  const ContentsBeside(this.player, {super.key});
  final Player player;
  @override
  State<ContentsBeside> createState() => _ContentsBesideState();
}

class _ContentsBesideState extends State<ContentsBeside> {
  final _shown = ValueNotifier<String?>(null);

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _InPlayer(
    widget.player,
    (context, c) => ValueListenableBuilder(
      valueListenable: _shown,
      builder: (context, _, _) =>
          _Contents(widget.player, c, _shown, closes: false),
    ),
    ground: false,
  );
}

class _Contents extends StatelessWidget {
  const _Contents(this.player, this.c, this.shown, {this.closes = true});
  final Player player;
  final PlayerColors c;
  final ValueNotifier<String?> shown;

  /// It lies on a sheet of its own.
  final bool closes;

  @override
  Widget build(BuildContext context) {
    final p = player;
    final tabs = {
      if (p.chapters.isNotEmpty || !p.isPodcast) 'chapters': 'Chapters',
      if (p.isPodcast) 'next': 'Up Next',
      'marks': 'Bookmarks',
      if (p.isPodcast) 'notes': 'Notes',
      if (p.cues.isNotEmpty) 'words': 'Transcript',
    };
    final tab = tabs.containsKey(shown.value) ? shown.value! : tabs.keys.first;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 14, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(left: 20),
                  child: Row(
                    children: [
                      for (final MapEntry(key: k, value: text) in tabs.entries)
                        Semantics(
                          selected: k == tab,
                          child: Tap(
                            padding: const EdgeInsets.only(right: 18),
                            minSize: 40,
                            onTap: () => shown.value = k,
                            child: Text(
                              text,
                              style: context.strong.copyWith(
                                color: k == tab
                                    ? c.ink
                                    : c.ink.withValues(alpha: .4),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              IconTap(
                closes ? CupertinoIcons.xmark : CupertinoIcons.chevron_down,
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
            'notes' => _Notes(p, c),
            _ => _UpNext(p, c),
          },
        ),
      ],
    );
  }
}

/// Puts a bookmark where the player is, and lets the user name it.
Future<void> markHere(BuildContext context, Player p) async {
  final at = p.position.value;
  final text = await ask(
    context,
    'Bookmark at ${clock(at)}',
    text: p.chapter?.title ?? '',
    hint: 'Name',
  );
  if (text == null) return;
  await p.addBookmark(title: text.isEmpty ? null : text, at: at);
}

/// Speed, silence and volume, for every show or only for this one.
Future<void> openEffects(BuildContext context, Player p) =>
    showPlayerSheet(context, p, (context, c) => _Effects(p, c), height: .56);

class _Effects extends StatelessWidget {
  const _Effects(this.player, this.c);
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final p = player, now = p.now;
    if (now is! PlayingEpisode) return const SizedBox();
    final pods = App.of(context).podcasts, show = now.episode.show;
    final fx = pods.effects(show), own = pods.prefs(show).ownEffects;
    return Column(
      children: [
        const SheetBar('Playback'),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(top: 6, bottom: 30),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                child: Choice<bool>(
                  value: own,
                  options: const {false: 'All Podcasts', true: 'This Show'},
                  onChanged: (v) {
                    if (v) {
                      // It begins with what is heard now.
                      pods
                        ..choose(show, Pref.speed, fx.speed)
                        ..choose(show, Pref.trim, fx.trim.index)
                        ..choose(show, Pref.boost, fx.boost);
                    }
                    pods.choose(show, Pref.ownEffects, v);
                  },
                ),
              ),
              Group(
                footer: p.canShape || fx.trim == Trim.off && !fx.boost
                    ? null
                    : 'Silence and volume need the episode downloaded, as an '
                          'MP3.',
                children: effectRows(
                  speed: fx.speed,
                  trim: fx.trim,
                  boost: fx.boost,
                  onSpeed: p.setSpeed,
                  onTrim: (v) => p.setEffects(trim: v),
                  onBoost: (v) => p.setEffects(boost: v),
                ),
              ),
            ],
          ),
        ),
      ],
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
    final p = widget.player, c = widget.c, choose = p.isPodcast;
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
        final ch = p.chapters[i], wanted = p.wantsChapter(i);
        return _Line(
          c,
          onTap: () => p.seek(ch.start + .01),
          child: Row(
            children: [
              if (choose)
                Tap(
                  label: wanted ? 'Leave out' : 'Play it too',
                  padding: const EdgeInsets.only(right: 12),
                  onTap: () => p.wantChapter(i, !wanted),
                  child: Icon(
                    wanted
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.circle,
                    size: 20,
                    color: wanted ? c.ink : c.dim,
                  ),
                ),
              Expanded(
                child: Text(
                  ch.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (i == now ? context.strong : context.body).copyWith(
                    color: i < now || !wanted ? c.dim : c.ink,
                    decoration: wanted ? null : TextDecoration.lineThrough,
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
    final app = App.of(context), lib = app.library, pods = app.podcasts;
    final now = player.now;
    final rows = switch (now) {
      PlayingBook(:final book) => [
        for (final m in [
          for (final m in lib.marks(book.id))
            if (m.isAudio) m,
        ]..sort((a, b) => a.seconds!.compareTo(b.seconds!)))
          _row(
            context,
            m.text.isEmpty ? 'Bookmark' : m.text,
            m.seconds!,
            m.created,
            () => [
              MenuItem(
                'Delete',
                () => lib.removeMark(book, m),
                icon: CupertinoIcons.trash,
                destructive: true,
              ),
            ],
          ),
      ],
      PlayingEpisode(:final episode) => [
        for (final m in pods.bookmarksOf(episode.id))
          _row(
            context,
            m.title,
            m.seconds.toDouble(),
            DateTime.fromMillisecondsSinceEpoch(m.created),
            () => markMenu(context, m),
          ),
      ],
      null => const <Widget>[],
    };
    return ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: [
        _Line(
          c,
          onTap: () => markHere(context, player),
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
        ...rows,
      ],
    );
  }

  Widget _row(
    BuildContext context,
    String title,
    double at,
    DateTime made,
    List<MenuItem> Function() menu,
  ) => _Line(
    c,
    onTap: () => player.seek(at),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: context.body.copyWith(color: c.ink)),
              Text(
                '${clock(at)}, ${day(made)}',
                style: context.note.copyWith(color: c.dim),
              ),
            ],
          ),
        ),
        MoreButton(color: c.dim, items: menu),
      ],
    ),
  );
}

/// The notes of the episode, whose times lead to their place.
class _Notes extends StatefulWidget {
  const _Notes(this.player, this.c);
  final Player player;
  final PlayerColors c;
  @override
  State<_Notes> createState() => _NotesState();
}

class _NotesState extends State<_Notes> {
  String? _of;
  String? _text;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _find();
  }

  @override
  void didUpdateWidget(_Notes oldWidget) {
    super.didUpdateWidget(oldWidget);
    _find();
  }

  void _find() {
    if (widget.player.now case PlayingEpisode(:final episode)
        when episode.id != _of) {
      _of = episode.id;
      _text = null;
      unawaited(
        App.of(context).podcasts.full(episode).then((e) {
          if (mounted && _of == e.id) setState(() => _text = plain(e.notes));
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = _text, c = widget.c;
    if (text == null) return const Waiting();
    if (text.isEmpty) return _Nothing(c, 'This episode has no notes.');
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 60),
      child: SizedBox(
        width: double.infinity,
        child: NotesText(text, color: c.ink, onTime: widget.player.seek),
      ),
    );
  }
}

class _UpNext extends StatelessWidget {
  const _UpNext(this.player, this.c);
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    final all = pods.upNext;
    // What plays stands at the top of the line, unless it was taken out.
    final before = all.isNotEmpty && player.isNow(all.first.id) ? 1 : 0;
    final line = all.skip(before).toList();
    if (line.isEmpty) {
      return _Nothing(c, 'Episodes you add play after this one.');
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  linesOf(pods, line),
                  style: context.note.copyWith(color: c.dim),
                ),
              ),
              MoreButton(color: c.ink, items: () => lineMenu(context)),
            ],
          ),
        ),
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverReorderableList(
                itemCount: line.length,
                onReorderItem: (a, b) => pods.move(a + before, b + before),
                proxyDecorator: (child, _, _) =>
                    ColoredBox(color: c.ground, child: child),
                itemBuilder: (context, i) => _row(context, line[i], i),
              ),
              const SliverPadding(padding: EdgeInsets.only(bottom: 40)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, Episode e, int i) {
    final pods = App.of(context).podcasts, show = pods.show(e.show);
    return Tap(
      key: ValueKey(e.id),
      onTap: () => player.playEpisode(e),
      onLongPress: () => showMenuAt(context, episodeMenu(context, e)),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 9, 6, 9),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.faint, width: .5)),
        ),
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
            Handle(i, color: c.dim),
          ],
        ),
      ),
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
  final _text = TextEditingController();
  int _now = -1;
  DateTime _touched = DateTime(2000);

  /// Captions come in scraps of a few words; sentences read better.
  static List<Cue> _join(List<Cue> cues) {
    final out = <Cue>[];
    for (final c in cues) {
      final last = out.lastOrNull;
      if (last != null &&
          c.speaker == last.speaker &&
          c.from - last.to < 1.5 &&
          last.text.length < 220 &&
          !(last.text.length > 60 && RegExp(r'[.?!]$').hasMatch(last.text))) {
        out.last = Cue(
          last.from,
          c.to,
          '${last.text} ${c.text}',
          speaker: c.speaker,
        );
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
    _text.dispose();
    super.dispose();
  }

  void _follow() {
    final at = widget.player.position.value;
    final i = _lines.lastIndexWhere((c) => c.from <= at + .2);
    if (i == _now || !mounted) return;
    final first = _now < 0;
    setState(() => _now = i);
    // Someone reading ahead is left alone for a while.
    if (DateTime.now().difference(_touched).inSeconds < 6 ||
        i < 0 ||
        _text.text.isNotEmpty) {
      return;
    }
    if (_keys[i]?.currentContext case final c?) {
      unawaited(
        Scrollable.ensureVisible(
          c,
          alignment: .35,
          duration: Duration(milliseconds: first || widget.c.eink ? 0 : 300),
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
  Widget build(BuildContext context) {
    final c = widget.c, q = _text.text.trim();
    final found = [
      for (final (i, line) in _lines.indexed)
        if (q.isEmpty || matches(q, line.text)) i,
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 2),
          child: SearchField(
            _text,
            'Search',
            ink: c.ink,
            ground: c.faint,
            onChanged: (_) => setState(_keys.clear),
            onClear: () => setState(() {
              _text.clear();
              _keys.clear();
            }),
          ),
        ),
        Expanded(
          child: Listener(
            onPointerMove: (_) => _touched = DateTime.now(),
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 60),
              itemCount: found.length,
              itemBuilder: (context, n) => _line(context, found[n], q),
            ),
          ),
        ),
      ],
    );
  }

  Widget _line(BuildContext context, int i, String q) {
    final c = widget.c, line = _lines[i];
    return Tap(
      key: _keys[i] ??= GlobalKey(),
      onTap: () => widget.player.seek(line.from),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (q.isNotEmpty)
              Text(clock(line.from), style: context.note.copyWith(color: c.dim))
            else if (line.speaker.isNotEmpty &&
                (i == 0 || _lines[i - 1].speaker != line.speaker))
              Text(
                line.speaker,
                style: context.note.copyWith(
                  color: c.dim,
                  fontWeight: FontWeight.w600,
                ),
              ),
            Text(
              line.text,
              style: context.body.copyWith(
                fontFamily: serif,
                fontSize: 19,
                height: 1.35,
                color: i == _now || q.isNotEmpty
                    ? c.ink
                    : c.ink.withValues(alpha: .45),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
