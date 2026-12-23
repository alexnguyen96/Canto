import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

/// What makes the sound. A row of files plays as one.
abstract class AudioEngine {
  /// Fires when anything below changes, the position aside.
  Stream<void> get changes;

  /// Fires with what went wrong.
  Stream<String> get failures;

  /// Wanted to play, also while it is loading.
  bool get playing;
  bool get loading;

  /// The last file has ended.
  bool get ended;
  int get index;

  /// Within the file.
  double get position;

  /// Of the file playing, once known.
  double? get duration;

  Future<void> open(List<String> urls, {int index = 0, double seconds = 0});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(int index, double seconds);
  Future<void> setSpeed(double v);
  Future<void> setVolume(double v);
  Future<void> stop();
}

class JustAudioEngine implements AudioEngine {
  JustAudioEngine() {
    unawaited(_setUp());
    for (final s in [
      _player.playerStateStream,
      _player.currentIndexStream,
      _player.durationStream,
    ]) {
      s.listen((_) => _changes.add(null));
    }
    _player.errorStream.listen((e) {
      debugPrint('Player: ${e.code} ${e.message}');
      _failures.add('This audio cannot be played right now.');
    });
  }

  final _player = AudioPlayer();
  final _changes = StreamController<void>.broadcast();
  final _failures = StreamController<String>.broadcast();

  Future<void> _setUp() async {
    final session = await AudioSession.instance;
    await session.configure(
      const AudioSessionConfiguration.speech().copyWith(
        // Lets AirPlay speakers take books as they take music.
        avAudioSessionRouteSharingPolicy:
            AVAudioSessionRouteSharingPolicy.longFormAudio,
      ),
    );
  }

  static double _seconds(Duration d) => d.inMicroseconds / 1e6;
  static Duration _duration(double s) =>
      Duration(microseconds: (s * 1e6).round());

  @override
  Stream<void> get changes => _changes.stream;
  @override
  Stream<String> get failures => _failures.stream;
  @override
  bool get playing => _player.playing;
  @override
  bool get loading => switch (_player.processingState) {
    ProcessingState.loading || ProcessingState.buffering => true,
    _ => false,
  };
  @override
  bool get ended => _player.processingState == ProcessingState.completed;
  @override
  int get index => _player.currentIndex ?? 0;
  @override
  double get position => _seconds(_player.position);
  @override
  double? get duration => switch (_player.duration) {
    final d? => _seconds(d),
    null => null,
  };

  @override
  Future<void> open(
    List<String> urls, {
    int index = 0,
    double seconds = 0,
  }) async {
    try {
      await _player.setAudioSources(
        [for (final u in urls) AudioSource.uri(Uri.parse(u))],
        initialIndex: index,
        initialPosition: _duration(seconds),
      );
    } on PlayerInterruptedException {
      // Something else was opened meanwhile.
    }
  }

  @override
  Future<void> play() async {
    // Its future ends with the audio, not with the start.
    unawaited(
      _player.play().catchError((Object e) {
        debugPrint('Player: $e');
        _failures.add(
          kIsWeb
              ? 'The browser wants a tap before it plays.'
              : 'This audio cannot be played right now.',
        );
      }),
    );
  }

  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(int index, double seconds) =>
      _player.seek(_duration(seconds), index: index);
  @override
  Future<void> setSpeed(double v) => _player.setSpeed(v);
  @override
  Future<void> setVolume(double v) => _player.setVolume(v);
  @override
  Future<void> stop() => _player.stop();
}
