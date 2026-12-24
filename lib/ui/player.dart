import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/settings.dart';
import '../device/device.dart';
import '../player/player.dart';
import '../player/video.dart';
import '../podcasts/models.dart';
import 'eink.dart';
import 'book_page.dart';
import 'home.dart';
import 'paint.dart';
import 'player_sheets.dart';
import 'episodes.dart';
import 'podcast_pages.dart';
import 'theme.dart';
import 'widgets.dart';

part 'player_bar.dart';

bool get _onIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

Future<void> openPlayer(BuildContext context) {
  final window = MediaQuery.sizeOf(
    Navigator.of(context, rootNavigator: true).context,
  );
  return showSheet<void>(
    context,
    (_) => const PlayerScreen(),
    height: .955,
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
  _ => back ? CupertinoIcons.gobackward_15 : CupertinoIcons.goforward_15,
};

class PlayerScreen extends StatelessWidget {
  const PlayerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = App.of(context).player;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final now = p.now;
        if (now == null) {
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

class _Face extends StatelessWidget {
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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final side = box.maxWidth > 480 ? 48.0 : 28.0;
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
        _Title(player: p, now: now, c: c),
        SizedBox(height: low ? 4 : 12),
        _Scrubber(player: p, c: c),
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
    },
  );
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
  const _Title({required this.player, required this.now, required this.c});
  final Player player;
  final Playing now;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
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
      const SizedBox(width: 12),
      MoreButton(color: c.ink, round: true, items: () => _more(context)),
    ],
  );

  List<MenuItem> _more(BuildContext context) {
    final app = App.of(context), p = player;
    void leaveFor(Widget page) {
      Navigator.pop(context);
      Home.open(page);
    }

    final look = MenuItem(
      'Player Colour…',
      () => showSheet<void>(context, (_) => const LookSheet(), height: .5),
      icon: CupertinoIcons.circle_lefthalf_fill,
      apart: true,
    );
    final close = MenuItem('Stop Playing', p.close, icon: CupertinoIcons.xmark);
    switch (now) {
      case PlayingBook(:final book):
        final kept = app.downloads.has('audio:${book.id}');
        return [
          MenuItem(
            'Go to Book',
            () => leaveFor(BookPage(book)),
            icon: CupertinoIcons.book,
          ),
          MenuItem('Add Bookmark', () {
            unawaited(p.addBookmark());
            say(context, 'Bookmark at ${clock(p.position.value)}');
          }, icon: CupertinoIcons.bookmark),
          if (!kept)
            MenuItem(
              'Download',
              () => app.library.fetchAudio(book),
              icon: CupertinoIcons.cloud_download,
            ),
          MenuItem(
            'Mark as Finished',
            p.markPlayed,
            icon: CupertinoIcons.checkmark_circle,
          ),
          look,
          close,
        ];
      case PlayingEpisode(:final show, :final episode):
        final starred = app.podcasts.state(episode.id).starred;
        final kept = app.downloads.has('episode:${episode.id}');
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
          MenuItem(
            starred ? 'Remove Star' : 'Star',
            () => app.podcasts.star(episode, !starred),
            icon: starred ? CupertinoIcons.star_slash : CupertinoIcons.star,
            apart: true,
          ),
          MenuItem(
            'Add Bookmark',
            () => markHere(context, p),
            icon: CupertinoIcons.bookmark,
          ),
          MenuItem(
            'Add to Playlist…',
            () => addToPlaylist(context, [episode]),
            icon: CupertinoIcons.text_badge_plus,
          ),
          if (addressOf(app.podcasts, episode) case final address?) ...[
            MenuItem(
              'Share Episode…',
              () => shareText(context, '${episode.title}\n$address'),
              icon: CupertinoIcons.share,
            ),
            if (addressOf(app.podcasts, episode, p.position.value)
                case final here? when here != address)
              MenuItem(
                'Share from ${clock(p.position.value)}…',
                () => shareText(context, '${episode.title}\n$here'),
                icon: CupertinoIcons.clock,
              ),
          ],
          if (!kept)
            MenuItem(
              'Download and Check for Ads',
              () => fetchEpisode(context, episode),
              icon: CupertinoIcons.cloud_download,
              apart: true,
            ),
          MenuItem(
            'Mark as Played',
            p.markPlayed,
            icon: CupertinoIcons.checkmark_circle,
            apart: kept,
          ),
          MenuItem(
            'Archive',
            () => archive(context, [episode], true),
            icon: CupertinoIcons.archivebox,
          ),
          look,
          close,
        ];
    }
  }
}

