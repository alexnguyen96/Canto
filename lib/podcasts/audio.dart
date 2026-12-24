part of 'podcasts.dart';

/// What the player needs for an episode.
class EpisodeAudio {
  const EpisodeAudio(
    this.url, {
    this.chapters = const [],
    this.skips = const [],
    this.cuts = const [],
  });
  final String url;
  final List<Chapter> chapters;
  final List<Skip> skips;

  /// Stretches the file does without, in seconds of the whole episode.
  final List<(double, double)> cuts;
}

/// What an episode sounds like, and having it offline.
extension EpisodeSound on Podcasts {
  /// Where an episode can be fetched right now.
  Future<String> _address(Episode e) async {
    final s = show(e.show);
    if (e.show == PocketCasts.filesShow) return pocketCasts.fileUrl(e.id);
    if (s?.source == ShowSource.server) {
      final [_, account, item] = s!.id.split(':');
      final server = library.servers[account];
      if (server is! Audiobookshelf) {
        throw const ServerException('Not signed in to that server.');
      }
      final l = await server.play(item, e.id);
      return l.recording.tracks.first.url;
    }
    return e.url;
  }

  /// The file of an episode, downloaded or left from listening to it.
  Kept? copyOf(String id) =>
      downloads['episode:$id'] ?? downloads['stream:$id'];

  // Ahead of the player

  /// Whether inserted ads are skipped in streams, at least on Wi-Fi.
  bool get skipsInStreams =>
      Ahead.works && settings.findsAds && settings.lookAhead != LookAhead.never;

  /// What to call a download, which is the only way to be rid of them when
  /// streams keep theirs.
  String get downloadLabel => settings.findsAds && !skipsInStreams
      ? 'Download to Skip Ads'
      : 'Download';

  /// Begins to fetch an episode that is about to be streamed. Null when it is
  /// to be streamed the plain way.
  Future<Ahead?> fetchAhead(Episode e) async {
    if (!skipsInStreams) return null;
    final url = Uri.tryParse(e.url);
    // Only MP3 files can be checked for inserted ads, and a server at home
    // inserts none.
    if (url == null ||
        !url.scheme.startsWith('http') ||
        e.isVideo ||
        e.show == PocketCasts.filesShow ||
        show(e.show)?.source == ShowSource.server ||
        _extension(e, url) != 'mp3' ||
        downloads.progress('episode:${e.id}') != null) {
      return null;
    }
    if (settings.lookAhead == LookAhead.wifi && await isMetered()) return null;
    final path = await files.path('streams/parts/${newId()}');
    if (path == null) return null;
    final a = Ahead(client, url, path);
    try {
      await a.start();
      return a;
    } on Exception catch (error) {
      debugPrint('Ahead: $error');
      a.stop();
      return null;
    }
  }

  /// Finds the ads in an episode while it arrives. [soon] hears of those in its
  /// first minutes. When this is done, its file is kept for a while, and
  /// [audio] knows all of them.
  Future<void> lookInto(
    Episode e,
    Ahead a,
    void Function(List<Skip>) soon,
  ) async {
    final done = Completer<void>();
    done.future.ignore();
    _ahead[e.id] = (a, done);
    final key = 'stream:${e.id}', name = 'streams/${fileName(e.id)}.mp3';
    try {
      final show =
          this.show(e.show) ??
          Show(id: e.show, source: ShowSource.feed, title: '');
      // The player goes first.
      await a.reach(1 << 20);
      final begun = Completer<Uint8List?>();
      Future<Uint32List?>? other;
      if (settings.secondCopy) {
        other = checker
            .secondCopy(
              e.url,
              a.total,
              cancel: a.cancel,
              onBegun: begun.complete,
            )
            .whenComplete(() {
              if (!begun.isCompleted) begun.complete(null);
            });
        other.ignore();
      } else {
        begun.complete(null);
      }
      await a.reach(AdChecker.beginning);
      // Ads that are known already do not wait for the other copy.
      soon(await checker.glimpse(show, e, a.path, null));
      final first = await begun.future;
      if (a.cancel.isCancelled) throw const Cancelled();
      if (first != null) soon(await checker.glimpse(show, e, a.path, first));
      await a.whole;
      await a.moveTo((await files.path(name))!);
      final info = await _check(e, name, a.cancel, other: other, quiet: true);
      if (a.cancel.isCancelled) throw const Cancelled();
      a.kept = true;
      downloads.replace(
        key,
        Kept([name, 'episodes/${fileName(e.id)}.cues'], a.total, info: info),
      );
      sweep();
      done.complete();
    } catch (error) {
      done.completeError(error);
      rethrow;
    } finally {
      _ahead.remove(e.id);
    }
  }

