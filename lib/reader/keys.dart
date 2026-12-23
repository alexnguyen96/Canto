import 'package:flutter/services.dart';

/// Whether the volume buttons turn pages right now, as on many e-readers.
bool Function() volumeTurns = () => false;

final _forward = {
  LogicalKeyboardKey.pageDown,
  LogicalKeyboardKey.space,
  LogicalKeyboardKey.audioVolumeDown,
};
final _back = {LogicalKeyboardKey.pageUp, LogicalKeyboardKey.audioVolumeUp};
final _volume = {
  LogicalKeyboardKey.audioVolumeDown,
  LogicalKeyboardKey.audioVolumeUp,
};

/// Which way a key turns: 1 is on, -1 is back, 0 is not at all. The arrows
/// depend on the direction the pages go.
int turnOf(
  LogicalKeyboardKey key, {
  LogicalKeyboardKey? next,
  LogicalKeyboardKey? last,
}) {
  if (_volume.contains(key) && !volumeTurns()) return 0;
  if (key == next || _forward.contains(key)) return 1;
  if (key == last || _back.contains(key)) return -1;
  return 0;
}
