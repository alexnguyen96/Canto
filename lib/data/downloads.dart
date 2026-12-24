import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../servers/api.dart';
import 'files.dart';
import 'saver.dart';
import 'storage.dart';

/// One thing kept on the device: the files it is made of and their size.
class Kept {
  const Kept(this.files, this.size, {this.info});
  factory Kept.fromJson(Json j) => Kept(
    (j['f'] as List).cast<String>(),
    j['s'] as int,
    info: j['i'] as Json?,
  );
  final List<String> files;
  final int size;

  /// What it takes to use them offline.
  final Json? info;
  Json toJson() => {'f': files, 's': size, 'i': ?info};
}

typedef Work = Future<Kept> Function(
  void Function(double) onProgress,
  Cancel cancel,
);

class _Job {
  _Job(this.key, this.work);
  final String key;
  final Work work;
  final cancel = Cancel();
  final done = Completer<bool>();
}

/// Everything kept for offline, and what is on its way.
class Downloads extends ChangeNotifier {
  Downloads(this.storage, this.files);
  final Storage storage;
  final LocalFiles files;

  final _kept = <String, Kept>{};

  /// Grows whenever something comes or goes.
  int changes = 0;
  final _progress = <String, double>{};
  final _problems = <String, String>{};
  final _queue = Queue<_Job>();
  final _running = <String, _Job>{};
  late final _saver = Saver(storage, 'downloads', () => _kept);

  /// Under way when the app was last closed.
  var _interrupted = <String>{};
  late final _pending = Saver(storage, 'downloads-pending', unfinished.toList);

  static const _atOnce = 2;

  Future<void> load() async {
    final text = await storage.read('downloads');
    if (text != null) {
      (jsonDecode(text) as Json).forEach(
        (k, v) => _kept[k] = Kept.fromJson(v as Json),
      );
    }
    final pending = await storage.read('downloads-pending');
    if (pending != null) {
      _interrupted = {
        for (final k in jsonDecode(pending) as List)
          if (!has(k as String)) k,
      };
    }
    notifyListeners();
  }

  /// What was on its way when the app was closed. It stays in here until it is
  /// added again, or forgotten.
  Set<String> get interrupted => {..._interrupted};
  Set<String> get unfinished => {..._interrupted, ..._progress.keys};
  void forget(String key) {
    if (_interrupted.remove(key)) _pending.soon();
  }

  Kept? operator [](String key) => _kept[key];
  bool has(String key) => _kept.containsKey(key);

  /// From 0 to 1 while it is on its way, 0 while it waits, null otherwise.
  double? progress(String key) => _progress[key];
  String? problem(String key) => _problems[key];
  int get size => _kept.values.fold(0, (n, k) => n + k.size);
  Iterable<String> get keys => _kept.keys;

  /// On their way or waiting, and those that failed.
  Iterable<String> get active => _progress.keys;
  Iterable<String> get failed => _problems.keys;
  void forgetProblem(String key) {
    if (_problems.remove(key) != null) notifyListeners();
  }

  /// True once it is here; false when it failed or was stopped.
  Future<bool> add(String key, Work work) {
    if (has(key)) return Future.value(true);
    final same = _running[key] ?? _queue.where((j) => j.key == key).firstOrNull;
    if (same != null) return same.done.future;
    final job = _Job(key, work);
    _queue.add(job);
    _progress[key] = 0;
    _interrupted.remove(key);
    _problems.remove(key);
    _pending.soon();
    notifyListeners();
    _next();
    return job.done.future;
  }

  void _next() {
    while (_running.length < _atOnce && _queue.isNotEmpty) {
      final job = _queue.removeFirst();
      _running[job.key] = job;
      unawaited(_run(job));
    }
  }

  Future<void> _run(_Job job) async {
    var shown = 0.0;
    try {
      _kept[job.key] = await job.work((p) {
        // Redrawing for every packet would cost more than the download.
        if (p - shown < .01 && p < 1) return;
        _progress[job.key] = shown = p;
        notifyListeners();
      }, job.cancel);
      changes++;
      _saver.soon();
    } on Cancelled {
      // As asked.
    } on ServerException catch (e) {
      _problems[job.key] = e.message;
    } catch (_) {
      _problems[job.key] =
          'The download stopped. Check the connection, then '
          'try again.';
    }
    _running.remove(job.key);
    _progress.remove(job.key);
    _pending.soon();
    job.done.complete(has(job.key));
    notifyListeners();
    _next();
  }

  void stop(String key) {
    _running[key]?.cancel();
    final waiting = _queue.where((j) => j.key == key).firstOrNull;
    if (waiting != null) {
      _queue.remove(waiting);
      _progress.remove(key);
      _pending.soon();
      waiting.done.complete(false);
      notifyListeners();
    }
  }

  void replace(String key, Kept kept) {
    _kept[key] = kept;
    _saver.soon();
    notifyListeners();
  }

  /// Its files are kept under another key now.
  void forgetKept(String key) {
    if (_kept.remove(key) != null) _saver.soon();
  }

  Future<void> remove(String key) async {
    stop(key);
    final kept = _kept.remove(key);
    if (kept == null) return;
    changes++;
    notifyListeners();
    _saver.soon();
    for (final f in kept.files) {
      await files.remove(f);
    }
  }

  Future<void> flush() async {
    await _saver.flush();
    await _pending.flush();
  }
}

/// A name every file system takes.
String fileName(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
