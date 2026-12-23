import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/text.dart';
import '../podcasts/models.dart';
import '../podcasts/podcasts.dart';
import 'book_page.dart' show LongText;
import 'home.dart';
import 'theme.dart';
import 'widgets.dart';

/// `Today, 42 min left`.
String episodeLine(Podcasts pods, Episode e) {
  final s = pods.state(e.id);
  final length = pods.report(e.id)?.length ?? e.duration;
  final long = length <= 0
      ? ''
      : s.seconds > 0 && s.seconds < length
      ? '${span(length - s.seconds)} left'
      : span(length);
  return [
    if (e.published.year > 1970) day(e.published),
    if (long.isNotEmpty) long,
  ].join(', ');
}

List<MenuItem> episodeMenu(BuildContext context, Episode e) {
  final app = App.of(context), pods = app.podcasts;
  final s = pods.state(e.id), queued = pods.isQueued(e.id);
  final key = 'episode:${e.id}', kept = app.downloads.has(key);
  final show = pods.show(e.show);
  return [
    MenuItem('Play Next', () {
      pods.queue(e, 'next');
      say(context, 'Plays next');
    }, icon: CupertinoIcons.text_insert),
    queued
        ? MenuItem(
            'Remove from Up Next',
            () => pods.unqueue(e),
            icon: CupertinoIcons.minus_circle,
          )
        : MenuItem('Play Last', () {
            pods.queue(e, 'last');
            say(context, 'Added to Up Next');
          }, icon: CupertinoIcons.text_append),
    MenuItem(
      s.starred ? 'Remove Star' : 'Star',
      () => pods.star(e, !s.starred),
      icon: s.starred ? CupertinoIcons.star_slash : CupertinoIcons.star,
      apart: true,
    ),
    MenuItem(
      s.played ? 'Mark as Unplayed' : 'Mark as Played',
      () => pods.setPlayed(e, !s.played),
      icon: s.played
          ? CupertinoIcons.arrow_counterclockwise
          : CupertinoIcons.checkmark_circle,
    ),
    if (show != null)
      MenuItem(
        'Go to Show',
        () => Home.open(ShowScreen(show)),
        icon: CupertinoIcons.antenna_radiowaves_left_right,
      ),
    if (e.link.isNotEmpty || e.url.startsWith('http'))
      MenuItem(
        'Share…',
        () => SharePlus.instance.share(
          ShareParams(
            text: '${e.title}\n${e.link.isNotEmpty ? e.link : e.url}',
            sharePositionOrigin: const Rect.fromLTWH(100, 100, 10, 10),
          ),
        ),
        icon: CupertinoIcons.share,
      ),
    kept
        ? MenuItem(
            'Remove Download',
            () => pods.removeDownload(e),
            icon: CupertinoIcons.trash,
            destructive: true,
            apart: true,
          )
        : MenuItem(
            'Download',
            () => fetchEpisode(context, e),
            icon: CupertinoIcons.cloud_download,
            apart: true,
          ),
  ];
}

Future<void> fetchEpisode(BuildContext context, Episode e) async {
  final app = App.of(context);
  if (await app.podcasts.download(e) || !context.mounted) return;
  final problem = app.downloads.problem('episode:${e.id}');
  if (problem != null) say(context, problem);
}

/// The round button that plays an episode and shows how far it is.
class PlayDot extends StatelessWidget {
  const PlayDot(this.episode, {super.key, this.size = 34});
  final Episode episode;
  final double size;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), p = app.player, c = context.colors;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final now = p.isNow(episode.id);
        final s = app.podcasts.state(episode.id);
        return Tap(
          label: now && p.playing ? 'Pause' : 'Play ${episode.title}',
          minSize: 44,
          onTap: () => now ? p.toggle() : unawaited(p.playEpisode(episode)),
          child: Ring(
            episode.duration > 0 ? s.seconds / episode.duration : 0,
            size: size,
            stroke: 2,
            child: now && p.loading
                ? CupertinoActivityIndicator(radius: size * .22, color: c.ink)
                : Icon(
                    now && p.playing
                        ? CupertinoIcons.pause_fill
                        : CupertinoIcons.play_fill,
                    size: size * .46,
                    color: s.played ? c.dim : c.ink,
                  ),
          ),
        );
      },
    );
  }
}

