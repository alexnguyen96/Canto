import 'dart:async';
import 'dart:convert';

import 'storage.dart';

/// Writes a document a moment after its last change, so that a burst of changes
/// is written once.
class Saver {
  Saver(this.storage, this.name, this.encode);
  final Storage storage;
  final String name;
  final Object? Function() encode;
  Timer? _timer;

  void soon() => _timer ??= Timer(const Duration(seconds: 1), now);

  Future<void> now() async {
    _timer?.cancel();
    _timer = null;
    await storage.write(name, jsonEncode(encode()));
  }

  /// Writes what is waiting, for when the app goes to the background.
  Future<void> flush() async {
    if (_timer != null) await now();
  }
}