class _Scrubber extends StatefulWidget {
  const _Scrubber({required this.player, required this.c});
  final Player player;
  final PlayerColors c;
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
                onTap: () => openContents(context, p),
                label: 'Chapters',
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
          IconTap(
            skipIcon(s.back, back: true),
            label: 'Back ${s.back} seconds',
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
          IconTap(
            skipIcon(s.forward, back: false),
            label: 'Forward ${s.forward} seconds',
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

class _Volume extends StatelessWidget {
  const _Volume({required this.player, required this.c});
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) => _row(App.of(context).device);

  Widget _row(Device device) => Row(
    children: [
      Icon(CupertinoIcons.speaker_fill, size: 15, color: c.dim),
      const SizedBox(width: 8),
      Expanded(
        child: _onIos
            // The iPhone's own volume, as its buttons change it.
            ? SizedBox(
                height: 32,
                child: UiKitView(
                  key: ValueKey(c.ink),
                  viewType: 'canto/volume',
                  // Not after the sheet has decided that this is no swipe.
                  gestureRecognizers: {
                    Factory<OneSequenceGestureRecognizer>(
                      EagerGestureRecognizer.new,
                    ),
                  },
                  creationParams: c.ink.toARGB32(),
                  creationParamsCodec: const StandardMessageCodec(),
                ),
              )
            : ValueListenableBuilder(
                valueListenable:
                    device.volume ?? ValueNotifier(player.settings.volume),
                builder: (context, volume, _) => Bar(
                  value: volume,
                  ink: c.dim,
                  thickness: 4,
                  label: 'Volume',
                  onChanged: (v) => device.volume != null
                      ? device.setVolume(v)
                      : player.settings.volume = v,
                ),
              ),
      ),
      const SizedBox(width: 8),
      Icon(CupertinoIcons.speaker_3_fill, size: 17, color: c.dim),
    ],
  );
}

class _Tools extends StatelessWidget {
  const _Tools({required this.player, required this.c, this.list = true});
  final Player player;
  final PlayerColors c;

  /// Offers the chapters and the rest.
  final bool list;

  @override
  Widget build(BuildContext context) {
    final p = player, device = App.of(context).device;
    Widget tool(Widget child) => Expanded(child: Center(child: child));
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          tool(_SpeedTap(player: p, c: c)),
          tool(_SleepTap(player: p, c: c)),
          if (_onIos)
            tool(
              SizedBox(
                width: 44,
                height: 44,
                child: UiKitView(
                  key: ValueKey(c.ink),
                  viewType: 'canto/airplay',
                  creationParams: c.ink.toARGB32(),
                  creationParamsCodec: const StandardMessageCodec(),
                ),
              ),
            ),
          if (device.listsOutputs)
            tool(
              IconTap(
                CupertinoIcons.hifispeaker,
                label: 'Speakers and headphones',
                color: c.ink,
                onTap: device.chooseOutput,
              ),
            ),
          if (list)
            tool(
              IconTap(
                CupertinoIcons.list_bullet,
                label: p.isPodcast
                    ? 'Up next, chapters and transcript'
                    : 'Chapters and bookmarks',
                color: c.ink,
                onTap: () => openContents(context, p),
              ),
            ),
        ],
      ),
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

/// Says for a moment that an ad was passed over, and takes it back.
class SkippedPill extends StatelessWidget {
  const SkippedPill({super.key, required this.player, required this.c});
  final Player player;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Skip?>(
    valueListenable: player.skipped,
    builder: (context, s, _) => IgnorePointer(
      ignoring: s == null,
      child: AnimatedOpacity(
        opacity: s == null ? 0 : 1,
        duration: c.eink ? Duration.zero : const Duration(milliseconds: 200),
        child: Center(
          child: s == null
              ? const SizedBox(height: 36)
              : Tap(
                  onTap: player.hearSkipped,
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
                          '${switch (s.kind) {
                            'ad' => 'Skipped an ad',
                            'promo' => 'Skipped a promotion',
                            _ => 'Skipped a sponsor',
                          }}, ${clock(s.length)}',
                          style: context.note.copyWith(color: c.ground),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Hear it',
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
    ),
  );
}

/// The strip above the tabs while something plays.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, this.wide = false});
  final bool wide;
  static const height = 62.0;

  @override
  Widget build(BuildContext context) {
    final p = App.of(context).player;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final now = p.now;
        if (now == null) return const SizedBox();
        return PlayerPaint(
          cover: p.cover,
          builder: (context, c) => GestureDetector(
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) < -200) {
                unawaited(openPlayer(context));
              }
            },
            child: Tap(
              label: 'Open the player',
              onTap: () => openPlayer(context),
              child: Container(
                height: height,
                decoration: BoxDecoration(
                  color: c.ground,
                  border: Border(
                    top: BorderSide(color: c.faint, width: .5),
                    bottom: BorderSide(color: c.faint, width: .5),
                  ),
                ),
                child: Stack(
                  children: [
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: wide ? 24 : 16),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 44,
                            height: 44,
                            child: CoverView(
                              p.cover,
                              title: now.title,
                              square: true,
                              shadow: false,
                              radius: 4,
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
                                _MiniLine(player: p, now: now, c: c),
                              ],
                            ),
                          ),
                          if (wide)
                            IconTap(
                              skipIcon(p.settings.back, back: true),
                              label: 'Back ${p.settings.back} seconds',
                              color: c.ink,
                              onTap: () => p.skip(-p.settings.back),
                            ),
                          p.loading
                              ? SizedBox(
                                  width: 44,
                                  child: Spinner(color: c.ink),
                                )
                              : IconTap(
                                  p.playing
                                      ? CupertinoIcons.pause_fill
                                      : CupertinoIcons.play_fill,
                                  label: p.playing ? 'Pause' : 'Play',
                                  size: 26,
                                  color: c.ink,
                                  onTap: p.toggle,
                                ),
                          IconTap(
                            skipIcon(p.settings.forward, back: false),
                            label: 'Forward ${p.settings.forward} seconds',
                            color: c.ink,
                            onTap: () => p.skip(p.settings.forward),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 2,
                      child: ValueListenableBuilder(
                        valueListenable: p.shown,
                        builder: (context, at, _) => FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: p.duration <= 0
                              ? 0
                              : (at / p.duration).clamp(0, 1),
                          child: ColoredBox(color: c.ink),
                        ),
                      ),
                    ),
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

class _MiniLine extends StatelessWidget {
  const _MiniLine({required this.player, required this.now, required this.c});
  final Player player;
  final Playing now;
  final PlayerColors c;

  @override
  Widget build(BuildContext context) {
    final style = context.note.copyWith(color: c.dim);
    return ValueListenableBuilder(
      valueListenable: player.skipped,
      builder: (context, skip, _) => ValueListenableBuilder(
        valueListenable: player.shown,
        builder: (context, at, _) => Text(
          player.problem ??
              (skip != null
                  ? 'Skipped ${clock(skip.length)} of ads'
                  : player.duration <= 0
                  ? now.author
                  : player.chapter != null && !player.isPodcast
                  ? player.chapter!.title
                  : '${span((player.duration - at) / player.speed)} left'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
    );
  }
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
