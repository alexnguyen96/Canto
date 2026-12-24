import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

import 'device_io.dart' if (dart.library.js_interop) 'device_web.dart' as here;

/// Something to tell while the app is not in sight.
class Notice {
  const Notice({
    required this.id,
    required this.title,
    required this.text,
    required this.open,
  });

  /// A second notice with the same one takes the place of the first.
  final String id;
  final String title;
  final String text;

  /// What a tap opens: `episode:` or `show:` and its id.
  final String open;
}

/// What only the system can do. This one can do nothing, for tests.
class Device {
  const Device();
  factory Device.here() => here.createDevice();

  bool get canNotify => false;

  /// Asks for permission, and tells whether it was given.
  Future<bool> askToNotify() async => false;
  Future<void> notify(List<Notice> notices) async {}

  /// [onOpen] hears of a notice that was tapped; [onRefresh] is called when the
  /// system wakes the app up to look for something new.
  void listen({
    required void Function(String) onOpen,
    required Future<void> Function() onRefresh,
  }) {}

  /// Whether the network costs money right now.
  Future<bool> isMetered() async => false;

  /// The device's own volume from 0 to 1, where a slider of ours has to set it.
  ValueListenable<double>? get volume => null;
  void setVolume(double v) {}

  /// Whether that slider is on the screen. An iPhone leaves out its own sign
  /// of the volume meanwhile.
  void showsVolume(bool on) {}

  /// A button of ours lists the speakers and headphones.
  bool get listsOutputs => false;

  /// [at] is where the button is, which an iPad's list points to.
  Future<void> chooseOutput([Offset? at]) async {}

  /// For the run without a screen: everything was looked at.
  Future<void> done() async {}
}
