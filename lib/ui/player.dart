import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/settings.dart';
import '../device/device.dart';
import '../player/player.dart';
import '../player/video.dart';
import '../podcasts/models.dart' show Episode;
import 'eink.dart';
import 'book_edit.dart';
import 'book_page.dart';
import 'home.dart';
import 'library_page.dart' show ShelfPage;
import 'paint.dart';
import 'player_sheets.dart';
import 'episodes.dart';
import 'podcast_pages.dart';
import 'theme.dart';
import 'widgets.dart';

part 'player_bar.dart';

/// [from] and [speed] are of the finger that pulled it out of the bar.
Future<void> openPlayer(
  BuildContext context, {
  double from = 0,
  double speed = 0,
}) {
  final window = MediaQuery.sizeOf(
    Navigator.of(context, rootNavigator: true).context,
  );
  return showSheet<void>(
    context,
    (_) => const PlayerScreen(),
    card: CardStart(rest: MiniPlayer.rest(window), from: from, speed: speed),
    color: const Color(0x00000000),
    // With the chapters beside it, or a phone on its side.
    large: onDesk && (window.width >= 910 || window.height < 500)
        ? const Size(1160, 820)
        : const Size(560, 760),
  );
}

IconData skipIcon(int seconds, {required bool back}) => switch (seconds) {
  10 => back ? CupertinoIcons.gobackward_10 : CupertinoIcons.goforward_10,
  30 => back ? CupertinoIcons.gobackward_30 : CupertinoIcons.goforward_30,
  45 => back ? CupertinoIcons.gobackward_45 : CupertinoIcons.goforward_45,
  60 => back ? CupertinoIcons.gobackward_60 : CupertinoIcons.goforward_60,
  15 => back ? CupertinoIcons.gobackward_15 : CupertinoIcons.goforward_15,
  _ => back ? CupertinoIcons.gobackward : CupertinoIcons.goforward,
};

/// The button that goes back or forward by as much as the settings say.
class SkipTap extends StatelessWidget {
  const SkipTap(
    this.player, {
    super.key,
    required this.back,
    required this.color,
    this.size = 24,
    this.room = 44,
    this.onTap,
  });
  final Player player;
  final bool back;
  final Color color;
  final double size;
  final double room;

  /// Instead of only skipping.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = player.settings, seconds = back ? s.back : s.forward;
    return IconTap(
      skipIcon(seconds, back: back),
      // There is no icon with a five in it.
      number: const [10, 15, 30, 45, 60].contains(seconds) ? null : seconds,
      label: '${back ? 'Back' : 'Forward'} $seconds seconds',
      size: size,
      room: room,
      color: color,
      onTap: onTap ?? () => player.skip(back ? -seconds : seconds),
    );
  }
}

class PlayerScreen extends StatelessWidget {
  const PlayerScreen({super.key, this.held = false});

