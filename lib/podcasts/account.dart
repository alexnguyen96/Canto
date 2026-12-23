part of 'podcasts.dart';

/// Pocket Casts, kept the same on both sides. It goes as in its own apps:
/// everything is fetched once, and after that both only tell what changed.
extension PocketAccount on Podcasts {
  void _connect(Session? session) => pocketCasts = PocketCasts(
    client,
    session,
    device: settings.device(newId),
    onSession: (s) => secrets.write('pocketcasts', jsonEncode(s)),
  );

  Future<void> signIn(String email, String password) async =>
      _begin(await PocketCasts.signIn(client, email, password), email.trim());

  Future<void> register(String email, String password) async =>
      _begin(await PocketCasts.register(client, email, password), email.trim());

  Future<void> signInWith((Session, String) paired) =>
      _begin(paired.$1, paired.$2);

  Future<void> _begin(Session session, String email) async {
    await secrets.write('pocketcasts', jsonEncode(session));
    _connect(session);
    account = email;
    _since = _lineStamp = _historyStamp = _statsTold = 0;
    // Shows followed here so far go along.
    for (final s in _shows.where((s) => s.source == ShowSource.feed).toList()) {
      final theirs = await _onPocketCasts(s);
      if (theirs == null) continue;
      final had = prefs(s.id);
      unfollow(s);
      if (!follows(theirs.id)) _add(theirs);
      _prefs[theirs.id] = had;
    }
    _changed();
    unawaited(refresh());
  }

  /// Signs out. The shows stay followed, through Pocket Casts' open pages.
  Future<void> signOut() async {
    try {
      await syncSoon(now: true);
    } finally {
      await secrets.write('pocketcasts', null);
      _connect(null);
      account = null;
      membership = const Membership();
      _lineChanges = [];
      _historyChanges = [];
      _since = _lineStamp = _historyStamp = _statsTold = 0;
      _changed();
    }
  }

  /// The same show as Pocket Casts knows it.
  Future<Show?> _onPocketCasts(Show s) async {
    try {
      return await pocketCasts.byFeed(s.feed!);
    } on Exception {
      return null;
    }
  }

  /// States that Pocket Casts has not heard, with their episodes.
  Iterable<(Episode, EpisodeState)> get _untold sync* {
    for (final e in _states.entries) {
      if (e.value.dirty.isEmpty) continue;
      final known = _known[e.key];
      if (known != null && _theirs(known)) yield (known, e.value);
    }
  }

  bool get _hasNews =>
      pocketCasts.isSignedIn &&
      (_newFollows.isNotEmpty ||
          _lineChanges.isNotEmpty ||
          _historyChanges.isNotEmpty ||
          _untold.isNotEmpty ||
          _playlists.any((p) => p.dirty > 0));

  /// Syncs, and returns each show's newest episode.
  Future<Map<String, String>> _syncAll() async {
    try {
      membership = await pocketCasts.membership();
    } on ServerException catch (e) {
      if (e.isOffline || e.isSignedOut) rethrow;
    }
    if (_since == 0) await _syncFirst();
    await sync();
    final (followed, _) = await pocketCasts.shows();
    return {for (final f in followed) f.show.id: f.latest};
  }

  /// Fetches everything there is, before the first exchange of changes.
  Future<void> _syncFirst() async {
    step = 'Getting your shows';
    _touched();
    final at = await pocketCasts.lastSyncAt();
    final (followed, folders) = await pocketCasts.shows();
    final playlists = await pocketCasts.playlists();
    final marks = await pocketCasts.bookmarks().catchError(
      (Object _) => const <Bookmark>[],
      test: (e) => e is ServerException && !e.isOffline && !e.isSignedOut,
    );
    // What only this device has goes there with the first exchange.
    final there = {for (final f in followed) f.show.id};
    final now = _ms();
    for (final s in _shows) {
      if (s.source == ShowSource.pocketcasts && !there.contains(s.id)) {
        _newFollows[s.id] = now;
      }
    }
    _setShows([
      ..._shows,
      for (final f in followed)
        if (!follows(f.show.id)) f.show,
    ]);
    for (final f in followed) {
      _prefs[f.show.id] = _merged(prefs(f.show.id), f.prefs);
    }
    if (membership.paid) {
      _folders = [
        ...folders,
        for (final f in _folders)
          if (!folders.any((x) => x.id == f.id)) f.copyWith(dirty: now),
      ];
    }
    final known = {for (final p in playlists) p.id};
    _playlists = [
      for (final p in playlists)
        if (!p.gone) p,
      for (final p in _playlists)
        if (!known.contains(p.id)) p.copyWith(dirty: now),
    ];
    final marked = {for (final b in marks) b.id};
    _bookmarks = [
      ...marks,
      for (final b in _bookmarks)
        if (!marked.contains(b.id)) b.copyWith(dirty: now),
    ];
    _changed();

    // Where the account is in every show.
    final queue = [...there];
    var done = 0;
    await Future.wait([
      for (var i = 0; i < 6; i++)
        Future(() async {
          while (queue.isNotEmpty) {
            final id = queue.removeLast();
            (await pocketCasts.states(id)).forEach(_hear);
            step = 'Getting where you are, ${++done} of ${there.length}';
            _redraw();
          }
        }),
    ]);
    step = null;
    // An account that never synced starts from now.
    _since = at > 0 ? at : 1;
    _changed();
  }