/// An episode in a list.
class EpisodeTile extends StatelessWidget {
  const EpisodeTile(this.episode, {super.key, this.art = true});
  final Episode episode;

  /// Off on the page of its show, where all look the same.
  final bool art;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    final e = episode, s = pods.state(e.id), c = context.colors;
    final show = pods.show(e.show);
    final key = 'episode:${e.id}';
    final on = app.downloads.progress(key);
    final step = pods.steps[e.id];
    final report = pods.report(e.id);
    final notes = e.notes.isEmpty || art ? '' : plain(e.notes);
    return Tap(
      onTap: () => push(context, EpisodePage(e)),
      onLongPress: () => showMenuAt(context, episodeMenu(context, e)),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 12, 10, 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.hair, width: .5)),
        ),
        child: Row(
          children: [
            if (art) ...[
              SizedBox(
                width: 56,
                height: 56,
                child: CoverView(
                  pods.art(show, e),
                  title: show?.title ?? e.title,
                  square: true,
                  shadow: false,
                ),
              ),
              const SizedBox(width: 14),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      if (art && show != null) show.title,
                      if (!art) episodeLine(pods, e),
                    ].join(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.note,
                  ),
                  Text(
                    e.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.strong.copyWith(
                      fontSize: 15.5,
                      height: 1.25,
                      color: s.played ? c.dim : c.ink,
                    ),
                  ),
                  if (notes.isNotEmpty)
                    Text(
                      notes.replaceAll('\n', ' '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.note,
                    ),
                  if (art ||
                      step != null ||
                      on != null ||
                      s.starred ||
                      app.downloads.has(key) ||
                      pods.isQueued(e.id))
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            step ??
                                (on != null
                                    ? 'Downloading, ${(on * 100).round()}%'
                                    : art
                                    ? episodeLine(pods, e)
                                    : report?.summary ?? ''),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.note,
                          ),
                        ),
                        const SizedBox(width: 6),
                        for (final (yes, icon) in [
                          (s.starred, CupertinoIcons.star_fill),
                          (
                            app.downloads.has(key),
                            CupertinoIcons.arrow_down_circle_fill,
                          ),
                          (pods.isQueued(e.id), CupertinoIcons.text_append),
                          (s.played, CupertinoIcons.checkmark_alt),
                        ])
                          if (yes)
                            Padding(
                              padding: const EdgeInsets.only(right: 5),
                              child: Icon(icon, size: 13, color: c.dim),
                            ),
                      ],
                    ),
                ],
              ),
            ),
            PlayDot(e),
          ],
        ),
      ),
    );
  }
}

/// A show in a list.
class ShowRow extends StatelessWidget {
  const ShowRow(this.show, {super.key, this.rank});
  final Show show;
  final int? rank;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    return Tap(
      onTap: () => push(context, ShowScreen(show)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: CoverView(
                pods.art(show),
                title: show.title,
                square: true,
                shadow: false,
              ),
            ),
            if (rank != null)
              SizedBox(
                width: 40,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: context.section.copyWith(fontSize: 19),
                ),
              )
            else
              const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    show.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.strong.copyWith(fontSize: 16),
                  ),
                  Text(
                    show.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.note,
                  ),
                ],
              ),
            ),
            Icon(
              CupertinoIcons.chevron_right,
              size: 15,
              color: context.colors.dim,
            ),
          ],
        ),
      ),
    );
  }
}

enum _Filter { all, unplayed, downloaded }

/// A show and its episodes.
class ShowScreen extends StatefulWidget {
  const ShowScreen(this.show, {super.key});
  final Show show;
  @override
  State<ShowScreen> createState() => _ShowScreenState();
}