  /// It is not a sheet yet, but on its way with a finger.
  final bool held;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), p = app.player;
    return ListenableBuilder(
      listenable: Listenable.merge([p, app.podcasts]),
      builder: (context, _) {
        final now = p.now;
        if (now == null) {
          if (held) return const SizedBox();
          // It was closed, or came to its end.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) unawaited(Navigator.of(context).maybePop());
          });
          return const SizedBox();
        }
        return PlayerPaint(
          cover: p.cover,
          builder: (context, c) => PlayerGround(
            colors: c,
            cover: p.cover,
            child: SafeArea(
              top: false,
              child: LayoutBuilder(
                builder: (context, box) => box.maxWidth < 860
                    ? _Face(player: p, now: now, c: c)
                    : Row(
                        children: [
                          Expanded(
                            flex: 6,
                            child: _Face(
                              player: p,
                              now: now,
                              c: c,
                              beside: true,
                            ),
                          ),
                          Container(width: .5, color: c.faint),
                          Expanded(flex: 5, child: ContentsBeside(p)),
                        ],
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// What is seen first. Beneath it are a few buttons and the chapters: they come up
/// with the finger, as Up Next once did in Music.
class _Face extends StatefulWidget {
  const _Face({
    required this.player,
    required this.now,
    required this.c,
    this.beside = false,
  });
  final Player player;
  final Playing now;
  final PlayerColors c;

  /// The chapters and the rest stand beside it already.
  final bool beside;

  @override
  State<_Face> createState() => _FaceState();
}

class _FaceState extends State<_Face> {
  SheetScroll? _scroll;
  double _tall = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scroll ??= SheetScroll(context);
  }

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  void _go(double to) {
    final at = _scroll!.position;
    final end = to.clamp(0.0, at.maxScrollExtent);
    widget.player.settings.paper
        ? at.jumpTo(end)
        : unawaited(
            at.animateTo(
              end,
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
            ),
          );
  }

  /// The row beneath the player is either open or shut.
  void _settle() {
    final at = _scroll!.offset;
    if (at < 1 || at > _Extras.height - 1) return;
    scheduleMicrotask(() {
      if (mounted) _go(at > _Extras.height / 2 ? _Extras.height : 0);
    });
  }

  /// To the chapter that plays, with a few before it.
  void _toChapters() {
    final before = widget.player.chapterIndex - 2;
    _go(
      _tall -
          _Top.height +
          (before > 0 ? _Extras.height + before * ChapterRow.height : 0),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final p = widget.player, c = widget.c;
      final side = box.maxWidth > 480 ? 48.0 : 28.0;
      final more = p.chapters.length > 1;
      final lying = box.maxHeight < 440 && box.maxWidth > 520;
      if (widget.beside || lying && !more) return _first(box, side, null);
      final app = App.of(context);
      final low = box.maxHeight < 620;
      // The top of the list looks out, and tells that there is one.
      final peek = lying || !more ? 0.0 : (low ? 34.0 : 44.0);
      _tall = box.maxHeight - peek;
      final origin = switch (widget.now) {
        PlayingBook(:final book) => app.library.origin(book),
        _ => '',
      };
      return Stack(
        children: [
          NotificationListener<ScrollEndNotification>(
            onNotification: (_) {
              _settle();
              return false;
            },
            child: CustomScrollView(
              controller: _scroll,
              physics: c.eink ? null : const _Stops(_Extras.height),
              slivers: [
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: _tall,
                    child: _first(
                      box.copyWith(maxHeight: _tall),
                      side,
                      more ? _toChapters : null,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    child: _Unfolding(
                      _scroll!,
                      still: c.eink,
                      row: _Extras(player: p, now: widget.now, c: c),
                      child: more
                          ? Tap(
                              onTap: _toChapters,
                              child: SizedBox(
                                height: 52,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Chapters',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: context.strong.copyWith(
                                          fontSize: 20,
                                          color: c.ink,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      '${p.chapterIndex + 1} of ${p.chapters.length}',
                                      style: context.small.copyWith(
                                        color: c.dim,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : const SizedBox(height: 8),
                    ),
                  ),
                ),
                if (more) ...[
                  SliverFixedExtentList.builder(
                    itemExtent: ChapterRow.height,
                    itemCount: p.chapters.length,
                    itemBuilder: (context, i) =>
                        ChapterRow(p, c, i, side: side),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(side, 18, side, 40),
                      child: Text(
                        [
                          '${p.chapters.length} chapters, ${span(p.duration)}',
                          if (origin.isNotEmpty) 'From $origin',
                        ].join('\n'),
                        style: context.note.copyWith(color: c.dim),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: ListenableBuilder(
              listenable: _scroll!,
              builder: (context, child) {
                final on = _scroll!.hasClients && _scroll!.offset > _tall * .55;
                return IgnorePointer(
                  ignoring: !on,
                  child: AnimatedOpacity(
                    opacity: on ? 1 : 0,
                    duration: Duration(milliseconds: c.eink ? 0 : 180),
                    child: child,
                  ),
                );
              },
              child: _Top(
                player: p,
                now: widget.now,
                c: c,
                onTap: () => _go(0),
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _first(BoxConstraints box, double side, VoidCallback? toChapters) =>
      _First(
        player: widget.player,
        now: widget.now,
        c: widget.c,
        box: box,
        side: side,
        beside: widget.beside,
        toChapters: toChapters,
      );
}

/// Lets a list come to rest at its top or [stop] pixels further, and not in
/// between. Letting go leads there in one movement.
class _Stops extends ScrollPhysics {
  const _Stops(this.stop, {super.parent});
  final double stop;

  @override
  _Stops applyTo(ScrollPhysics? ancestor) =>
      _Stops(stop, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final free = super.createBallisticSimulation(position, velocity);
    final at = position.pixels;
    // Ten seconds on, everything has come to rest.
    final end = free?.x(10) ?? at;
    if (position.outOfRange || end <= .5 || end >= stop - .5) return free;
    final to = velocity.abs() > 100
        ? (velocity > 0 ? stop : 0.0)
        : (end > stop / 2 ? stop : 0.0);
    return (to - at).abs() < .5
        ? null
        : ScrollSpringSimulation(
            spring,
            at,
            math.min(to, position.maxScrollExtent),
            velocity,
            tolerance: toleranceFor(position),
          );
  }
}

/// A heading that looks out beneath the player. As it is pulled up, [row] opens
/// between the two, while the heading waits where it is.
class _Unfolding extends StatelessWidget {
  const _Unfolding(
    this.scroll, {
    required this.row,
    required this.child,
    required this.still,
  });
  final ScrollController scroll;
  final Widget row;
  final Widget child;

  /// At once, for e-ink.
  final bool still;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: scroll,
    builder: (context, _) {
      final far = scroll.hasClients ? scroll.offset : 0.0;
      final open = still
          ? (far > 4 ? 1.0 : 0.0)
          : (far / _Extras.height).clamp(0.0, 1.0);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IgnorePointer(
            ignoring: open < .6,
            child: Opacity(
              opacity: open * open,
              alwaysIncludeSemantics: true,
              child: row,
            ),
          ),
          Transform.translate(
            offset: Offset(0, (open - 1) * _Extras.height),
            child: child,
          ),
        ],
      );
    },
  );
}

/// What is done to an episode or a book now and then, in a row of its own, where
/// Music had Shuffle and Repeat.
class _Extras extends StatelessWidget {
  const _Extras({required this.player, required this.now, required this.c});
  final Player player;
  final Playing now;
  final PlayerColors c;
  static const height = 58.0, gap = 10.0;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.podcasts, app.downloads]),
      builder: (context, _) => Container(
        height: height,
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: LayoutBuilder(
          builder: (context, box) {
            final tiles = _tiles(context, app);
            final wide = (box.maxWidth + gap) / tiles.length - gap;
            final size = c.eink
                ? _size(context, tiles, wide - 2 * _Tile.edge)
                : null;
            return Row(
              children: [
                for (final (i, t) in tiles.indexed) ...[
                  if (i > 0) const SizedBox(width: gap),
                  Expanded(child: size == null ? t : t.named(size)),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  /// One size for all of them, at which the longest name they can have still
  /// fits, so that nothing changes its size when a download is done. On narrow
  /// screens the icons make room for the names.
  static ({double scale, bool icons}) _size(
    BuildContext context,
    List<_Tile> tiles,
    double room,
  ) {
    var text = 0.0;
    for (final t in {'Downloaded', for (final t in tiles) t.text}) {
      final painter = TextPainter(
        text: TextSpan(text: t, style: _Tile.style(context)),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      text = math.max(text, painter.width.ceilToDouble());
      painter.dispose();
    }
    final all = room / (text + _Tile.icons + _Tile.space);
    return all < .8
        ? (scale: math.min(1, room / text), icons: false)
        : (scale: math.min(1, all), icons: true);
  }

  List<_Tile> _tiles(BuildContext context, Services app) {
    switch (now) {
      case PlayingBook(:final book):
        return [
          _Tile(
            c,
            CupertinoIcons.bookmark,
            'Bookmark',
            (_) => _bookmark(context, player),
            label: 'Add Bookmark',
          ),
          _download(
            app,
            'audio:${book.id}',
            fetch: () => app.library.fetchAudio(book),
            kept: () async {
              if (await confirm(
                context,
                'Remove the download?',
                'The audiobook goes on playing from the server.',
                'Remove',
              )) {
                await app.library.removeDownloads(book);
              }
            },
          ),
        ];
      case PlayingEpisode(:final episode):
        final shares = _shares(context, player, episode);
        return [
          if (shares.isNotEmpty)
            _Tile(
              c,
              CupertinoIcons.share,
              'Share',
              (context) => shares.length == 1
                  ? shares.single.onTap()
                  : showMenuAt(context, shares),
            ),
          // At the right, where the thumb is.
          _download(
            app,
            'episode:${episode.id}',
            fetch: () => fetchEpisode(context, episode),
            kept: () => showSheet<void>(context, (_) => AdSheet(episode)),
            checks: app.podcasts.steps[episode.id] != null,
          ),
        ];
    }
  }

  _Tile _download(
    Services app,
    String key, {
    required VoidCallback fetch,
    required VoidCallback kept,
    bool checks = false,
  }) {
    final done = app.downloads.has(key), at = app.downloads.progress(key);
    final busy = checks || at == 1;
    return _Tile(
      c,
      done
          ? CupertinoIcons.arrow_down_circle_fill
          : CupertinoIcons.cloud_download,
      busy
          ? ''
          : at != null
          ? '${(at * 100).round()}%'
          : done
          ? 'Downloaded'
          : 'Download',
      (_) => at != null
          ? app.downloads.stop(key)
          : done
          ? kept()
          : fetch(),
      label: at != null
          ? 'Stop the download'
          : done
          ? 'Downloaded'
          : null,
      on: done,
      sign: at == null && !busy
          ? null
          : FetchRing(
              at ?? 1,
              busy: busy,
              stops: at != null,
              size: c.eink ? 20 : 24,
              color: done ? c.ground : c.ink,
            ),
    );
  }
}

/// A button on a plate, which is filled while it is on. It is an icon alone, and
/// has its name beside it in Paper Mode.
class _Tile extends StatelessWidget {
  const _Tile(
    this.c,
    this.icon,
    this.text,
    this.onTap, {
    this.label,
    this.on = false,
    this.sign,
    this.size,
  });
  static const edge = 6.0, icons = 19.0, space = 6.0;
  static TextStyle style(BuildContext context) =>
      context.small.copyWith(fontWeight: FontWeight.w600);

  final PlayerColors c;
  final IconData icon;
  final String text;
  final void Function(BuildContext) onTap;

  /// For screen readers, when [text] does not say it.
  final String? label;
  final bool on;

  /// In place of the icon.
  final Widget? sign;

  /// Null while the icon is enough.
  final ({double scale, bool icons})? size;

  _Tile named(({double scale, bool icons}) size) =>
      _Tile(c, icon, text, onTap, label: label, on: on, sign: sign, size: size);

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) => Tap(
      label: label ?? text,
      onTap: () {
        unawaited(HapticFeedback.selectionClick());
        onTap(context);
      },
      child: ExcludeSemantics(child: _plate(context)),
    ),
  );

  Widget _plate(BuildContext context) {
    final ink = on ? c.ground : c.ink;
    return Container(
      height: 46,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: edge),
      decoration: BoxDecoration(
        color: on
            ? c.ink
            : c.eink
            ? null
            : c.ink.withValues(alpha: .1),
        border: c.eink ? Border.all(color: c.ink) : null,
        borderRadius: BorderRadius.circular(10),
      ),
      child: switch (size) {
        null => sign ?? Icon(icon, size: 21, color: ink),
        final size => Transform.scale(
          scale: size.scale,
          child: OverflowBox(
            maxWidth: double.infinity,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (sign != null || size.icons)
                  sign ?? Icon(icon, size: icons, color: ink),
                if (text != '' && (sign != null || size.icons))
                  const SizedBox(width: space),
                Text(text, style: style(context).copyWith(color: ink)),
              ],
            ),
          ),
        ),
      },
    );
  }
}

void _bookmark(BuildContext context, Player p) {
  unawaited(p.addBookmark());
  say(context, 'Bookmark at ${clock(p.position.value)}');
}

/// The episode, and the place it is at.
List<MenuItem> _shares(BuildContext context, Player p, Episode e) {
  final pods = App.of(context).podcasts, at = p.position.value;
  final address = addressOf(pods, e), here = addressOf(pods, e, at);
  return [
    if (address != null)
      MenuItem(
        'Share Episode…',
        () => shareText(context, '${e.title}\n$address'),
        icon: CupertinoIcons.share,
      ),
    if (here != null && here != address)
      MenuItem(
        'Share from ${clock(at)}…',
        () => shareText(context, '${e.title}\n$here'),
        icon: CupertinoIcons.clock,
      ),
  ];
}

/// What plays, small above the chapters.
class _Top extends StatelessWidget {
  const _Top({
    required this.player,
    required this.now,
    required this.c,
    required this.onTap,
  });
  final Player player;
  final Playing now;
  final PlayerColors c;
  final VoidCallback onTap;
  static const height = 64.0;

  @override
  Widget build(BuildContext context) {
    final p = player;
    return Tap(
      label: 'Back to the player',
      onTap: onTap,
      child: Container(
        height: height,
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
        decoration: BoxDecoration(
          color: c.ground,
          border: Border(bottom: BorderSide(color: c.faint, width: .5)),
        ),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 42,
              child: CoverView(
                p.cover,
                title: now.title,
                square: true,
                shadow: false,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    now.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.small.copyWith(
                      color: c.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  ValueListenableBuilder(
                    valueListenable: p.shown,
                    builder: (context, at, _) => Text(
                      '${span((p.duration - at) / p.speed)} left',
                      maxLines: 1,
                      style: context.note.copyWith(color: c.dim),
                    ),
                  ),
                ],
              ),
            ),
            IconTap(
              p.playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
              label: p.playing ? 'Pause' : 'Play',
              size: 26,
              color: c.ink,
              onTap: p.toggle,
            ),
          ],
        ),
      ),
    );
  }
}

class _First extends StatelessWidget {
  const _First({
    required this.player,
    required this.now,
    required this.c,
    required this.box,
    required this.side,
    required this.beside,
    this.toChapters,
  });
  final Player player;
  final Playing now;
  final PlayerColors c;
  final BoxConstraints box;
  final double side;
  final bool beside;
  final VoidCallback? toChapters;

  @override
  Widget build(BuildContext context) {
    final low = box.maxHeight < 620;
    // A phone on its side has room beside the cover, and none beneath.
    final lying = box.maxHeight < 440 && box.maxWidth > 520;
    final p = player;
    final grip = Container(
      width: 36,
      height: 5,
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: c.ink.withValues(alpha: .3),
        borderRadius: BorderRadius.circular(3),
      ),
    );
    final cover = Stack(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(vertical: low ? 14 : 28),
          child: AnimatedScale(
            scale: p.playing || p.settings.paper ? 1 : .88,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            child: _Picture(
              player: p,
              child: Hero(
                tag: 'player-cover',
                child: CoverView(
                  p.cover,
                  title: now.title,
                  author: now.author,
                  square: true,
                  radius: 8,
                  before: MiniPlayer.cover,
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: low ? 22 : 42,
          child: SkippedPill(player: p, c: c),
        ),
      ],
    );
    final controls = [
      _Title(player: p, now: now, c: c, all: beside || lying),
      SizedBox(height: low ? 4 : 12),
      _Scrubber(player: p, c: c, onChapter: toChapters),
      SizedBox(height: low ? 2 : 14),
      _Buttons(player: p, c: c),
      SizedBox(height: low ? 2 : 18),
      if (!lying) _Volume(player: p, c: c),
      SizedBox(height: low ? 0 : 8),
      _Tools(player: p, c: c, list: !beside),
      SizedBox(height: low ? 4 : 14),
    ];
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: side),
      child: Column(
        children: [
          if (!beside) grip,
          if (lying)
            Expanded(
              child: Row(
                children: [
                  Expanded(flex: 2, child: cover),
                  const SizedBox(width: 28),
                  Expanded(
                    flex: 3,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: controls,
                    ),
                  ),
                ],
              ),
            )
          else ...[
            Expanded(child: cover),
            ...controls,
          ],
        ],
      ),
    );
  }
}

/// The video of an episode that has one, in place of the cover.
class _Picture extends StatelessWidget {
  const _Picture({required this.player, required this.child});
  final Player player;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final engine = player.engine;
    if (engine is! SwitchingEngine) return child;
    return ValueListenableBuilder(
      valueListenable: engine.video.picture,
      builder: (context, video, _) => video == null
          ? child
          : Center(
              child: Tap(
                label: 'Fill the screen',
                onTap: () => _fillScreen(context, player, video),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: AspectRatio(
                    aspectRatio: video.value.aspectRatio,
                    child: VideoPlayer(video),
                  ),
                ),
              ),
            ),
    );
  }
}

Future<void> _fillScreen(
  BuildContext context,
  Player player,
  VideoPlayerController video,
) => Navigator.of(context, rootNavigator: true).push(
  PageRouteBuilder<void>(
    transitionDuration: player.settings.paper
        ? Duration.zero
        : const Duration(milliseconds: 250),
    transitionsBuilder: (context, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (context, _, _) => _FullVideo(player, video),
  ),
);

/// The video alone on black. A tap shows the controls, and hides them again.
class _FullVideo extends StatefulWidget {
  const _FullVideo(this.player, this.video);
  final Player player;
  final VideoPlayerController video;
  @override
  State<_FullVideo> createState() => _FullVideoState();
}

class _FullVideoState extends State<_FullVideo> {
  static const _c = PlayerColors.night;
  bool _controls = true;

  @override
  void initState() {
    super.initState();
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive));
  }

  @override
  void dispose() {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    return ColoredBox(
      color: _c.ground,
      child: ListenableBuilder(
        listenable: p,
        builder: (context, _) => Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _controls = !_controls),
              child: Center(
                child: AspectRatio(
                  aspectRatio: widget.video.value.aspectRatio,
                  child: VideoPlayer(widget.video),
                ),
              ),
            ),
            if (_controls)
              SafeArea(
                child: Column(
                  children: [
                    Align(
                      alignment: Alignment.topLeft,
                      child: IconTap(
                        CupertinoIcons.xmark,
                        label: 'Close',
                        color: _c.ink,
                        onTap: () => Navigator.pop(context),
                      ),
                    ),
                    const Spacer(),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          children: [
                            _Buttons(player: p, c: _c),
                            _Scrubber(player: p, c: _c),
                          ],
                        ),
                      ),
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

class _Title extends StatelessWidget {
  const _Title({
    required this.player,
    required this.now,
    required this.c,
    this.all = false,
  });
  final Player player;
  final Playing now;
  final PlayerColors c;

  /// Nothing lies beneath, so the menu has what would be there.
  final bool all;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Align(
          alignment: Alignment.centerLeft,
          child: Builder(
            builder: (context) => Tap(
              onTap: () => showMenuAt(context, _places(context)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    now.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.strong.copyWith(
                      fontSize: 20,
                      height: 1.2,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    player.problem ?? now.author,
                    maxLines: player.problem == null ? 1 : 3,
                    overflow: TextOverflow.ellipsis,
                    style: context.body.copyWith(color: c.dim),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      const SizedBox(width: 12),
      MoreButton(color: c.ink, round: true, items: () => _more(context)),
    ],
  );

  /// Where the names lead.
  List<MenuItem> _places(BuildContext context) {
    void leaveFor(Widget page) {
      Navigator.pop(context);
      Home.open(page);
    }

    switch (now) {
      case PlayingBook(:final book):
        return [
          MenuItem(
            'Go to Audiobook',
            () => leaveFor(BookPage(book)),
            icon: CupertinoIcons.book,
            about: App.of(context).library.origin(book),
          ),
          if (book.authors.firstOrNull case final author?)
            MenuItem(
              'Go to Author',
              () => leaveFor(ShelfPage.of1(Facet.authors, author)),
              icon: CupertinoIcons.person,
            ),
          if (book.series.isNotEmpty)
            MenuItem(
              'Go to Series',
              () => leaveFor(ShelfPage.of1(Facet.series, book.series)),
              icon: CupertinoIcons.square_stack_3d_up,
            ),
        ];
      case PlayingEpisode(:final show, :final episode):
        return [
          MenuItem(
            'Go to Episode',
            () => leaveFor(EpisodePage(episode)),
            icon: CupertinoIcons.doc_text,
          ),
          if (show != null)
            MenuItem(
              'Go to Podcast',
              () => leaveFor(ShowScreen(show)),
              icon: CupertinoIcons.dot_radiowaves_left_right,
            ),
        ];
    }
  }

  List<MenuItem> _more(BuildContext context) {
    final app = App.of(context), p = player;
    final look = MenuItem(
      'Player Colour…',
      () => showSheet<void>(context, (_) => const LookSheet(), height: .5),
      icon: CupertinoIcons.circle_lefthalf_fill,
      apart: true,
    );
    final close = MenuItem('Stop Playing', p.close, icon: CupertinoIcons.xmark);
    switch (now) {
      case PlayingBook(:final book):
        return [
          if (all) ...[
            MenuItem(
              'Add Bookmark',
              () => _bookmark(context, p),
              icon: CupertinoIcons.bookmark,
            ),
            if (!app.downloads.has('audio:${book.id}'))
              MenuItem(
                'Download',
                () => app.library.fetchAudio(book),
                icon: CupertinoIcons.cloud_download,
              ),
          ],
          MenuItem(
            'Mark as Finished',
            p.markPlayed,
            icon: CupertinoIcons.checkmark_circle,
            apart: all,
          ),
          MenuItem(
            'Status…',
            () => showPages(context, StatusSheet(book)),
            icon: CupertinoIcons.flag,
            about: app.library.status(book).label,
          ),
          if (app.library.desk(book)?.known.edit ?? false) ...[
            MenuItem(
              'Edit Details…',
              () => showPages(context, EditSheet(book)),
              icon: CupertinoIcons.pencil,
              apart: true,
            ),
            MenuItem(
              'Edit Chapters…',
              () => showPages(context, ChapterSheet(book)),
              icon: CupertinoIcons.list_number,
            ),
          ],
          MenuItem(
            'Reset Progress…',
            () => resetProgress(context, book),
            icon: CupertinoIcons.gobackward,
          ),
          look,
          close,
        ];
      case PlayingEpisode(:final episode):
        return [
          if (all) ...[
            if (app.downloads.progress('episode:${episode.id}') != null)
              MenuItem(
                'Stop the Download',
                () => app.downloads.stop('episode:${episode.id}'),
                icon: CupertinoIcons.stop_circle,
                about: fetching(app, episode),
              )
            else if (!app.downloads.has('episode:${episode.id}'))
              MenuItem(
                app.podcasts.downloadLabel,
                () => fetchEpisode(context, episode),
                icon: CupertinoIcons.cloud_download,
              ),
            ..._shares(context, p, episode),
          ],
          MenuItem(
            'Mark as Played',
            p.markPlayed,
            icon: CupertinoIcons.checkmark_circle,
            apart: all,
          ),
          MenuItem(
            'Archive',
            () => archive(context, [episode], true),
            icon: CupertinoIcons.archivebox,
          ),
          if (app.podcasts.report(episode.id) != null ||
              app.podcasts.streamed.containsKey(episode.id))
            MenuItem(
              'Ads and Sponsors…',
              () => showSheet<void>(context, (_) => AdSheet(episode)),
              icon: CupertinoIcons.scissors,
            ),
          look,
          close,
        ];
    }
  }
}

class _Scrubber extends StatefulWidget {
  const _Scrubber({required this.player, required this.c, this.onChapter});
  final Player player;
  final PlayerColors c;

  /// The chapter's name was pressed.
  final VoidCallback? onChapter;
  @override
  State<_Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends State<_Scrubber> {
  double? _held;

  @override
  Widget build(BuildContext context) {
    final p = widget.player, c = widget.c;
    final (from, to) = p.stretch;
    final length = math.max(.001, to - from);
    final note = context.note.copyWith(
      color: c.dim,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return ValueListenableBuilder(
      valueListenable: p.shown,
      builder: (context, position, _) {
        final at = _held ?? ((position - from) / length).clamp(0.0, 1.0);
        final seconds = at * length;
        final all = p.duration;
        final left =
            (all - (_held == null ? position : from + seconds)) / p.speed;
        final chapter = p.chapter;
        final inChapter = chapter != null && !p.settings.whole;
        return Column(
          children: [
            if (chapter != null)
              Tap(
                onTap: widget.onChapter,
                label: chapter.title,
                child: Text(
                  chapter.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.small.copyWith(color: c.ink),
                ),
              ),
            Bar(
              value: at,
              ink: c.ink,
              thickness: 4,
              label: 'Place',
              shades: p.shadesIn(from, to),
              onChanged: (v) => setState(() => _held = v),
              onEnd: (v) {
                unawaited(p.seek(from + v * length));
                setState(() => _held = null);
              },
            ),
            Row(
              children: [
                SizedBox(width: 66, child: Text(clock(seconds), style: note)),
                Expanded(
                  child: Text(
                    inChapter && all > 0 ? '${span(left)} left' : '',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: note,
                  ),
                ),
                SizedBox(
                  width: 66,
                  child: Text(
                    '-${clock(length - seconds)}',
                    textAlign: TextAlign.right,
                    style: note,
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

class _Buttons extends StatelessWidget {
  const _Buttons({required this.player, required this.c, this.small = false});
  final Player player;
  final PlayerColors c;

  /// For the bar at the bottom of a window.
  final bool small;

  @override
  Widget build(BuildContext context) {
    final p = player, s = p.settings;
    final (chapter, skip, play) = small
        ? ((15.0, 36.0), (23.0, 42.0), (28.0, 44.0))
        : ((22.0, 52.0), (36.0, 68.0), (56.0, 76.0));
    void press(Future<void> Function() what) {
      unawaited(HapticFeedback.lightImpact());
      unawaited(what());
    }

    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (p.chapters.length > 1)
            IconTap(
              CupertinoIcons.backward_end_fill,
              label: 'Chapter before',
              size: chapter.$1,
              room: chapter.$2,
              color: c.ink,
              onTap: () => press(p.previousChapter),
            ),
          SkipTap(
            p,
            back: true,
            size: skip.$1,
            room: skip.$2,
            color: c.ink,
            onTap: () => press(() => p.skip(-s.back)),
          ),
          SizedBox(
            width: small ? 56 : 96,
            height: play.$2,
            child: p.loading
                ? Spinner(color: c.ink, radius: small ? 10 : 16)
                : IconTap(
                    p.playing
                        ? CupertinoIcons.pause_fill
                        : CupertinoIcons.play_fill,
                    label: p.playing ? 'Pause' : 'Play',
                    size: play.$1,
                    room: play.$2,
                    color: c.ink,
                    onTap: () => press(p.toggle),
                  ),
          ),
          SkipTap(
            p,
            back: false,
            size: skip.$1,
            room: skip.$2,
            color: c.ink,
            onTap: () => press(() => p.skip(s.forward)),
          ),
          if (p.chapters.length > 1)
            IconTap(
              CupertinoIcons.forward_end_fill,
              label: 'Next chapter',
              size: chapter.$1,
              room: chapter.$2,
              color: c.ink,
              onTap: () => press(p.nextChapter),
            ),
        ],
      ),
    );
  }
}

class _Volume extends StatefulWidget {
  const _Volume({required this.player, required this.c});
  final Player player;
  final PlayerColors c;
  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  Device? _device;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_device == null) (_device = App.of(context).device).showsVolume(true);
  }

  @override
  void dispose() {
    _device?.showsVolume(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c, device = _device!, own = widget.player.settings;
    Widget bar(double volume) => Bar(
      value: volume,
      ink: c.dim,
      thickness: 4,
      label: 'Volume',
      onChanged: (v) =>
          device.volume != null ? device.setVolume(v) : own.volume = v,
    );
    return Row(
      children: [
        Icon(CupertinoIcons.speaker_fill, size: 15, color: c.dim),
        const SizedBox(width: 8),
        Expanded(
          child: device.volume == null
              ? bar(own.volume)
              : ValueListenableBuilder(
                  valueListenable: device.volume!,
                  builder: (context, volume, _) => bar(volume),
                ),
        ),
        const SizedBox(width: 8),
        Icon(CupertinoIcons.speaker_3_fill, size: 17, color: c.dim),
      ],
    );
  }
}

class _Tools extends StatelessWidget {
  const _Tools({required this.player, required this.c, this.list = true});
  final Player player;
  final PlayerColors c;

  /// Offers the chapters and the rest.
  final bool list;

  @override
  Widget build(BuildContext context) {
    final p = player;
    Widget tool(Widget child) => Expanded(child: Center(child: child));
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          tool(_SpeedTap(player: p, c: c)),
          tool(_SleepTap(player: p, c: c)),
          if (p.now case PlayingEpisode(:final episode))
            tool(_StarTap(episode, c)),
          if (list)
            tool(
              IconTap(
                CupertinoIcons.list_bullet,
                label: p.isPodcast
                    ? 'Up next, notes and transcript'
                    : 'Bookmarks',
                color: c.ink,
                onTap: () => openContents(context, p, chapters: false),
              ),
            ),
        ],
      ),
    );
  }
}

class _StarTap extends StatelessWidget {
  const _StarTap(this.episode, this.c);
  final Episode episode;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    final on = pods.state(episode.id).starred;
    return IconTap(
      on ? CupertinoIcons.star_fill : CupertinoIcons.star,
      label: on ? 'Remove Star' : 'Star',
      color: c.ink,
      onTap: () => pods.star(episode, !on),
    );
  }
}

class _SleepTap extends StatelessWidget {
  const _SleepTap({required this.player, required this.c});
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final p = player;
    return Builder(
      builder: (context) => Named(
        'Sleep timer',
        child: Tap(
          label: 'Sleep timer',
          minSize: 44,
          onTap: () => showMenuAt(context, _sleep(context, p)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                p.sleep == null
                    ? CupertinoIcons.moon
                    : CupertinoIcons.moon_fill,
                size: 22,
                color: c.ink,
              ),
              if (p.sleep != null)
                Padding(
                  padding: const EdgeInsets.only(left: 5),
                  child: ValueListenableBuilder(
                    valueListenable: p.shown,
                    builder: (context, _, _) => Text(
                      p.sleepLeft != null
                          ? clock(p.sleepLeft!.inSeconds.toDouble())
                          : p.sleepIn > 1
                          ? '${p.sleepIn}'
                          : 'End',
                      style: context.note.copyWith(
                        color: c.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SpeedTap extends StatelessWidget {
  const _SpeedTap({required this.player, required this.c});
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) => Named(
      'Speed',
      child: Tap(
        label: 'Speed',
        minSize: 44,
        onTap: () => showMenuAt(context, _speeds(context)),
        child: Text(
          speedLabel(player.speed),
          style: context.strong.copyWith(color: c.ink),
        ),
      ),
    ),
  );

  List<MenuItem> _speeds(BuildContext context) {
    final p = player;
    return [
      for (final v in const [.75, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0])
        MenuItem(
          speedLabel(v),
          () => p.setSpeed(v),
          checked: (p.speed - v).abs() < .01,
        ),
      MenuItem('Other…', () async {
        final t = await ask(
          context,
          'Speed',
          text: p.speed.toString(),
          hint: '1.35',
          action: 'Set',
        );
        final v = double.tryParse((t ?? '').replaceAll(',', '.'));
        if (v != null) p.setSpeed(v.clamp(.5, 5));
      }),
      p.isPodcast
          ? MenuItem(
              'Trim Silence and More…',
              () => openEffects(context, p),
              icon: CupertinoIcons.waveform,
              apart: true,
            )
          : MenuItem(
              'Use ${speedLabel(p.speed)} for All Books',
              () => p.settings.setUsualSpeed(p.speed, podcast: false),
              apart: true,
            ),
    ];
  }
}

List<MenuItem> _sleep(BuildContext context, Player p) {
  final now = p.sleep, episodes = p.isPodcast;
  MenuItem ends(String title, SleepTimer t) => MenuItem(
    title,
    () => p.setSleep(t),
    checked:
        now != null &&
        now.minutes == 0 &&
        now.episodes == t.episodes &&
        now.chapters == t.chapters,
  );
  return [
    if (now != null) ...[
      if (p.sleepAt != null)
        MenuItem(
          'Add 5 Minutes',
          () => p.sleepLater(5),
          icon: CupertinoIcons.plus,
        ),
      MenuItem('Turn Off', () => p.setSleep(null), icon: CupertinoIcons.xmark),
    ],
    for (final (i, m) in const [5, 10, 15, 30, 45, 60].indexed)
      MenuItem(
        plural(m, 'minute'),
        () => p.setSleep(SleepTimer.minutes(m)),
        checked: now?.minutes == m,
        apart: i == 0 && now != null,
      ),
    MenuItem('Other…', () async {
      final t = await ask(
        context,
        'Sleep Timer',
        hint: 'Minutes',
        action: 'Start',
      );
      final m = int.tryParse(t ?? '');
      if (m != null && m > 0) p.setSleep(SleepTimer.minutes(m.clamp(1, 600)));
    }),
    if (p.chapter != null) ends('End of Chapter', const SleepTimer.chapters(1)),
    if (p.chapters.length > 2)
      ends('After 2 Chapters', const SleepTimer.chapters(2)),
    ends(
      episodes ? 'End of Episode' : 'End of Book',
      const SleepTimer.episodes(1),
    ),
    if (episodes) ends('After 2 Episodes', const SleepTimer.episodes(2)),
  ];
}

/// Says for a moment what was passed over, and takes it back. Or offers to pass
/// over what plays now, where the settings say to ask.
class SkippedPill extends StatelessWidget {
  const SkippedPill({super.key, required this.player, required this.c});
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([player.skipped, player.offered]),
    builder: (context, _) {
      final done = player.skipped.value, now = player.offered.value;
      final s = now ?? done;
      return IgnorePointer(
        ignoring: s == null,
        child: AnimatedOpacity(
          opacity: s == null ? 0 : 1,
          duration: Duration(milliseconds: c.eink ? 0 : 200),
          child: Center(
            child: s == null
                ? const SizedBox(height: 36)
                : Tap(
                    onTap: now == null ? player.hearSkipped : player.passOver,
                    child: Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: c.ink,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${now == null ? 'Skipped ${s.piece.a}' : s.piece.one}'
                            ', ${clock(s.length)}',
                            style: context.note.copyWith(
                              color: quiet(c.ground, c.ink),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            now == null ? 'Hear it' : 'Skip',
                            style: context.note.copyWith(
                              color: c.ground,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      );
    },
  );
}

/// What plays, floating above the tabs.
///
/// The player is pulled out of it, and follows the finger from the start.
class MiniPlayer extends StatefulWidget {
  const MiniPlayer({super.key, this.wide = false});
  final bool wide;
  static const _tall = 56.0, _gap = 8.0;

  /// With the air beneath it.
  static const height = _tall + _gap;

  /// How wide the cover in it is.
  static const cover = 40.0;

  static final _bar = GlobalKey();

  /// Its top above the bottom of the window, 0 while there is none.
  static double rest(Size window) =>
      switch (_bar.currentContext?.findRenderObject()) {
        final RenderBox box when box.attached && box.hasSize =>
          window.height - box.localToGlobal(Offset.zero).dy,
        _ => 0,
      };

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _up = AnimationController(vsync: this)
    ..addListener(() {
      if (_card != null) StepsBack.at.value = _up.value;
    });
  OverlayEntry? _card;
  bool _held = false;
  double _travel = 1;

  @override
  void dispose() {
    if (_card != null) scheduleMicrotask(() => StepsBack.at.value = 0);
    _letGo();
    _up.dispose();
    super.dispose();
  }

  void _letGo() {
    _card?.remove();
    _card?.dispose();
    _card = null;
  }

  void _begin(DragStartDetails _) {
    if (widget.wide || context.isWide || App.of(context).settings.paper) return;
    _held = true;
    // Caught on its way back.
    if (_card != null) return _up.stop();
    final navigator = Navigator.of(context, rootNavigator: true);
    final media = MediaQuery.of(navigator.context);
    final theme = CupertinoTheme.of(context);
    final start = CardStart(rest: MiniPlayer.rest(media.size));
    _travel = start.travel(media);
    _up.value = 0;
    final card = _card = OverlayEntry(
      builder: (_) => CupertinoTheme(
        data: theme,
        child: HeldCard(
          _up,
          start,
          child: const ExcludeSemantics(child: PlayerScreen(held: true)),
        ),
      ),
    );
    navigator.overlay!.insert(card);
  }

  void _move(DragUpdateDetails d) {
    if (_held) _up.value -= d.delta.dy / _travel;
  }

  /// [v] is how fast the finger went down as it let go.
  void _end(double v) {
    if (!_held) {
      if (v < -200) unawaited(openPlayer(context));
      return;
    }
    _held = false;
    final speed = -v / _travel;
    if (v < -400 || v < 100 && _up.value > .3) {
      unawaited(openPlayer(context, from: _up.value, speed: speed));
      // The sheet is there from the next frame on, in the same place.
      WidgetsBinding.instance.addPostFrameCallback((_) => _letGo());
      return;
    }
    _up.animateBackWith(sheetSpring(_up.value, 0, speed)).whenCompleteOrCancel(
      () {
        if (mounted && !_held) _letGo();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = widget.wide;
    final p = App.of(context).player;
    return ListenableBuilder(
      listenable: Listenable.merge([p, p.settings]),
      builder: (context, _) {
        final now = p.now;
        if (now == null) return const SizedBox();
        final s = p.settings, card = context.colors.card;
        return PlayerPaint(
          cover: p.cover,
          builder: (context, c) {
            // In the app's own colours it is a card, not a hole in the page.
            final ground = s.look == PlayerLook.match && !c.eink
                ? card
                : c.ground;
            return Padding(
              padding: EdgeInsets.fromLTRB(
                wide ? 16 : 8,
                0,
                wide ? 16 : 8,
                MiniPlayer._gap,
              ),
              child: GestureDetector(
                onVerticalDragStart: _begin,
                onVerticalDragUpdate: _move,
                onVerticalDragEnd: (d) => _end(d.primaryVelocity ?? 0),
                onVerticalDragCancel: () {
                  if (_held) _end(0);
                },
                child: Tap(
                  label: 'Open the player',
                  onTap: () => openPlayer(context),
                  child: Container(
                    key: MiniPlayer._bar,
                    height: MiniPlayer._tall,
                    padding: const EdgeInsets.fromLTRB(8, 0, 4, 0),
                    decoration: BoxDecoration(
                      color: ground,
                      borderRadius: BorderRadius.circular(14),
                      border: c.eink ? Border.all(color: c.ink) : null,
                      boxShadow: c.eink
                          ? null
                          : const [
                              BoxShadow(
                                color: Color(0x2e000000),
                                blurRadius: 18,
                                offset: Offset(0, 5),
                              ),
                              BoxShadow(
                                color: Color(0x1a000000),
                                blurRadius: 1.5,
                              ),
                            ],
                    ),
                    child: Row(
                      children: [
                        SizedBox.square(
                          dimension: MiniPlayer.cover,
                          child: CoverView(
                            p.cover,
                            title: now.title,
                            square: true,
                            shadow: false,
                            radius: 7,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _MiniLines(player: p, now: now, c: c),
                        ),
                        if (wide) SkipTap(p, back: true, color: c.ink),
                        p.loading
                            ? SizedBox(width: 44, child: Spinner(color: c.ink))
                            : IconTap(
                                p.playing
                                    ? CupertinoIcons.pause_fill
                                    : CupertinoIcons.play_fill,
                                label: p.playing ? 'Pause' : 'Play',
                                size: 25,
                                color: c.ink,
                                onTap: p.toggle,
                              ),
                        SkipTap(p, back: false, color: c.ink),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// The title, and beneath it only what wants to be told.
class _MiniLines extends StatelessWidget {
  const _MiniLines({required this.player, required this.now, required this.c});
  final Player player;
  final Playing now;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([player.skipped, player.offered]),
    builder: (context, _) {
      final done = player.skipped.value, offer = player.offered.value;
      final (news, act) = player.problem != null
          ? (player.problem, null)
          : offer != null
          ? ('Skip ${offer.piece.a}, ${clock(offer.length)}', player.passOver)
          : done != null
          ? (
              'Skipped ${done.piece.a}, ${clock(done.length)}. Hear it',
              player.hearSkipped,
            )
          : (null, null);
      final text = news == null
          ? null
          : Text(
              news,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.note.copyWith(
                color: act == null ? c.dim : c.ink,
                fontWeight: act == null ? null : FontWeight.w600,
              ),
            );
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            now.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.small.copyWith(
              color: c.ink,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (text != null) act == null ? text : Tap(onTap: act, child: text),
        ],
      );
    },
  );
}

/// How the player is painted, each shown as it will be.
class LookSheet extends StatelessWidget {
  const LookSheet({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    children: [
      SheetBar('Player Colour'),
      Expanded(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 32),
          child: LookChoice(),
        ),
      ),
    ],
  );
}

class LookChoice extends StatelessWidget {
  const LookChoice({super.key});

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), s = app.settings;
    return ListenableBuilder(
      listenable: Listenable.merge([s, app.player]),
      builder: (context, _) {
        final books = app.library.current;
        final cover =
            app.player.cover ??
            (books.isEmpty ? null : app.library.cover(books.first));
        return Column(
          children: [
            for (final look in PlayerLook.values)
              Tap(
                onTap: () => s.look = look,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    children: [
                      PlayerPaint(
                        cover: cover,
                        look: look,
                        builder: (context, c) => _Sample(c, cover == null),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(look.label, style: context.body),
                            Text(look.about, style: context.note),
                          ],
                        ),
                      ),
                      if (s.look == look)
                        Icon(
                          CupertinoIcons.checkmark,
                          size: 19,
                          color: context.colors.ink,
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A player the size of a stamp.
class _Sample extends StatelessWidget {
  const _Sample(this.c, this.bare);
  final PlayerColors c;
  final bool bare;

  @override
  Widget build(BuildContext context) => Container(
    width: 74,
    height: 50,
    padding: const EdgeInsets.symmetric(horizontal: 9),
    decoration: BoxDecoration(
      color: c.ground,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: context.colors.hair),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(CupertinoIcons.play_fill, size: 17, color: c.ink),
        const SizedBox(height: 5),
        Row(
          children: [
            Expanded(flex: 2, child: Container(height: 2.5, color: c.ink)),
            Expanded(flex: 3, child: Container(height: 2.5, color: c.faint)),
          ],
        ),
      ],
    ),
  );
}

/// How long an item runs, for lists.
String lengthOf(Book b) => b.duration > 0 ? span(b.duration) : '';
