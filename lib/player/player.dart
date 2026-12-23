import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../core/text.dart';
import '../data/downloads.dart';
import '../data/files.dart';
import '../data/library.dart';
import '../data/settings.dart';
import '../podcasts/ads/sponsor.dart' show Cue;
import '../podcasts/choices.dart';
import '../podcasts/effects.dart' show Timeline;
import '../podcasts/models.dart';
import '../podcasts/podcasts.dart';
import '../servers/api.dart';
import '../servers/bookorbit.dart';
import '../servers/server.dart';
import 'engine.dart';
import 'signed_audio.dart';

/// What is playing: a book, or an episode of a show.
sealed class Playing {
  const Playing();
  String get id;
  String get title;
  String get author;
}

class PlayingBook extends Playing {
  const PlayingBook(this.book);
  final Book book;
  @override
  String get id => book.id;
  @override
  String get title => book.title;
  @override
  String get author => book.author;
}

class PlayingEpisode extends Playing {
  const PlayingEpisode(this.show, this.episode);
  final Show? show;
  final Episode episode;
  @override
  String get id => episode.id;
  @override
  String get title => episode.title;
  @override
  String get author => show?.title ?? '';
}

/// When to stop by itself: after some minutes, or at the end of so many
/// episodes or chapters.
class SleepTimer {
  const SleepTimer.minutes(this.minutes) : episodes = 0, chapters = 0;
  const SleepTimer.episodes(this.episodes) : minutes = 0, chapters = 0;
  const SleepTimer.chapters(this.chapters) : minutes = 0, episodes = 0;
  final int minutes;
  final int episodes;
  final int chapters;

  String get label => switch (this) {
    SleepTimer(:final minutes) when minutes > 0 => '$minutes min',
    SleepTimer(:final episodes) when episodes > 0 =>
      episodes == 1 ? 'End of Episode' : 'After $episodes Episodes',
    _ => chapters == 1 ? 'End of Chapter' : 'After $chapters Chapters',
  };
}

class Player extends ChangeNotifier {
  Player({
    required this.engine,
    required this.library,
    required this.podcasts,
    required this.settings,
    required this.files,
    required this.downloads,
    SignedAudio? signed,
  }) : _signed = signed ?? SignedAudio(library.client) {
    engine.changes.listen((_) => _engineChanged());
    engine.failures.listen((m) {
      problem = m;
      notifyListeners();
    });
    settings.addListener(_settingsChanged);
    position.addListener(_show);
    podcasts
      ..addListener(_settingsChanged)
      ..onMoved = _moved;
  }

  final AudioEngine engine;
  final Library library;
  final Podcasts podcasts;
  final Settings settings;
  final LocalFiles files;
  final Downloads downloads;
  final SignedAudio _signed;

  Playing? now;
  Recording? recording;

  /// Ads and sponsor reads, and the chapters that are left out.
  List<Skip> get skips => [..._ads, ..._left];
  List<Skip> _ads = const [], _left = const [];

  /// What a file trimmed of silence plays, against the whole episode.
  Timeline _line = Timeline(const []);

  /// The list the episode was started from, see Podcasts.listOf.
  String? _source;
  List<Cue> cues = const [];
  String? problem;
  bool _opening = false;

  /// Seconds into the whole, for what moves with the clock.
  final position = ValueNotifier<double>(0);

  /// The same for the screen. An e-ink one is not drawn again every second.
  final shown = ValueNotifier<double>(0);
  void _show() {
    final at = position.value, was = shown.value;
    if (!settings.paper || !playing || at < was || at >= was + 10) {
      shown.value = at;
    }
  }

  /// The ad or sponsor read just passed over, for a moment.
  final skipped = ValueNotifier<Skip?>(null);

  Listening? _listening;
  Timer? _ticker;
  double _listened = 0;
  double _spent = 0;
  DateTime? _tickedAt;
  DateTime _reportedAt = DateTime.now();

  /// Skips the user went back into, to hear them after all.
  final _wanted = <Skip>{};

  /// Counts what is opened, so that a slow answer for the last one is dropped.
  int _turn = 0;