  /// What the player has fetched, or is about to have, is not fetched twice.
  Future<Kept?> _fromPlayer(
    Episode e,
    void Function(double) onProgress,
    Cancel cancel,
  ) async {
    if (_ahead[e.id] case (final a, final done)) {
      final clock = Timer.periodic(const Duration(milliseconds: 300), (_) {
        onProgress(a.part);
        if (a.isWhole && steps[e.id] == null) {
          steps[e.id] = 'Checking for ads';
          _redraw();
        }
      });
      try {
        await Future.any([done.future, cancel.asked]);
      } catch (_) {
        // The player went on to something else.
      } finally {
        clock.cancel();
        steps.remove(e.id);
      }
      if (cancel.isCancelled) throw const Cancelled();
    }
    return downloads['stream:${e.id}'];
  }

  /// Files that are only left from listening go once their episode was heard to
  /// the end, and all but the last few.
  void sweep() {
    final left = [
      for (final k in downloads.keys)
        if (k.startsWith('stream:')) k.substring(7),
    ];
    for (final (i, id) in left.reversed.indexed) {
      if (isDownloaded(id)) {
        downloads.forgetKept('stream:$id');
        continue;
      }
      final s = state(id);
      if (id != nowPlaying && (i >= 3 || s.played || s.archived)) {
        unawaited(downloads.remove('stream:$id'));
      }
    }
  }

  /// Speed, trimming and boost for a show, its own or everyone's.
  ({double speed, Trim trim, bool boost}) effects(String show) {
    final p = prefs(show);
    return p.ownEffects
        ? (speed: p.speed, trim: p.trim, boost: p.boost)
        : (
            speed: settings.usualSpeed(podcast: true),
            trim: settings.trim,
            boost: settings.boost,
          );
  }

  /// [inFile] is whether trimming and boost have to be done to the file, for
  /// players that cannot do it as they go.
  Future<EpisodeAudio> audio(Episode e, {bool inFile = true}) async {
    final kept = copyOf(e.id);
    if (kept == null) return EpisodeAudio(await _address(e));
    final info = kept.info ?? const {};
    var name = kept.files.first;
    var cuts = const <(double, double)>[];
    final fx = effects(e.show);
    if (inFile && (fx.trim != Trim.off || fx.boost) && name.endsWith('.mp3')) {
      final wish = '${fx.trim.index}${fx.boost ? '+' : ''}';
      var made = info['fx'] as Json?;
      if (made?['is'] != wish) {
        made = await _shape(e, kept, fx.trim, fx.boost, wish);
      }
      if (made?['file'] case final String file) {
        name = file;
        cuts = [
          for (final c in made!['cuts'] as List)
            (((c as List)[0] as num).toDouble(), (c[1] as num).toDouble()),
        ];
      }
    }
    return EpisodeAudio(
      await files.url(name),
      chapters: [
        for (final c in info['chapters'] as List? ?? const [])
          Chapter.fromJson(c as List),
      ],
      skips: report(e.id)?.skips ?? const [],
      cuts: cuts,
    );
  }

  /// Files longer than this stay as they are: all of it has to fit in memory,
  /// twice.
  static const _mostBytes = 260 * 1000 * 1000;

  Future<Json> _shape(
    Episode e,
    Kept kept,
    Trim trim,
    bool boost,
    String wish,
  ) async {
    final file = 'episodes/${fileName(e.id)}.fx.mp3';
    final Json made;
    final bytes = kept.size > _mostBytes
        ? null
        : await files.read(kept.files.first);
    final out = bytes == null
        ? null
        : await compute(_applyEffects, (bytes, trim, boost));
    if (out == null) {
      made = {'is': wish};
    } else {
      await files.put(file, out.bytes);
      made = {
        'is': wish,
        'file': file,
        'cuts': [
          for (final (from, to) in out.cuts) [from, to],
        ],
      };
    }
    downloads.replace(
      isDownloaded(e.id) ? 'episode:${e.id}' : 'stream:${e.id}',
      Kept(
        [...kept.files.where((f) => f != file), if (out != null) file],
        kept.size,
        info: {...?kept.info, 'fx': made},
      ),
    );
    return made;
  }

  static Trimmed? _applyEffects((Uint8List, Trim, bool) x) =>
      applyEffects(x.$1, x.$2, x.$3);

  /// The publisher's chapters, for an episode that is streamed.
  Future<List<Chapter>> chapters(Episode e, double duration) async {
    final f = await full(e);
    final own = await checker.chapters(f.copyWith(duration: duration));
    if (own.isNotEmpty) return own;
    return chaptersOf(notesChapters(plain(f.notes)), duration);
  }

  /// What there is to pass over in an episode that is streamed.
  Future<AdReport?> listen(Episode e, double length) async {
    if (!settings.findsSponsors) return null;
    final known = streamed[e.id];
    // Another copy may have come this time, with other ads.
    if (known != null && (known.length - length).abs() < 1) return known;
    final show = this.show(e.show);
    final r = await checker.listen(
      show ?? Show(id: e.show, source: ShowSource.feed, title: ''),
      await full(e),
      length,
    );
    if (r != null) streamed[e.id] = r;
    return r;
  }

