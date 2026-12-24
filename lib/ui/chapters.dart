import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../core/text.dart';
import '../player/player.dart';
import 'paint.dart';
import 'player_sheets.dart' show NothingHere, PlayerLine;
import 'theme.dart';
import 'widgets.dart';

/// Which chapters of an episode are to play, while the user chooses. Nothing
/// is skipped before they are done, or every tap would move the player.
class ChapterChoice extends ChangeNotifier {
  ChapterChoice(this.player);
  final Player player;
  Set<int>? _ticked;
  String? _of;

  /// Another episode is another choice.
  bool get on => _ticked != null && _of == player.now?.id;

  Set<int> get ticked => on
      ? _ticked!
      : {
          for (var i = 0; i < player.chapters.length; i++)
            if (player.wantsChapter(i)) i,
        };

  void begin() {
    _ticked = ticked;
    _of = player.now?.id;
    notifyListeners();
  }

  void tap(int i) {
    _ticked!.remove(i) || _ticked!.add(i);
    notifyListeners();
  }

  void all(bool ticked) {
    _ticked = {
      if (ticked)
        for (var i = 0; i < player.chapters.length; i++) i,
    };
    notifyListeners();
  }

  void done() {
    player.playChapters(ticked);
    _ticked = null;
    notifyListeners();
  }

  /// Closing the player keeps what was chosen.
  @override
  void dispose() {
    if (on) {
      final chosen = ticked;
      scheduleMicrotask(() => player.playChapters(chosen));
    }
    super.dispose();
  }
}

/// Stands over the chapters: which one plays, and for podcasts a button to
/// choose what is skipped.
class ChapterHead extends StatelessWidget {
  const ChapterHead(
    this.choice,
    this.c, {
    super.key,
    this.titled = true,
    this.ready = true,
    this.side = 20,
  });
  final ChapterChoice choice;
  final PlayerColors c;
  final bool titled;

  /// The chapters are in sight. Before that the button would only be noise.
  final bool ready;
  final double side;