  bool get isOpen => now != null;
  bool get playing => engine.playing && !engine.ended;
  bool get loading => _opening || engine.loading;
  double get duration {
    final r = recording, real = engine.duration;
    if (r == null) return 0;
    // A streamed episode comes with other ads than its feed counted.
    final streamed =
        isPodcast && !_opening && downloads['episode:${now!.id}'] == null;
    if (real != null && real > 0 && (streamed || r.duration <= 0)) {
      return real + _line.gone;
    }
    return r.duration;
  }

  bool get isPodcast => now is PlayingEpisode;
  List<Chapter> get chapters => recording?.chapters ?? const [];

  int get chapterIndex {
    final at = position.value + .05;
    return chapters.lastIndexWhere((c) => c.start <= at);
  }

  Chapter? get chapter {
    final i = chapterIndex;
    return i < 0 ? null : chapters[i];
  }

  /// The stretch that the scrubber covers.
  (double, double) get stretch {
    final c = settings.whole ? null : chapter;
    return c == null || c.length <= 0 ? (0, duration) : (c.start, c.end);
  }

  double get speed => switch (now) {
    PlayingBook(:final book) => settings.bookSpeed(book.id),
    PlayingEpisode(:final episode) => podcasts.effects(episode.show).speed,
    null => 1,
  };

  bool get isVideo =>
      now is PlayingEpisode && (now! as PlayingEpisode).episode.isVideo;

  CoverSource? get cover => switch (now) {
    PlayingBook(:final book) => library.cover(book, large: true),
    PlayingEpisode(:final show, :final episode) => podcasts.art(show, episode),
    null => null,
  };

  // Opening

  bool isNow(String id) => now?.id == id;

  Future<void> playBook(Book b, {double? at}) async {
    if (isNow(b.id) && recording != null) {
      if (at != null) await seek(at);
      return play();
    }
    await _open(PlayingBook(b), () async {
      final kept = downloads['audio:${b.id}'];
      Place? place = library.place(b.id);
      Listening? session;
      Object? failure;
      try {
        session = await library.serverOf(b)?.listen(b);
      } catch (e) {
        failure = e;
      }
      if (session == null && kept == null) {
        throw failure ??
            const ServerException('Sign in to its server to listen.');
      }
      final theirs = session?.place;
      if (theirs != null &&
          theirs.seconds > 0 &&
          !library.owes(b) &&
          (place == null ||
              place.seconds <= 0 ||
              theirs.updated.isAfter(place.updated))) {
        place = (place ?? theirs).copyWith(
          seconds: theirs.seconds,
          updated: theirs.updated,
        );
      }
      final r = session?.recording ?? Recording.fromJson(kept!.info!);
      final List<String> urls;
      if (kept != null) {
        urls = [for (final f in kept.files) await files.url(f)];
      } else if (library.serverOf(b) case final BookOrbit server) {
        urls = await _signed.open([
          for (final t in r.tracks) (url: t.url, mime: t.mime),
        ], server.api.freshHeaders);
      } else {
        urls = [for (final t in r.tracks) t.url];
      }
      var start = at ?? place?.seconds ?? 0;
      // A finished book begins again.
      if (at == null && r.duration > 0 && start > r.duration - 5) start = 0;
      return (r, urls, start, session, const <Skip>[]);
    });
  }

  /// [from] names the list to go on with after Up Next.
  Future<void> playEpisode(Episode e, {double? at, String? from}) async {
    _source = from ?? _source;
    if (isNow(e.id) && recording != null) {
      if (at != null) await seek(at);
      return play();
    }
    final show = podcasts.show(e.show);
    await _open(PlayingEpisode(show, e), () async {
      podcasts.queue(e, 'now');
      final audio = await podcasts.audio(e, inFile: !engine.shapes);
      _line = Timeline(audio.cuts);
      final length = podcasts.report(e.id)?.length ?? e.duration;
      final r = Recording(
        tracks: [Track(url: audio.url, duration: length)],
        chapters: audio.chapters,
        duration: length,
      );
      var start = at ?? podcasts.state(e.id).seconds;
      if (at == null && length > 0 && start > length - 5) start = 0;
      final first = podcasts.prefs(e.show).first.toDouble();
      if (at == null && start < first && (length <= 0 || first < length)) {
        podcasts.stats.saved('intro', first - start);
        start = first;
      }
      return (r, [audio.url], start, null, audio.skips);
    });
    if (!isNow(e.id) || recording == null) return;
    _leaveOut();
    podcasts.started(e);
    unawaited(_moreAbout(e, _turn));
  }