  ShowPrefs _merged(ShowPrefs mine, Map<Pref, Object> theirs) {
    var p = mine;
    theirs.forEach((k, v) {
      if (!mine.dirty.containsKey(k)) p = p.put(k, v);
    });
    return p;
  }

  /// Takes over what the server says of an episode, but for what was changed
  /// here since, and for what is playing.
  void _hear(EpisodeNews n) {
    final mine = state(n.id);
    bool free(String part) => !mine.dirty.containsKey(part);
    final busy = nowPlaying == n.id;
    var s = mine;
    if (n.status case final status? when free('status') && status > 0) {
      s = s.copyWith(
        played: status == 3 && !busy,
        seconds: status == 2 || busy ? s.seconds : 0,
      );
    }
    if (n.seconds case final at? when free('place') && !s.played) {
      if (!busy) {
        s = s.copyWith(seconds: at.toDouble());
      } else if ((at - s.seconds).abs() > 2 && at > 0) {
        onMoved?.call(n.id, at.toDouble());
      }
    }
    if (n.starred case final on? when free('star')) s = s.copyWith(starred: on);
    if (n.archived case final on? when free('archive') && !busy) {
      s = s.copyWith(archived: on);
      if (on && !mine.archived) {
        unawaited(downloads.remove('episode:${n.id}'));
      }
    }
    if (n.without case final w? when free('chapters')) {
      s = s.copyWith(without: w);
    }
    final blank =
        !s.played &&
        !s.starred &&
        !s.archived &&
        s.seconds == 0 &&
        s.without.isEmpty &&
        !_states.containsKey(n.id);
    if (!blank) _setState(n.id, s);
  }

  Future<void> sync() => _syncing ??= _exchange().whenComplete(() {
    _syncing = null;
    _syncedAt = DateTime.now();
  });

  Future<void> _exchange() async {
    const most = 2000;
    while (true) {
      final cut = _ms();
      final theirs = _untold.toList();
      final batch = theirs.take(most).toList();
      final paid = membership.paid;
      final sendStats = stats.changes != _statsTold;
      final toldStats = stats.changes;
      final news = await pocketCasts.sync(_since, [
        for (final id in {
          ..._newFollows.keys,
          for (final e in _prefs.entries)
            if (e.value.dirty.isNotEmpty &&
                show(e.key)?.source == ShowSource.pocketcasts)
              e.key,
        })
          PocketCasts.showRecord(id, prefs(id), follows: follows(id)),
        for (final (e, s) in batch)
          PocketCasts.episodeRecord(e.id, e.show, s, e.duration.round()),
        for (final p in _playlists)
          if (p.dirty > 0) PocketCasts.playlistRecord(p),
        if (paid)
          for (final f in _folders)
            if (f.dirty > 0) PocketCasts.folderRecord(f),
        if (paid)
          for (final b in _bookmarks)
            if (b.dirty > 0) PocketCasts.bookmarkRecord(b),
        if (sendStats) pocketCasts.totalsRecord(stats.totals),
      ], country: settings.region);

      // Told. What changed meanwhile keeps its mark.
      _newFollows.removeWhere((_, at) => at <= cut);
      for (final e in _prefs.entries.toList()) {
        if (e.value.dirty.isNotEmpty) _prefs[e.key] = e.value.told(cut);
      }
      for (final (e, _) in batch) {
        final s = state(e.id);
        _setState(
          e.id,
          s.copyWith(
            dirty: {
              for (final d in s.dirty.entries)
                if (d.value > cut) d.key: d.value,
            },
          ),
        );
      }
      _playlists = [
        for (final p in _playlists)
          if (p.dirty > cut) p else if (!p.gone) p.copyWith(dirty: 0),
      ];
      if (paid) {
        _folders = [
          for (final f in _folders)
            if (f.dirty > cut) f else if (!f.gone) f.copyWith(dirty: 0),
        ];
        _bookmarks = [
          for (final b in _bookmarks)
            if (b.dirty > cut) b else if (!b.gone) b.copyWith(dirty: 0),
        ];
      }
      if (sendStats) _statsTold = toldStats;
      await _take(news);
      if (news.at > 0) _since = news.at;
      if (theirs.length <= most) break;
    }
    await _exchangeFiles();
    await _exchangeLine();
    await _exchangeHistory();
    await _exchangeSettings();
    _changed();
  }

