import 'dart:async';

/// Tries something again by itself until it works: soon at first, as a phone
/// that wakes up has no network for a moment, and then less and less often.
class Again {
  Again(this._try);
  final void Function() _try;

  static const _waits = [4, 8, 15, 30, 60, 120];
  Timer? _timer;
  int _tries = 0;
  bool _resting = false;

  /// It did not work.
  void later() {
    if (_timer != null || _resting) return;
    final wait = _waits[_tries < _waits.length ? _tries : _waits.length - 1];
    _timer = Timer(Duration(seconds: wait), () {
      _timer = null;
      _tries++;
      _try();
    });
  }

  /// It worked.
  void done() {
    _timer?.cancel();
    _timer = null;
    _tries = 0;
  }

  /// While nobody looks, nothing is tried.
  void rest() {
    _timer?.cancel();
    _timer = null;
    _resting = true;
  }

  /// Somebody looks again, and does not want to wait.
  void wake() {
    done();
    _resting = false;
  }
}