  /// Chapters and the transcript, which the audio does not wait for.
  Future<void> _moreAbout(Episode e, int turn) async {
    if (chapters.isEmpty && downloads['episode:${e.id}'] == null) {
      final c = await podcasts
          .chapters(e, duration)
          .catchError((Object _) => const <Chapter>[]);
      if (turn != _turn || recording == null) return;
      recording = Recording(
        tracks: recording!.tracks,
        chapters: c,
        duration: recording!.duration,
      );
      _leaveOut();
      notifyListeners();
    }
    final t = await podcasts
        .transcript(e)
        .catchError((Object _) => const <Cue>[]);
    if (turn != _turn) return;
    cues = t;
    notifyListeners();
  }

  Future<void> _open(
    Playing next,
    Future<(Recording, List<String>, double, Listening?, List<Skip>)> Function()
    find,
  ) async {
    await _leave();
    final turn = ++_turn;
    now = next;
    podcasts.nowPlaying = next is PlayingEpisode ? next.id : null;
    recording = null;
    _ads = _left = const [];
    _line = Timeline(const []);
    cues = const [];
    _wanted.clear();
    skipped.value = null;
    problem = null;
    _opening = true;
    position.value = 0;
    notifyListeners();
    try {
      final (r, urls, start, session, skipping) = await find();
      if (turn != _turn) return;
      recording = r;
      _ads = skipping;
      _listening = session;
      position.value = start;
      notifyListeners();
      final (track, seconds) = _trackAt(start);
      _speed = speed;
      await engine.setSpeed(speed);
      await engine.setVolume(_volume = settings.volume);
      await _setEffects();
      await engine.open(urls, index: track, seconds: seconds, video: isVideo);
      if (turn != _turn) return;
      _opening = false;
      await play();
    } on ServerException catch (e) {
      if (turn == _turn) problem = e.message;
    } catch (e) {
      debugPrint('Player: $e');
      if (turn == _turn) problem = 'This audio cannot be played right now.';
    } finally {
      if (turn == _turn) {
        _opening = false;
        notifyListeners();
      }
    }
  }

  (int, double) _trackAt(double original) {
    final seconds = _line.toTrimmed(original);
    final tracks = recording?.tracks ?? const [];
    if (tracks.length < 2) return (0, seconds);
    final i = math.max(0, tracks.lastIndexWhere((t) => t.start <= seconds));
    return (i, seconds - tracks[i].start);
  }

  double get _enginePosition {
    final tracks = recording?.tracks ?? const [];
    final start = engine.index < tracks.length
        ? tracks[engine.index].start
        : 0.0;
    return _line.toOriginal(start + engine.position);
  }

  // Controls

  Future<void> play() async {
    if (recording == null) {
      // The last attempt failed; this is another.
      final again = now;
      if (again == null || _opening) return;
      now = null;
      return switch (again) {
        PlayingBook(:final book) => playBook(book),
        PlayingEpisode(:final episode) => playEpisode(episode),
      };
    }
    problem = null;
    if (engine.ended) await engine.seek(0, 0);
    if (!playing) {
      await _backUp();
      _sleepAgain();
    }
    await engine.play();
    _engineChanged();
  }

  DateTime? _pausedAt;

  /// After a long pause, a little of what came before helps to get back in.
  Future<void> _backUp() async {
    final since = _pausedAt;
    _pausedAt = null;
    if (since == null || !settings.rewinds) return;
    final away = DateTime.now().difference(since);
    final by = away.inHours >= 24
        ? 30
        : away.inMinutes >= 60
        ? 15
        : away.inMinutes >= 5
        ? 10
        : 0;
    if (by > 0) await seek(position.value - by, byHand: false);
  }

  Future<void> pause() async {
    await engine.pause();
    _pausedAt = DateTime.now();
    _engineChanged();
    await _report();
  }

  Future<void> toggle() => playing ? pause() : play();

  Future<void> seek(double seconds, {bool byHand = true}) async {
    if (recording == null) return;
    final to = seconds.clamp(0.0, math.max(0.0, duration - .5)).toDouble();
    if (byHand) {
      // Going into an ad by hand means wanting to hear it.
      for (final s in skips) {
        if (to >= s.from && to < s.to - 1) _wanted.add(s);
      }
    }
    position.value = to;
    _tickedAt = null;
    notifyListeners();
    final (track, at) = _trackAt(to);
    await engine.seek(track, at);
    if (byHand) unawaited(_report());
  }