  /// Takes over what changed elsewhere.
  Future<void> _take(News news) async {
    final fetch = <String>[];
    for (final (id, follow, prefs) in news.shows) {
      if (_newFollows.containsKey(id)) continue;
      if (follow) {
        if (!follows(id)) fetch.add(id);
        _prefs[id] = _merged(this.prefs(id), prefs);
      } else if (_followed.containsKey(id)) {
        _others[id] = _followed[id]!;
        _setShows([
          for (final s in _shows)
            if (s.id != id) s,
        ]);
        _prefs.remove(id);
        unawaited(storage.delete('show-${fileName(id)}'));
      }
    }
    for (final id in fetch) {
      try {
        final s = Show(id: id, source: ShowSource.pocketcasts, title: '');
        final page = await _fetch(s, null);
        _setShows([..._shows, page.show]);
        unawaited(storage.write('show-${fileName(id)}', jsonEncode(page)));
      } on ServerException catch (e) {
        if (e.isOffline) rethrow;
        debugPrint('Pocket Casts: $id: $e');
      }
    }
    news.episodes.forEach(_hear);
    if (news.folders.isNotEmpty) {
      final by = {for (final f in news.folders) f.id: f};
      _folders = [
        for (final f in _folders)
          if (f.dirty > 0 || !by.containsKey(f.id)) f,
      ];
      for (final f in by.values) {
        if (!f.gone && _folders.every((x) => x.id != f.id)) _folders.add(f);
      }
    }
    for (final p in news.playlists) {
      final at = _playlists.indexWhere((x) => x.id == p.id);
      if (at < 0) {
        if (!p.gone) _playlists.add(p);
      } else if (_playlists[at].dirty == 0) {
        final keep = _playlists[at].download;
        p.gone
            ? _playlists.removeAt(at)
            : _playlists[at] = p.copyWith(download: keep);
      }
    }
    for (final b in news.bookmarks) {
      final at = _bookmarks.indexWhere((x) => x.id == b.id);
      if (at < 0) {
        if (!b.gone) _bookmarks.add(b);
      } else if (_bookmarks[at].dirty == 0) {
        b.gone ? _bookmarks.removeAt(at) : _bookmarks[at] = b;
      }
    }
  }

  void _meetNamed(Named n) {
    _known.putIfAbsent(n.id, () => n.episode);
    if (show(n.show) != null) return;
    _others[n.show] = n.show == PocketCasts.filesShow
        ? Podcasts.filesShow
        : Show(
            id: n.show,
            source: ShowSource.pocketcasts,
            title: '',
            art: PocketCasts.art(n.show),
          );
    if (n.show != PocketCasts.filesShow) unawaited(_getName(n.show));
  }

  /// Up Next gives no titles of shows that are not followed.
  Future<void> _getName(String id) async {
    try {
      final got = await pocketCasts.full(id);
      if (got == null || !_others.containsKey(id)) return;
      _others[id] = got.$1;
      for (final e in got.$2) {
        if (_known.containsKey(e.id)) _known[e.id] = e;
      }
      _changed();
    } on Exception {
      // It stays without a name until the next time.
    }
  }

