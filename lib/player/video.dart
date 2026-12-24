import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../podcasts/choices.dart';
import '../servers/through.dart';
import 'engine.dart';

/// Episodes with a picture. It goes on with the sound when the app is left.
class VideoEngine implements AudioEngine {
  /// What to show, once the video is known.
  final picture = ValueNotifier<VideoPlayerController?>(null);

  VideoPlayerController? _player;
  bool _wanted = false, _ran = false;
  double _speed = 1, _volume = 1;
  Object _last = const [];
  final _changes = StreamController<void>.broadcast();
  final _failures = StreamController<String>.broadcast();

  static double _seconds(Duration d) => d.inMicroseconds / 1e6;
  static Duration _duration(double s) =>
      Duration(microseconds: (s * 1e6).round());

  VideoPlayerValue? get _value => _player?.value;

  void _changed() {
    final v = _value;
    if (v == null) return;
    // It also calls for every step of the clock.
    final now = (
      v.isInitialized,
      v.isPlaying,
      v.isBuffering,
      v.isCompleted,
      v.duration,
      v.errorDescription,
    );
    if (now == _last) return;
    _last = now;
    if (v.hasError) {
      debugPrint('Video: ${v.errorDescription}');
      _wanted = false;
      _failures.add('This video cannot be played right now.');
    }
    // Something else took over the sound, or the headphones came off.
    if (_ran && !v.isPlaying && !v.isBuffering) _wanted = false;
    _ran = v.isPlaying;
    _changes.add(null);
  }

  @override
  Stream<void> get changes => _changes.stream;
  @override
  Stream<String> get failures => _failures.stream;
  @override
  bool get playing => _wanted;
  @override
  bool get loading {
    final v = _value;
    return v != null && !v.hasError && (!v.isInitialized || v.isBuffering);
  }

  @override
  bool get ended => _value?.isCompleted ?? false;
  @override
  int get index => 0;
  @override
  double get position => _seconds(_value?.position ?? Duration.zero);
  @override
  double? get duration {
    final v = _value;
    return v == null || !v.isInitialized ? null : _seconds(v.duration);
  }

  @override
  bool get shapes => false;
  @override
  Future<void> setEffects({required Trim trim, required bool boost}) async {}

  @override
  Future<void> open(
    List<String> urls, {
    int index = 0,
    double seconds = 0,
    bool video = false,
  }) async {
    await stop();
    final player = _player = VideoPlayerController.networkUrl(
      Uri.parse(leadTo(urls.first)),
      videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: true),
    );
    player.addListener(_changed);
    try {
      await player.initialize();
      if (player != _player) return;
      await player.setVolume(_volume);
      await player.setPlaybackSpeed(_speed);
      if (seconds > 0) await player.seekTo(_duration(seconds));
      picture.value = player;
      if (_wanted) await player.play();
    } catch (e) {
      debugPrint('Video: $e');
      if (player == _player) {
        _failures.add('This video cannot be played right now.');
      }
    }
  }

  @override
  Future<void> play() async {
    _wanted = true;
    _changes.add(null);
    if (_value?.isInitialized ?? false) await _player!.play();
  }

  @override
  Future<void> pause() async {
    _wanted = false;
    _changes.add(null);
    await _player?.pause();
  }

  @override
  Future<void> seek(int index, double seconds) async =>
      _player?.seekTo(_duration(seconds));

  @override
  Future<void> setSpeed(double v) async {
    _speed = v;
    await _player?.setPlaybackSpeed(v);
  }

  @override
  Future<void> setVolume(double v) async {
    _volume = v;
    await _player?.setVolume(v);
  }

  @override
  Future<void> stop() async {
    final old = _player;
    _player = null;
    picture.value = null;
    _wanted = _ran = false;
    _last = const [];
    old?.removeListener(_changed);
    await old?.dispose();
  }
}

/// Sends each recording to the engine that can play it.
class SwitchingEngine implements AudioEngine {
  SwitchingEngine(this.sound) {
    for (final e in [sound, video]) {
      e.changes.listen((_) {
        if (e == _now) _changes.add(null);
      });
      e.failures.listen((m) {
        if (e == _now) _failures.add(m);
      });
    }
  }

  final AudioEngine sound;
  final video = VideoEngine();
  late AudioEngine _now = sound;
  double _speed = 1, _volume = 1;
  final _changes = StreamController<void>.broadcast();
  final _failures = StreamController<String>.broadcast();

  @override
  Stream<void> get changes => _changes.stream;
  @override
  Stream<String> get failures => _failures.stream;
  @override
  bool get playing => _now.playing;
  @override
  bool get loading => _now.loading;
  @override
  bool get ended => _now.ended;
  @override
  int get index => _now.index;
  @override
  double get position => _now.position;
  @override
  double? get duration => _now.duration;
  @override
  bool get shapes => sound.shapes;
  @override
  Future<void> setEffects({required Trim trim, required bool boost}) =>
      sound.setEffects(trim: trim, boost: boost);

  @override
  Future<void> open(
    List<String> urls, {
    int index = 0,
    double seconds = 0,
    bool video = false,
  }) async {
    final next = video ? this.video : sound;
    if (next != _now) {
      final last = _now;
      _now = next;
      await last.stop();
      await next.setSpeed(_speed);
      await next.setVolume(_volume);
    }
    await next.open(urls, index: index, seconds: seconds, video: video);
  }

  @override
  Future<void> play() => _now.play();
  @override
  Future<void> pause() => _now.pause();
  @override
  Future<void> seek(int index, double seconds) => _now.seek(index, seconds);
  @override
  Future<void> setSpeed(double v) => _now.setSpeed(_speed = v);
  @override
  Future<void> setVolume(double v) => _now.setVolume(_volume = v);
  @override
  Future<void> stop() => _now.stop();
}
