import 'package:audio_service/audio_service.dart';

import '../core/models.dart';
import '../core/text.dart';
import '../podcasts/models.dart';
import '../podcasts/podcasts.dart';
import 'player.dart';

/// The lists a car shows, and what it starts from them.
class Browser {
  Browser(this.player);
  final Player player;

  Podcasts get _pods => player.podcasts;

  /// Cars show four at most.
  static const _tops = {
    'line': 'Up Next',
    'podcasts': 'Podcasts',
    'books': 'Audiobooks',
    'downloads': 'Downloads',
  };

  /// Cars stop listing somewhere, and looking for long is no good on the road.
  static const _most = 100;

  List<MediaItem> children(String id) {
    final cut = id.indexOf(':');
    final kind = cut < 0 ? id : id.substring(0, cut);
    return switch (kind) {
      AudioService.browsableRootId => [
        for (final MapEntry(:key, :value) in _tops.entries)
          MediaItem(id: key, title: value, playable: false),
      ],
      AudioService.recentRootId => _episodes(_pods.upNext.take(1)),
      'line' => _episodes(_pods.upNext),
      'podcasts' => [
        for (final (id, title, list) in [
          ('fresh', 'New Releases', _pods.fresh),
          ('begun', 'In Progress', _pods.begun),
        ])
          MediaItem(
            id: '$id:',
            title: title,
            displaySubtitle: plural(list.length, 'episode'),
            playable: false,
          ),
        for (final s in _pods.shows)
          MediaItem(
            id: 'show:${s.id}',
            title: s.title,
            displaySubtitle: s.author,
            artUri: _art(s),
            playable: false,
          ),
      ],
      'books' => [for (final b in _books().take(_most)) _book(b)],
      _ => _episodes(_pods.listOf(id), id),
    };
  }

  /// Begun ones first, the last one on top.
  List<Book> _books() {
    final lib = player.library;
    DateTime at(Book b) =>
        lib.place(b.id)?.updated ?? DateTime.fromMillisecondsSinceEpoch(0);
    final all = [
      for (final b in lib.books)
        if (b.audio) b,
    ];
    return all..sort((a, b) {
      final by = at(b).compareTo(at(a));
      return by != 0 ? by : a.title.compareTo(b.title);
    });
  }

  Uri? _art(Show? s, [Episode? e]) {
    final source = _pods.art(s, e);
    // A car cannot sign in anywhere.
    if (source == null || source.headers != null) return null;
    return Uri.tryParse(source.url);
  }

  MediaItem _book(Book b) => MediaItem(
    id: 'book:${b.id}',
    title: b.title,
    artist: b.author,
    playable: true,
  );

  List<MediaItem> _episodes(Iterable<Episode> list, [String from = '']) => [
    for (final e in list.take(_most))
      MediaItem(
        id: 'episode:${e.id}|$from',
        title: e.title,
        artist: _pods.show(e.show)?.title ?? '',
        displaySubtitle: _pods.show(e.show)?.title,
        artUri: _art(_pods.show(e.show), e),
        playable: true,
        extras: {
          // How much was heard, as a car wants to know it.
          'android.media.extra.PLAYBACK_STATUS': _pods.state(e.id).played
              ? 2
              : _pods.state(e.id).isPartly
              ? 1
              : 0,
        },
      ),
  ];

  Future<void> play(String id) async {
    final cut = id.indexOf(':');
    if (cut < 0) return;
    final rest = id.substring(cut + 1);
    if (id.startsWith('book:')) {
      if (player.library.book(rest) case final b?) await player.playBook(b);
      return;
    }
    final bar = rest.lastIndexOf('|');
    final e = _pods.episode(bar < 0 ? rest : rest.substring(0, bar));
    final from = bar < 0 ? '' : rest.substring(bar + 1);
    if (e != null) {
      await player.playEpisode(e, from: from.isEmpty ? null : from);
    }
  }

  /// What fits some words, the likeliest first.
  List<MediaItem> search(String words) {
    final all = words.toLowerCase().split(RegExp(r'\W+'))
      ..removeWhere((w) => w.isEmpty);
    if (all.isEmpty) return const [];
    bool fits(String text) {
      final t = text.toLowerCase();
      return all.every(t.contains);
    }

    final shows = [
      for (final s in _pods.shows)
        if (fits(s.title)) s,
    ];
    return [
      for (final s in shows)
        // The newest one that was not heard yet.
        ..._episodes(
          _pods.shown(s.id).where((e) => !_pods.state(e.id).played).take(1),
          'show:${s.id}',
        ),
      for (final b in _books())
        if (fits('${b.title} ${b.author}')) _book(b),
      ..._episodes(
        [
          for (final s in _pods.shows)
            for (final e in _pods.shown(s.id))
              if (fits('${e.title} ${s.title}')) e,
        ].take(20),
      ),
    ];
  }

  /// Said to a car or a speaker. Nothing in particular means going on.
  Future<void> playWords(String words) async {
    if (words.trim().isEmpty) {
      if (player.isOpen) return player.play();
      final next = _pods.upNext.firstOrNull;
      if (next != null) return player.playEpisode(next);
      final book = _books().firstOrNull;
      if (book != null) return player.playBook(book);
      return;
    }
    if (search(words).firstOrNull case final found?) await play(found.id);
  }
}