  Future<void> skip(int seconds) {
    if (seconds > 0 && isPodcast) {
      podcasts.stats.saved('skipping', seconds.toDouble());
    }
    return seek(position.value + seconds);
  }

  /// The episode was moved on another device while it waits here.
  void _moved(String id, double seconds) {
    if (isNow(id) && !playing && !_opening && recording != null) {
      unawaited(seek(seconds, byHand: false));
    }
  }

  /// Chapters the user does not want are passed over like ads.
  void _leaveOut() {
    if (now case PlayingEpisode(:final episode)) {
      final without = podcasts.state(episode.id).without;
      _left = [
        for (final (i, c) in chapters.indexed)
          if (without.contains(i)) Skip(c.start, c.end, 'chapter', c.title),
      ];
    }
  }

  void wantChapter(int i, bool wanted) {
    if (now case PlayingEpisode(:final episode)) {
      final without = {...podcasts.state(episode.id).without};
      wanted ? without.remove(i) : without.add(i);
      podcasts.leaveOut(episode, without);
      _leaveOut();
      notifyListeners();
    }
  }

  bool wantsChapter(int i) => switch (now) {
    PlayingEpisode(:final episode) =>
      !podcasts.state(episode.id).without.contains(i),
    _ => true,
  };

  /// To the start of this chapter, or of the one before when it only began.
  Future<void> previousChapter() async {
    final i = chapterIndex;
    if (i < 0) return seek(0);
    final c = chapters[i];
    await seek(
      position.value - c.start > 3 || i == 0 ? c.start : chapters[i - 1].start,
    );
  }

  Future<void> nextChapter() async {
    for (var i = chapterIndex + 1; i < chapters.length; i++) {
      if (wantsChapter(i)) return seek(chapters[i].start + .01);
    }
  }

  void setSpeed(double v) {
    switch (now) {
      case PlayingBook(:final book):
        settings.setSpeed(book.id, v);
      case PlayingEpisode(:final episode):
        podcasts.prefs(episode.show).ownEffects
            ? podcasts.choose(episode.show, Pref.speed, v)
            : settings.setUsualSpeed(v, podcast: true);
      case null:
    }
  }

  /// Trimming and boost for the episode playing, for its show or for all.
  Future<void> setEffects({Trim? trim, bool? boost}) async {
    final e = now;
    if (e is! PlayingEpisode) return;
    final show = e.episode.show;
    if (podcasts.prefs(show).ownEffects) {
      if (trim != null) podcasts.choose(show, Pref.trim, trim.index);
      if (boost != null) podcasts.choose(show, Pref.boost, boost);
    } else {
      if (trim != null) settings.trim = trim;
      if (boost != null) settings.boost = boost;
    }
  }

  (Trim, bool)? _effects;

  /// Whether trimming and boost can do something for what is playing: on
  /// Android always, elsewhere they need the file.
  bool get canShape => switch (now) {
    PlayingEpisode(:final episode) =>
      engine.shapes ||
          (downloads['episode:${episode.id}']?.files.first.endsWith('.mp3') ??
              false),
    _ => false,
  };

  Future<void> _setEffects() async {
    final e = now;
    final fx = e is PlayingEpisode ? podcasts.effects(e.episode.show) : null;
    _effects = (fx?.trim ?? Trim.off, fx?.boost ?? false);
    await engine.setEffects(trim: _effects!.$1, boost: _effects!.$2);
  }

  double _speed = 1, _volume = 1;
  void _settingsChanged() {
    if (now != null && _speed != speed) {
      _speed = speed;
      unawaited(engine.setSpeed(speed));
    }
    if (_volume != settings.volume) {
      _volume = settings.volume;
      unawaited(engine.setVolume(settings.volume));
    }
    if (now case PlayingEpisode(:final episode)
        when recording != null && !_opening && _effects != null) {
      final fx = podcasts.effects(episode.show);
      if (_effects != (fx.trim, fx.boost)) {
        _effects = (fx.trim, fx.boost);
        engine.shapes ? unawaited(_setEffects()) : unawaited(_reopen(episode));
      }
    }
    notifyListeners();
  }

