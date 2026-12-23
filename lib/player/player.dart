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

/// When to stop by itself.
class SleepTimer {
  const SleepTimer.minutes(this.minutes) : endOfChapter = false;
  const SleepTimer.chapter() : minutes = 0, endOfChapter = true;
  final int minutes;
  final bool endOfChapter;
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
  List<Skip> skips = const [];
  List<Cue> cues = const [];
  String? problem;
  bool _opening = false;

  /// Seconds into the whole, for what moves with the clock.
  final position = ValueNotifier<double>(0);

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
    if (real != null && real > 0 && (streamed || r.duration <= 0)) return real;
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

  double get speed => settings.speed(_speedKey, podcast: isPodcast);
  String? get _speedKey => switch (now) {
    PlayingBook(:final book) => book.id,
    PlayingEpisode(:final episode) => episode.show,
    null => null,
  };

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

  Future<void> playEpisode(Episode e, {double? at}) async {
    if (isNow(e.id) && recording != null) {
      if (at != null) await seek(at);
      return play();
    }
    final show = podcasts.show(e.show);
    await _open(PlayingEpisode(show, e), () async {
      podcasts.queue(e, 'now');
      final audio = await podcasts.audio(e);
      final length = podcasts.report(e.id)?.length ?? e.duration;
      final r = Recording(
        tracks: [Track(url: audio.url, duration: length)],
        chapters: audio.chapters,
        duration: length,
      );
      var start = at ?? podcasts.state(e.id).seconds;
      if (at == null && length > 0 && start > length - 5) start = 0;
      return (r, [audio.url], start, null, audio.skips);
    });
    if (!isNow(e.id) || recording == null) return;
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
    recording = null;
    skips = const [];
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
      skips = skipping;
      _listening = session;
      position.value = start;
      notifyListeners();
      final (track, seconds) = _trackAt(start);
      await engine.setSpeed(speed);
      await engine.setVolume(settings.volume);
      await engine.open(urls, index: track, seconds: seconds);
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

  (int, double) _trackAt(double seconds) {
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
    return start + engine.position;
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
    await engine.play();
    _engineChanged();
  }

  Future<void> pause() async {
    await engine.pause();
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

  Future<void> skip(int seconds) => seek(position.value + seconds);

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
    final i = chapterIndex;
    if (i + 1 < chapters.length) await seek(chapters[i + 1].start + .01);
  }

  void setSpeed(double v) {
    final key = _speedKey;
    if (key != null) settings.setSpeed(key, v);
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
    notifyListeners();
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
  double? _sleepAtSecond;

  void setSleep(SleepTimer? t) {
    sleep = t;
    sleepAt = t == null || t.endOfChapter
        ? null
        : DateTime.now().add(Duration(minutes: t.minutes));
    _sleepAtSecond = t?.endOfChapter ?? false ? chapter?.end ?? duration : null;
    notifyListeners();
  }

  Duration? get sleepLeft => sleepAt?.difference(DateTime.now());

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
    final before = chapterIndex;
    if (!engine.loading) position.value = _enginePosition;
    final at = position.value;
    final t = DateTime.now();
    if (_tickedAt != null && !engine.loading) {
      final d = t.difference(_tickedAt!).inMilliseconds / 1000;
      // A gap means the device slept.
      if (d < 5) {
        _listened += d;
        _spent += d;
      }
    }
    _tickedAt = t;
    if (chapterIndex != before) notifyListeners();

    for (final s in skips) {
      if (at >= s.from && at < s.to - .5 && !_wanted.contains(s)) {
        if (s.kind != 'slot') _announce(s);
        unawaited(seek(s.to, byHand: false));
        return;
      }
    }
    if (_sleepAtSecond != null && at >= _sleepAtSecond! - .3 ||
        sleepAt != null && t.isAfter(sleepAt!)) {
      setSleep(null);
      unawaited(pause());
      return;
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
    final asleep = sleep != null && sleep!.endOfChapter;
    if (asleep) setSleep(null);
    switch (done) {
      case PlayingBook(:final book):
        await _leave();
        await library.setFinished(book, true);
        close();
      case PlayingEpisode(:final episode):
        final line = podcasts.upNext;
        final next = line.where((e) => e.id != episode.id).firstOrNull;
        _turn++;
        recording = null;
        podcasts.setPlayed(episode, true);
        if (next != null && !asleep) {
          await playEpisode(next);
        } else {
          close();
        }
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
    problem = null;
    _opening = false;
    skips = const [];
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

  Future<void> addBookmark({String? title}) async {
    if (now case PlayingBook(:final book)) {
      await library.addMark(
        book,
        Mark(
          id: newId(),
          book: book.id,
          seconds: position.value,
          text: title ?? chapter?.title ?? '',
          chapter: chapter?.title ?? '',
          created: DateTime.now(),
        ),
      );
    }
  }

  Future<void> flush() => _report();
}
