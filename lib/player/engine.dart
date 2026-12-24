import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../podcasts/choices.dart';
import '../servers/through.dart';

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

  /// It can trim silence and boost the volume as it plays. Others need a file
  /// that was made that way.
  bool get shapes;
  Future<void> setEffects({required Trim trim, required bool boost});

  Future<void> open(
    List<String> urls, {
    int index = 0,
    double seconds = 0,
    bool video = false,
  });
  Future<void> play();
  Future<void> pause();
  Future<void> seek(int index, double seconds);
  Future<void> setSpeed(double v);
  Future<void> setVolume(double v);
  Future<void> stop();
}

/// Makes no sound, for a run without a screen.
class NoEngine implements AudioEngine {
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  Stream<String> get failures => const Stream.empty();
  @override
  bool get playing => false;
  @override
  bool get loading => false;
  @override
  bool get ended => false;
  @override
  int get index => 0;
  @override
  double get position => 0;
  @override
  double? get duration => null;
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
  }) async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(int index, double seconds) async {}
  @override
  Future<void> setSpeed(double v) async {}
  @override
  Future<void> setVolume(double v) async {}
  @override
  Future<void> stop() async {}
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

  static final _android =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final _louder = AndroidLoudnessEnhancer();
  late final _player = AudioPlayer(
    audioPipeline: _android
        ? AudioPipeline(androidAudioEffects: [_louder])
        : null,
  );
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
  bool get shapes => _android;

  @override
  Future<void> setEffects({required Trim trim, required bool boost}) async {
    if (!_android) return;
    // Android has one strength only.
    await _player.setSkipSilenceEnabled(trim != Trim.off);
    await _louder.setTargetGain(5);
    await _louder.setEnabled(boost);
  }

  /// Files on the device are searched exactly, so that a skip lands where the
  /// ad ends. Asking that of a stream would load it to the end first.
  static AudioSource _source(String url) => url.startsWith('file:')
      ? ProgressiveAudioSource(
          Uri.parse(url),
          options: const ProgressiveAudioSourceOptions(
            androidExtractorOptions: AndroidExtractorOptions(
              mp3Flags: AndroidExtractorOptions.flagMp3EnableIndexSeeking,
            ),
            darwinAssetOptions: DarwinAssetOptions(
              preferPreciseDurationAndTiming: true,
            ),
          ),
        )
      : AudioSource.uri(Uri.parse(leadTo(url)));

  @override
  Future<void> open(
    List<String> urls, {
    int index = 0,
    double seconds = 0,
    bool video = false,
  }) async {
    try {
      await _player.setAudioSources(
        [for (final u in urls) _source(u)],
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

/// How long the audio at an address is, 0 when nobody can tell.
Future<double> lengthOfAudio(Uri uri) async {
  final player = AudioPlayer();
  try {
    final d = await player.setUrl('$uri').timeout(const Duration(seconds: 20));
    return (d?.inMilliseconds ?? 0) / 1000;
  } catch (_) {
    return 0;
  } finally {
    await player.dispose();
  }
}