  /// Goes on in the same place with the file made anew.
  Future<void> _reopen(Episode e) async {
    if (!canShape) return;
    final turn = _turn, was = playing;
    final audio = await podcasts.audio(e);
    if (turn != _turn || recording == null) return;
    final at = position.value;
    _line = Timeline(audio.cuts);
    await engine.open([audio.url], seconds: _line.toTrimmed(at));
    if (was) await engine.play();
    _engineChanged();
  }

  /// Takes back the last skip.
  Future<void> hearSkipped() async {
    final s = skipped.value;
    if (s == null) return;
    skipped.value = null;
    await seek(s.from);
  }

  // Sleep timer

  SleepTimer? sleep;
  DateTime? sleepAt;
  int _sleepIn = 0;

  /// The last one that went off, to start it again when the user goes on.
  (SleepTimer, DateTime)? _slept;

  void setSleep(SleepTimer? t) {
    sleep = t;
    sleepAt = t == null || t.minutes == 0
        ? null
        : DateTime.now().add(Duration(minutes: t.minutes));
    _sleepIn = t == null ? 0 : t.episodes + t.chapters;
    _slept = null;
    _fade(1);
    notifyListeners();
  }

  void sleepLater(int minutes) {
    sleepAt = sleepAt?.add(Duration(minutes: minutes));
    _fade(1);
    notifyListeners();
  }

  Duration? get sleepLeft => sleepAt?.difference(DateTime.now());

  /// Episodes or chapters until it stops.
  int get sleepIn => _sleepIn;

  void _sleepAgain() {
    final s = _slept;
    _slept = null;
    if (s != null && DateTime.now().difference(s.$2).inMinutes < 5) {
      setSleep(s.$1);
    }
  }

  double _faded = 1;
  void _fade(double v) {
    if (_faded == v) return;
    _faded = v;
    unawaited(engine.setVolume(settings.volume * v));
  }

  Future<void> _fallAsleep() async {
    final t = sleep!;
    sleep = sleepAt = null;
    _sleepIn = 0;
    await pause();
    _slept = (t, DateTime.now());
    _fade(1);
    notifyListeners();
  }

  // The clock