  @override
  Widget build(BuildContext context) {
    final p = choice.player, n = choice.ticked.length;
    final count = Text(
      '${p.chapterIndex + 1} of ${p.chapters.length}',
      style: context.small.copyWith(color: c.dim),
    );
    Widget all(String text, bool ticked, bool there) => Tap(
      minSize: 44,
      padding: const EdgeInsets.only(left: 20),
      onTap: there ? null : () => choice.all(ticked),
      child: Text(
        text,
        style: context.label.copyWith(color: there ? c.dim : c.ink),
      ),
    );
    return Container(
      height: 52,
      padding: EdgeInsets.symmetric(horizontal: side),
      child: Row(
        children: [
          if (titled)
            Text(
              'Chapters',
              style: context.strong.copyWith(fontSize: 20, color: c.ink),
            )
          else
            count,
          const Spacer(),
          AnimatedSwitcher(
            duration: Duration(milliseconds: c.eink ? 0 : 180),
            layoutBuilder: (now, before) => Stack(
              alignment: Alignment.centerRight,
              children: [...before, ?now],
            ),
            child: !p.isPodcast || !ready
                ? KeyedSubtree(
                    key: const ValueKey(0),
                    child: titled ? count : const SizedBox(),
                  )
                : !choice.on
                ? Tap(
                    key: const ValueKey(1),
                    label: 'Choose chapters',
                    minSize: 44,
                    onTap: choice.begin,
                    child: Container(
                      height: 32,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: c.palette.fill,
                        border: c.eink ? Border.all(color: c.ink) : null,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        'Choose',
                        style: context.label.copyWith(
                          fontSize: 15,
                          color: c.ink,
                        ),
                      ),
                    ),
                  )
                : Row(
                    key: const ValueKey(2),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      all('All', true, n == p.chapters.length),
                      all('None', false, n == 0),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// A chapter. A tap goes there, or ticks it while the user chooses. In
/// podcasts, holding it offers to skip it.
class ChapterRow extends StatelessWidget {
  const ChapterRow(
    this.choice,
    this.c,
    this.index, {
    super.key,
    this.side = 20,
  });
  final ChapterChoice choice;
  final PlayerColors c;
  final int index;
  final double side;
  static const height = 48.0;

  @override
  Widget build(BuildContext context) {
    final p = choice.player, i = index, now = p.chapterIndex;
    final ch = p.chapters[i], choosing = choice.on;
    final wanted = choosing ? choice.ticked.contains(i) : p.wantsChapter(i);
    void menu() => showMenuAt(context, [
      MenuItem(
        'Play from Here',
        () => p.seek(ch.start + .01),
        icon: CupertinoIcons.play,
      ),
      MenuItem(
        wanted ? 'Skip This Chapter' : 'Do Not Skip',
        () => p.wantChapter(i, !wanted),
        icon: wanted
            ? CupertinoIcons.forward_end
            : CupertinoIcons.arrow_counterclockwise,
      ),
    ]);
    return PlayerLine(
      c,
      side: side,
      start: 0,
      onTap: choosing ? () => choice.tap(i) : () => p.seek(ch.start + .01),
      onLongPress: p.isPodcast && !choosing ? menu : null,
      child: PickSlide(
        on: choosing,
        picked: wanted,
        side: side,
        size: 21,
        palette: c.palette,
        child: Row(
          children: [
            Expanded(
              child: Text(
                ch.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: (i == now ? context.strong : context.label).copyWith(
                  fontSize: 16,
                  color: !wanted || i < now && !choosing ? c.dim : c.ink,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              wanted || choosing ? clock(ch.length) : 'Skipped',
              style: context.note.copyWith(color: c.dim),
            ),
          ],
        ),
      ),
    );
  }
}

/// Says in words what the ticks do, and ends the choice. It floats over the
/// chapters, where the thumb is, however long their list.
class ChapterBar extends StatelessWidget {
  const ChapterBar(this.choice, this.c, {super.key, this.ready = true});
  final ChapterChoice choice;
  final PlayerColors c;
  final bool ready;

  /// The room it takes from the end of the list.
  static const height = 76.0;

  (String, String) get _words {
    final p = choice.player, all = p.chapters, ticked = choice.ticked;
    if (ticked.isEmpty) {
      return ('Nothing to play', 'Tick at least one chapter');
    }
    if (ticked.length == all.length) {
      return ('All ${all.length} chapters play', 'Tap the ones to skip');
    }
    var out = 0.0;
    int? first;
    for (final (i, ch) in all.indexed) {
      ticked.contains(i) ? first ??= i : out += ch.length;
    }
    return (
      '${ticked.length} of ${plural(all.length, 'chapter')} play',
      ticked.any((i) => i >= p.chapterIndex)
          ? 'Skips ${span(out).toLowerCase()}'
          : 'Begins with “${all[first!].title}”',
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Duration(milliseconds: c.eink ? 0 : 260),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    transitionBuilder: (child, t) => SlideTransition(
      position: Tween(begin: const Offset(0, 1.3), end: Offset.zero).animate(t),
      child: child,
    ),
    child: choice.on && ready ? _bar(context) : const SizedBox(),
  );

  Widget _bar(BuildContext context) {
    final (title, line) = _words;
    final free = choice.ticked.isNotEmpty;
    return SafeArea(
      top: false,
      child: Container(
        height: height - 16,
        margin: const EdgeInsets.fromLTRB(14, 4, 14, 12),
        padding: const EdgeInsets.only(left: 18, right: 10),
        decoration: BoxDecoration(
          color: c.ink,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (text, style) in [
                    (title, context.strong.copyWith(fontSize: 15)),
                    (line, context.note),
                  ])
                    Flexible(
                      child: Text(
                        text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.copyWith(color: c.ground),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Tap(
              minSize: 44,
              onTap: free ? choice.done : null,
              child: Opacity(
                opacity: free ? 1 : .4,
                child: Container(
                  height: 38,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  decoration: BoxDecoration(
                    color: c.ground,
                    borderRadius: BorderRadius.circular(19),
                  ),
                  child: Text(
                    'Done',
                    style: context.label.copyWith(color: c.ink),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The chapters on a sheet, or beside the player.
class ChapterList extends StatefulWidget {
  const ChapterList(this.player, this.c, {super.key});
  final Player player;
  final PlayerColors c;
  @override
  State<ChapterList> createState() => _ChapterListState();
}

class _ChapterListState extends State<ChapterList> {
  late final _choice = ChapterChoice(widget.player);
  late final _scroll = ScrollController(
    initialScrollOffset:
        (widget.player.chapterIndex - 3).clamp(0, 1 << 20) * ChapterRow.height,
  );

  @override
  void dispose() {
    _choice.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player, c = widget.c;
    if (p.chapters.isEmpty) {
      return NothingHere(c, 'This recording has no chapters.');
    }
    return ListenableBuilder(
      listenable: _choice,
      builder: (context, _) => Column(
        children: [
          if (p.isPodcast && p.chapters.length > 1)
            ChapterHead(_choice, c, titled: false),
          Expanded(
            child: Stack(
              children: [
                ListView.builder(
                  controller: _scroll,
                  itemExtent: ChapterRow.height,
                  padding: EdgeInsets.only(
                    bottom: _choice.on ? 40 + ChapterBar.height : 40,
                  ),
                  itemCount: p.chapters.length,
                  itemBuilder: (context, i) => ChapterRow(_choice, c, i),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ChapterBar(_choice, c),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