  AdReport? report(String episode) {
    final r = copyOf(episode)?.info?['report'] as Json?;
    return r == null ? null : AdReport.fromJson(r);
  }

  Future<List<Cue>> transcript(Episode e) async {
    final kept = await files.read('episodes/${fileName(e.id)}.cues');
    if (kept != null) {
      return [
        for (final c in jsonDecode(utf8.decode(kept)) as List)
          Cue(
            ((c as List)[0] as num).toDouble(),
            (c[1] as num).toDouble(),
            c[2] as String,
            speaker: c[3] as String,
          ),
      ];
    }
    return checker.transcript(await full(e));
  }

  Future<bool> download(Episode e) {
    _remember(e);
    _changed();
    return downloads
        .add('episode:${e.id}', (onProgress, cancel) async {
          final had = await _fromPlayer(e, onProgress, cancel);
          if (had != null) return had;
          final url = Uri.parse(await _address(e));
          final name = 'episodes/${fileName(e.id)}.${_extension(e, url)}';
          final size = await files.fetch(
            name,
            client,
            url,
            agentHeader,
            onProgress: (got, total) {
              final all = total > 0 ? total : e.size;
              onProgress(all > 0 ? (got / all).clamp(0, 1) : 0);
            },
            cancel: cancel,
          );
          try {
            final info = await _check(e, name, cancel);
            return Kept(
              [name, 'episodes/${fileName(e.id)}.cues'],
              size,
              info: info,
            );
          } on Cancelled {
            await files.remove(name);
            rethrow;
          } finally {
            steps.remove(e.id);
          }
        })
        .whenComplete(() {
          if (isDownloaded(e.id)) downloads.forgetKept('stream:${e.id}');
          _changed();
        });
  }

  /// Its file is here, though nobody has looked into it yet.
  Future<bool> isFetched(Episode e) => files.has(
    'episodes/${fileName(e.id)}.${_extension(e, Uri.parse(e.url))}',
  );

  static String _extension(Episode e, Uri url) {
    final m = RegExp(r'\.(mp3|m4a|m4b|aac|ogg|opus|wav|mp4|m4v|mov)$')
        .firstMatch(url.path.toLowerCase());
    if (m != null) return m[1]!;
    if (e.isVideo) return 'mp4';
    return e.mime.contains('mp4') || e.mime.contains('m4a') ? 'm4a' : 'mp3';
  }

  /// What the player should know of a downloaded file.
  Future<Json> _check(
    Episode e,
    String name,
    Cancel? cancel, {
    Future<Uint32List?>? other,
    bool quiet = false,
  }) async {
    final f = await full(e);
    final result = await checker.check(
      show(e.show) ?? Show(id: e.show, source: ShowSource.feed, title: ''),
      f,
      name,
      AdWishes(
        ads: settings.findsAds,
        sponsors: settings.findsSponsors,
        // A server at home has one copy only.
        secondCopy: settings.secondCopy && f.url.startsWith('http'),
      ),
      cancel: cancel,
      other: other,
      onStep: quiet
          ? null
          : (s) {
              steps[e.id] = s;
              _redraw();
            },
    );
    if (result.cues.isNotEmpty) {
      await files.put(
        'episodes/${fileName(e.id)}.cues',
        utf8.encode(
          jsonEncode([
            for (final c in result.cues) [c.from, c.to, c.text, c.speaker],
          ]),
        ),
      );
    }
    var chapters = result.chapters;
    // Publishers time theirs without the ads; only sure when there are none.
    if (chapters.isEmpty && result.report.skips.every((s) => s.kind != 'ad')) {
      chapters = await checker.chapters(f);
      if (chapters.isEmpty) {
        chapters = chaptersOf(
          notesChapters(plain(f.notes)),
          result.report.length,
        );
      }
    }
    return {
      if (settings.findsAds || settings.findsSponsors)
        'report': result.report.toJson(),
      'chapters': [for (final c in chapters) c.toJson()],
    };
  }

  /// Looks for ads again, with today's settings.
  Future<void> checkAgain(Episode e) async {
    final key = 'episode:${e.id}', kept = downloads[key];
    if (kept == null) return;
    try {
      final info = await _check(e, kept.files.first, null);
      downloads.replace(
        key,
        Kept(kept.files, kept.size, info: {...info, 'fx': ?kept.info?['fx']}),
      );
    } finally {
      steps.remove(e.id);
      _changed();
    }
  }

  Future<void> removeDownload(Episode e) => downloads.remove('episode:${e.id}');

  /// Fetches what the settings say to have offline.
  Future<void> keepOffline() async {
    for (final e in upNext.take(settings.keepUpNext).toList()) {
      await _downloadIfFree(e);
    }
  }

  Future<void> _downloadIfFree(Episode e) async {
    final key = 'episode:${e.id}';
    if (downloads.has(key) || downloads.problem(key) != null) return;
    if (settings.wifiOnly && await isMetered()) return;
    unawaited(download(e));
  }
}