  Future<void> _exchangeLine() async {
    final sent = [..._lineChanges], first = _lineStamp == 0;
    final got = await pocketCasts.upNext(_lineStamp, [
      // The first time, what is there is joined to what is here.
      if (!first)
        for (final c in sent)
          (
            LineChange.values.byName(c['do'] as String),
            c['at'] as int,
            [for (final e in c['e'] as List) Episode.fromJson(e as Json)],
          ),
    ]);
    _lineChanges = [
      for (final c in _lineChanges)
        if (!sent.contains(c)) c,
    ];
    if (got == null) return;
    final (stamp, list) = got;
    if (stamp == _lineStamp && sent.isEmpty) return;
    _lineStamp = stamp;
    // Changed again while the server thought about it: the next time.
    if (_lineChanges.isNotEmpty) return;
    list.forEach(_meetNamed);
    final line = [for (final n in list) n.id], there = line.toSet();
    if (first) {
      final more = [
        for (final e in upNext)
          if (!there.contains(e.id)) e.id,
      ];
      _upNext = [...line, ...more];
      if (more.isNotEmpty) _tellLine(LineChange.all, upNext);
      return;
    }
    // Episodes that Pocket Casts cannot know stay behind their neighbours.
    for (final (i, id) in _upNext.indexed) {
      final e = _known[id];
      if (e == null || _theirs(e) || there.contains(id)) continue;
      final before = i == 0 ? -1 : line.indexOf(_upNext[i - 1]);
      line.insert(
        i == 0
            ? 0
            : before < 0
            ? line.length
            : before + 1,
        id,
      );
    }
    _upNext = line;
  }

  Future<void> _exchangeHistory() async {
    final sent = [..._historyChanges];
    final got = await pocketCasts.history(_historyStamp, sent);
    _historyChanges = [
      for (final c in _historyChanges)
        if (!sent.contains(c)) c,
    ];
    if (got == null) return;
    final (stamp, cleared, changes) = got;
    _historyStamp = stamp;
    if (cleared > 0) {
      for (final e in _states.entries.toList()) {
        final at = e.value.heardAt?.millisecondsSinceEpoch;
        if (at != null && at < cleared && e.key != nowPlaying) {
          _setState(e.key, e.value.unheard());
        }
      }
    }
    for (final (n, at, added) in changes) {
      if (n.id.isEmpty) continue;
      final s = state(n.id), mine = s.heardAt?.millisecondsSinceEpoch ?? 0;
      if (added && at > mine && at > cleared) {
        _meetNamed(n);
        _setState(
          n.id,
          s.copyWith(heardAt: DateTime.fromMillisecondsSinceEpoch(at)),
        );
      } else if (!added && at >= mine && mine > 0) {
        _setState(n.id, s.unheard());
      }
    }
  }

  Future<void> _exchangeSettings() async {
    final mine = settings.untold;
    int? changed(String what, int v) => mine.contains(what) ? v : null;
    final got = await pocketCasts.settings(
      back: changed('back', settings.back),
      forward: changed('forward', settings.forward),
      order: changed('order', settings.showOrder.index),
    );
    settings
      ..untold = [
        for (final x in settings.untold)
          if (!mine.contains(x)) x,
      ]
      ..heard(
        back: mine.contains('back') ? null : got.back,
        forward: mine.contains('forward') ? null : got.forward,
        order: mine.contains('order') || got.order == null
            ? null
            : pick(ShowOrder.values, got.order!, settings.showOrder),
      );
  }

  // Files

  /// Tells where the user is in their own files.
  Future<void> _exchangeFiles() async {
    for (final e in _states.entries.toList()) {
      if (e.value.dirty.isEmpty ||
          _known[e.key]?.show != PocketCasts.filesShow) {
        continue;
      }
      final s = e.value;
      await pocketCasts.saveFile(
        e.key,
        s.seconds,
        s.played
            ? 3
            : s.seconds > 0
            ? 2
            : 1,
      );
      if (state(e.key) == s) _setState(e.key, s.copyWith(dirty: const {}));
    }
  }

  /// The user's own files on Pocket Casts, and the room they take.
  Future<(List<Episode>, int used, int total)> pocketFiles() async {
    final (list, used, total) = await pocketCasts.files();
    _others[PocketCasts.filesShow] = Podcasts.filesShow;
    for (final f in list) {
      _known[f.episode.id] = f.episode;
      _hear(EpisodeNews(f.episode.id, seconds: f.seconds, status: f.status));
    }
    _changed();
    return ([for (final f in list) f.episode], used, total);
  }
}