class _ShowScreenState extends State<ShowScreen> {
  ShowPage? _page;
  String? _problem;
  _Filter _filter = _Filter.all;
  bool _oldFirst = false;
  bool _asked = false;
  bool _busy = false;
  final _text = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_load());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final pods = App.of(context).podcasts;
    try {
      final p = await pods.page(widget.show);
      if (mounted) setState(() => _page = p);
      // What was kept shows at once; what is new follows.
      final fresh = await pods.page(widget.show, fresh: true);
      if (mounted) setState(() => _page = fresh);
    } catch (e) {
      if (mounted && _page == null) setState(() => _problem = '$e');
    }
  }

  Future<void> _follow(Podcasts pods, Show show, bool follows) async {
    if (follows) return pods.unfollow(show);
    setState(() => _busy = true);
    try {
      await pods.follow(show);
    } catch (e) {
      if (mounted) say(context, '$e');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads]),
      builder: (context, _) {
        final show = _page?.show ?? widget.show, c = context.colors;
        final follows = pods.shows.any(
          (s) => s.id == show.id || s.feed != null && s.feed == show.feed,
        );
        var list = _page?.episodes ?? const <Episode>[];
        final q = _text.text.trim();
        list = [
          for (final e in _oldFirst ? list.reversed : list)
            if (switch (_filter) {
                  _Filter.all => true,
                  _Filter.unplayed => !pods.state(e.id).played,
                  _Filter.downloaded => app.downloads.has('episode:${e.id}'),
                } &&
                (q.isEmpty || matches(q, e.title)))
              e,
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
              items: () => [
                for (final f in _Filter.values)
                  MenuItem(
                    switch (f) {
                      _Filter.all => 'All Episodes',
                      _Filter.unplayed => 'Unplayed',
                      _Filter.downloaded => 'Downloaded',
                    },
                    () => setState(() => _filter = f),
                    checked: _filter == f,
                  ),
                MenuItem(
                  _oldFirst ? 'Newest First' : 'Oldest First',
                  () => setState(() => _oldFirst = !_oldFirst),
                  icon: CupertinoIcons.arrow_up_arrow_down,
                  apart: true,
                ),
                if (show.link.isNotEmpty)
                  MenuItem(
                    'Open Website',
                    () => launchUrl(
                      Uri.parse(show.link),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: CupertinoIcons.globe,
                  ),
              ],
            ),
          ),
          child: CustomScrollView(
            slivers: [
              SliverSafeArea(
                bottom: false,
                sliver: SliverList.list(
                  children: [
                    const SizedBox(height: 14),
                    SizedBox(
                      height: 200,
                      child: CoverView(
                        pods.art(show),
                        title: show.title,
                        square: true,
                        radius: 8,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(28, 20, 28, 0),
                      child: Column(
                        children: [
                          Text(
                            show.title,
                            textAlign: TextAlign.center,
                            style: context.headline.copyWith(fontSize: 25),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            show.author,
                            textAlign: TextAlign.center,
                            style: context.small.copyWith(color: c.dim),
                          ),
                          const SizedBox(height: 16),
                          if (show.source != ShowSource.server)
                            PillButton(
                              follows ? 'Following' : 'Follow',
                              icon: follows
                                  ? CupertinoIcons.checkmark
                                  : CupertinoIcons.plus,
                              quiet: follows,
                              busy: _busy,
                              onTap: () => _follow(pods, show, follows),
                            ),
                          const SizedBox(height: 16),
                        ],
                      ),
                    ),
                    if (show.about.isNotEmpty)
                      LongText(plain(show.about), lines: 3),
                    if ((_page?.episodes.length ?? 0) > 20)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                        child: CupertinoSearchTextField(
                          controller: _text,
                          placeholder: 'Search Episodes',
                          style: context.body,
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    SectionTitle(switch (_filter) {
                      _Filter.all => 'Episodes',
                      _Filter.unplayed => 'Unplayed',
                      _Filter.downloaded => 'Downloaded',
                    }, top: 18),
                    if (_page == null)
                      Padding(
                        padding: const EdgeInsets.all(36),
                        child: Center(
                          child: _problem == null
                              ? const CupertinoActivityIndicator()
                              : Text(
                                  _problem!,
                                  textAlign: TextAlign.center,
                                  style: context.small.copyWith(color: c.dim),
                                ),
                        ),
                      ),
                  ],
                ),
              ),
              SliverList.builder(
                itemCount: list.length,
                itemBuilder: (_, i) =>
                    EpisodeTile(list[i], key: ValueKey(list[i].id), art: false),
              ),
              const SliverSafeArea(
                top: false,
                sliver: SliverPadding(padding: EdgeInsets.only(bottom: 24)),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// An episode with its notes.
class EpisodePage extends StatefulWidget {
  const EpisodePage(this.episode, {super.key});
  final Episode episode;
  @override
  State<EpisodePage> createState() => _EpisodePageState();
}

class _EpisodePageState extends State<EpisodePage> {
  late Episode _e = widget.episode;
  bool _asked = false, _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(
      App.of(context).podcasts.full(_e).then((e) {
        if (mounted) {
          setState(() {
            _e = e;
            _ready = true;
          });
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts, p = app.player;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads, p]),
      builder: (context, _) {
        final c = context.colors, show = pods.show(_e.show);
        final s = pods.state(_e.id), now = p.isNow(_e.id);
        final key = 'episode:${_e.id}';
        final kept = app.downloads.has(key), on = app.downloads.progress(key);
        final report = pods.report(_e.id), step = pods.steps[_e.id];
        final notes = plain(_e.notes);
        return CupertinoPageScaffold(
          navigationBar: CupertinoNavigationBar(
            previousPageTitle: 'Back',
            automaticBackgroundVisibility: true,
            transitionBetweenRoutes: false,
            backgroundColor: c.paper.withValues(alpha: .9),
            border: null,
            trailing: MoreButton(
              round: true,
              items: () => episodeMenu(context, _e),
            ),
          ),
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              20,
              MediaQuery.paddingOf(context).top + 58,
              20,
              MediaQuery.paddingOf(context).bottom + 32,
            ),
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 92,
                    height: 92,
                    child: CoverView(
                      pods.art(show, _e),
                      title: show?.title ?? _e.title,
                      square: true,
                      radius: 6,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(episodeLine(pods, _e), style: context.note),
                        if (show != null)
                          Tap(
                            onTap: () => push(context, ShowScreen(show)),
                            child: Text(
                              show.title,
                              maxLines: 2,
                              style: context.strong,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(_e.title, style: context.headline.copyWith(fontSize: 25)),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: PillButton(
                      now && p.playing
                          ? 'Pause'
                          : s.seconds > 0
                          ? 'Continue'
                          : 'Play',
                      icon: now && p.playing
                          ? CupertinoIcons.pause_fill
                          : CupertinoIcons.play_fill,
                      wide: true,
                      onTap: () =>
                          now ? p.toggle() : unawaited(p.playEpisode(_e)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: PillButton(
                      on != null
                          ? step ?? '${(on * 100).round()}%'
                          : kept
                          ? 'Downloaded'
                          : 'Download',
                      icon: kept
                          ? CupertinoIcons.checkmark
                          : CupertinoIcons.cloud_download,
                      quiet: true,
                      wide: true,
                      onTap: on != null
                          ? () => app.downloads.stop(key)
                          : kept
                          ? () => showSheet<void>(
                              context,
                              (_) => AdSheet(_e),
                              height: .7,
                            )
                          : () => fetchEpisode(context, _e),
                    ),
                  ),
                ],
              ),
              if (report != null || step != null)
                Tap(
                  onTap: () =>
                      showSheet<void>(context, (_) => AdSheet(_e), height: .7),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Row(
                      children: [
                        Icon(CupertinoIcons.scissors, size: 17, color: c.dim),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            step ?? report!.summary,
                            style: context.small.copyWith(color: c.dim),
                          ),
                        ),
                        Icon(
                          CupertinoIcons.chevron_right,
                          size: 14,
                          color: c.dim,
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 22),
              if (notes.isNotEmpty)
                NotesText(notes, onTime: (t) => p.playEpisode(_e, at: t))
              else if (!_ready)
                const CupertinoActivityIndicator(),
            ],
          ),
        );
      },
    );
  }
}

/// Notes whose addresses open, and whose times play from there.
class NotesText extends StatefulWidget {
  const NotesText(this.text, {super.key, required this.onTime});
  final String text;
  final ValueChanged<double> onTime;
  @override
  State<NotesText> createState() => _NotesTextState();
}

class _NotesTextState extends State<NotesText> {
  static final _links = RegExp(
    r'(https?://[^\s<>()]+[^\s<>().,;:!?])|(?<![\d:])(\d{1,2}(?::\d\d){1,2})(?![\d:])',
  );
  final _taps = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  void _clear() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in _links.allMatches(widget.text)) {
      spans.add(TextSpan(text: widget.text.substring(at, m.start)));
      at = m.end;
      final tap = TapGestureRecognizer();
      _taps.add(tap);
      tap.onTap = () {
        if (m[1] case final url?) {
          unawaited(
            launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
          );
        } else {
          widget.onTime(
            m[2]!.split(':').fold(0, (n, p) => n * 60 + int.parse(p)),
          );
        }
      };
      spans.add(
        TextSpan(
          text: m[0],
          recognizer: tap,
          style: const TextStyle(decoration: TextDecoration.underline),
        ),
      );
    }
    spans.add(TextSpan(text: widget.text.substring(at)));
    return Text.rich(
      TextSpan(children: spans),
      style: context.body.copyWith(fontSize: 16, height: 1.45),
    );
  }
}

/// What the check for ads found, stretch by stretch.
class AdSheet extends StatelessWidget {
  const AdSheet(this.episode, {super.key});
  final Episode episode;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts, p = app.player;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads]),
      builder: (context, _) {
        final r = pods.report(episode.id), step = pods.steps[episode.id];
        final skips = [
          for (final s in r?.skips ?? const <Skip>[])
            if (s.kind != 'slot') s,
        ];
        return Column(
          children: [
            const SheetBar('Ads in This Episode'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(top: 8, bottom: 40),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(28, 0, 28, 20),
                    child: Text(
                      step ??
                          (r == null
                              ? 'This episode was not checked.'
                              : '${r.summary}. Nothing is cut from the file, '
                                    'so tap a stretch to hear it.'),
                      style: context.small.copyWith(
                        color: context.colors.dim,
                        height: 1.4,
                      ),
                    ),
                  ),
                  if (skips.isNotEmpty)
                    Group(
                      children: [
                        for (final s in skips)
                          GroupRow(
                            switch (s.kind) {
                              'ad' => 'Ad',
                              'promo' => 'Promotion',
                              _ => 'Sponsor',
                            },
                            about: s.why,
                            value: '${clock(s.from)}–${clock(s.to)}',
                            chevron: false,
                            onTap: () => p.playEpisode(episode, at: s.from),
                          ),
                      ],
                    ),
                  if (r != null && r.sources.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(28, 0, 28, 20),
                      child: Text(
                        'Checked with: ${r.sources.join(', ')}.',
                        style: context.note.copyWith(height: 1.4),
                      ),
                    ),
                  Group(
                    children: [
                      GroupRow(
                        'Check Again',
                        chevron: false,
                        onTap: step != null
                            ? null
                            : () => pods.checkAgain(episode).catchError((
                                Object e,
                              ) {
                                if (context.mounted) say(context, '$e');
                              }),
                      ),
                      GroupRow(
                        'Remove Download',
                        destructive: true,
                        onTap: () {
                          unawaited(pods.removeDownload(episode));
                          Navigator.pop(context);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
