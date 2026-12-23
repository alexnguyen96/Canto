import 'dart:async';

import 'package:audio_service/audio_service.dart';

import '../data/files.dart';
import 'player.dart';

/// The lock screen, the control centre, headphones, watches and cars.
class SystemControls extends BaseAudioHandler with SeekHandler {
  SystemControls(this.player, this.files, this.artFile) {
    player.addListener(_show);
  }

  final Player player;
  final LocalFiles files;

  /// The cover as a file, which the system can read without a sign-in.
  final Future<Uri?> Function() artFile;

  String _shown = '';
  Uri? _art;

  static Future<SystemControls> start(
    Player player,
    LocalFiles files,
    Future<Uri?> Function() artFile,
  ) => AudioService.init(
    builder: () => SystemControls(player, files, artFile),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'dev.canto.canto.audio',
      androidNotificationChannelName: 'Playback',
      androidNotificationIcon: 'drawable/ic_notification',
      androidStopForegroundOnPause: true,
    ),
  );

  void _show() {
    final p = player, now = p.now;
    if (now == null) {
      if (_shown.isNotEmpty) {
        _shown = '';
        mediaItem.add(null);
        playbackState.add(PlaybackState());
      }
      return;
    }
    final (from, to) = p.stretch;
    final chapter = p.chapter?.title ?? '';
    final key = '${now.id}|$from|$to|$chapter|$_art';
    if (key != _shown) {
      final fresh = !_shown.startsWith('${now.id}|');
      if (fresh) {
        _art = null;
        unawaited(_findArt(now.id));
      }
      _shown = '${now.id}|$from|$to|$chapter|$_art';
      mediaItem.add(
        MediaItem(
          id: now.id,
          title: chapter.isEmpty || p.settings.whole ? now.title : chapter,
          album: now.title,
          artist: chapter.isEmpty || p.settings.whole ? now.author : now.title,
          duration: _duration(to - from),
          artUri: _art,
        ),
      );
    }
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.rewind,
          p.playing ? MediaControl.pause : MediaControl.play,
          MediaControl.fastForward,
        ],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1, 2],
        processingState: p.loading
            ? AudioProcessingState.buffering
            : AudioProcessingState.ready,
        playing: p.playing,
        updatePosition: _duration(p.position.value - from),
        speed: p.speed,
      ),
    );
  }

  Future<void> _findArt(String id) async {
    final art = await artFile();
    if (art == null || player.now?.id != id) return;
    _art = art;
    _show();
  }

  static Duration _duration(double s) =>
      Duration(milliseconds: (s < 0 ? 0 : s * 1000).round());

  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> stop() => player.close();
  @override
  Future<void> seek(Duration position) =>
      player.seek(player.stretch.$1 + position.inMilliseconds / 1000);
  @override
  Future<void> rewind() => player.skip(-player.settings.back);
  @override
  Future<void> fastForward() => player.skip(player.settings.forward);

  // Headphone buttons for the next track mean "a bit further" in a book.
  @override
  Future<void> skipToNext() => fastForward();
  @override
  Future<void> skipToPrevious() => rewind();
}