  void _engineChanged() {
    if (playing) {
      _ticker ??= Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => tick(),
      );
    } else {
      _ticker?.cancel();
      _ticker = null;
      _tickedAt = null;
    }
    if (engine.ended && recording != null && !_opening) {
      unawaited(_finish());
    }
    notifyListeners();
  }

  @visibleForTesting
  void tick() {
    if (recording == null || _opening) return;
    final before = chapterIndex, was = position.value;
    if (!engine.loading) position.value = _enginePosition;
    final at = position.value;
    final t = DateTime.now();
    if (_tickedAt != null && !engine.loading) {
      final d = t.difference(_tickedAt!).inMilliseconds / 1000;
      // A gap means the device slept.
      if (d < 5) {
        _listened += d;
        _spent += d;
        if (now case PlayingEpisode(:final episode)) {
          podcasts.stats.listened(episode.show, d, d * speed, now: t);
          if (at > was && at - was < 60) {
            for (final (from, to) in _line.cuts) {
              if (from > was && from <= at) {
                podcasts.stats.saved('silence', to - from);
              }
            }
          }
        }
      }
    }
    _tickedAt = t;
    if (chapterIndex != before) notifyListeners();

    if (sleep case final timer? when timer.chapters > 0) {
      // Chapters end where they say; the last ends with the audio.
      final end = before < 0 ? 0.0 : chapters[before].end;
      if (end > 0 && was < end - .3 && at >= end - .3 && --_sleepIn <= 0) {
        unawaited(_fallAsleep());
        return;
      }
    }
    if (sleepAt case final stop?) {
      final left = stop.difference(t).inMilliseconds / 1000;
      if (left <= 0) {
        unawaited(_fallAsleep());
        return;
      }
      if (left < 12) _fade(left / 12);
    }
    for (final s in skips) {
      if (at >= s.from && at < s.to - .5 && !_wanted.contains(s)) {
        if (s.kind != 'slot' && s.kind != 'chapter') _announce(s);
        podcasts.stats.saved(
          s.kind == 'chapter' ? 'skipping' : 'ads',
          s.to - at,
        );
        if (duration > 0 && s.to >= duration - 1) {
          unawaited(_finish());
        } else {
          unawaited(seek(s.to, byHand: false));
        }
        return;
      }
    }
    if (now case PlayingEpisode(:final episode)) {
      final last = podcasts.prefs(episode.show).last;
      final end = duration - last;
      if (last > 0 && end > 60 && was < end && at >= end) {
        podcasts.stats.saved('intro', last.toDouble());
        unawaited(_finish());
        return;
      }
    }
    if (t.difference(_reportedAt).inSeconds >= 15) unawaited(_report());
  }

  Timer? _announcing;
  void _announce(Skip s) {
    skipped.value = s;
    _announcing?.cancel();
    _announcing = Timer(const Duration(seconds: 8), () => skipped.value = null);
  }

  /// Keeps the place here, and tells the server.
  Future<void> _report({bool last = false}) async {
    final r = recording, playing = now;
    if (r == null || playing == null) return;
    _reportedAt = DateTime.now();
    final at = position.value, heard = _listened;
    _listened = 0;
    switch (playing) {
      case PlayingEpisode(:final episode):
        podcasts.savePlace(episode, at, note: true);
      case PlayingBook(:final book):
        library.spend(Duration(milliseconds: (_spent * 1000).round()));
        _spent = 0;
        final before = library.place(book.id);
        final place = Place(
          seconds: at,
          heard: duration > 0 ? (at / duration).clamp(0, 1) : 0,
          read: before?.read ?? 0,
          cfi: before?.cfi,
          page: before?.page,
          updated: DateTime.now(),
        );
        final session = _listening;
        await library.savePlace(book, place, send: false);
        try {
          if (session == null) return library.owe(book);
          await (last ? session.end(at, heard) : session.report(at, heard));
        } on ServerException catch (e) {
          debugPrint('Player: $e');
          library.owe(book);
        }
    }
  }

  Future<void> _finish() async {
    final done = now;
    if (done == null) return;
    final timer = sleep;
    var asleep = false;
    if (timer != null && timer.minutes == 0) {
      asleep = timer.chapters > 0 || --_sleepIn <= 0;
      if (asleep) setSleep(null);
    }
    switch (done) {
      case PlayingBook(:final book):
        await _leave();
        await library.setFinished(book, true);
        unawaited(close());
      case PlayingEpisode(:final episode):
        final line = podcasts.upNext;
        final from = _source;
        final next =
            line.where((e) => e.id != episode.id).firstOrNull ??
            (settings.autoplay && from != null
                ? podcasts.after(episode, from)
                : null);
        _turn++;
        recording = null;
        podcasts.nowPlaying = null;
        await engine.pause();
        podcasts.setPlayed(episode, true);
        if (next != null && !asleep) {
          await playEpisode(next);
        } else {
          await close();
        }
    }
  }

  /// Leaves this episode where it is and goes on with the next.
  Future<void> playNext() async {
    if (now case PlayingEpisode(:final episode)) {
      final next = podcasts.upNext.where((e) => e.id != episode.id).firstOrNull;
      if (next == null) return;
      podcasts.unqueue(episode);
      await playEpisode(next);
    }
  }

  /// Says goodbye to what was playing.
  Future<void> _leave() async {
    if (recording == null) return;
    final report = _report(last: true);
    _listening = null;
    recording = null;
    await engine.pause();
    // The next one does not wait for a slow server.
    unawaited(report);
  }

  /// Closes the player.
  Future<void> close() async {
    await _leave();
    _turn++;
    now = null;
    podcasts.nowPlaying = null;
    problem = null;
    _opening = false;
    _pausedAt = null;
    _source = null;
    _ads = _left = const [];
    cues = const [];
    setSleep(null);
    _ticker?.cancel();
    _ticker = null;
    await engine.stop();
    await _signed.close();
    notifyListeners();
  }

  /// Marks what is playing as heard and moves on.
  Future<void> markPlayed() => _finish();

  Future<void> addBookmark({String? title, double? at}) async {
    final seconds = at ?? position.value;
    if (now case PlayingBook(:final book)) {
      await library.addMark(
        book,
        Mark(
          id: newId(),
          book: book.id,
          seconds: seconds,
          text: title ?? chapter?.title ?? '',
          chapter: chapter?.title ?? '',
          created: DateTime.now(),
        ),
      );
    } else if (now case PlayingEpisode(:final episode)) {
      podcasts.mark(episode, seconds, title ?? chapter?.title ?? 'Bookmark');
    }
  }

  Future<void> flush() => _report();
}
