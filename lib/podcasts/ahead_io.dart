import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../data/files_base.dart';
import '../servers/api.dart' show agentHeader, insist;

/// The server has another copy now, or does not give parts of one.
class _Other implements Exception {
  const _Other();
}

/// An episode that is fetched while it plays, as fast as it comes, so that its
/// ads are known before the player gets to them. The player hears this very
/// copy: asked again, the server would send one with other ads.
class Ahead {
  Ahead(this.client, this._url, this.path);

  static const works = true;
  static const _patience = Duration(seconds: 20);

  /// Bytes the player rather waits for than have them fetched out of turn.
  static const _near = 512 << 10;

  final http.Client client;
  Uri _url;

  /// The file it is put together in.
  String path;

  /// Ends with it, for what goes along.
  final cancel = Cancel();

  int total = 0;

  /// Its file stays when this ends.
  bool kept = false;

  /// What is there, in order and apart from each other.
  final _have = <(int, int)>[];
  late final RandomAccessFile _file;
  int _at = 0, _focus = 0;
  bool _parts = false, _elsewhere = false;
  String? _tag;
  var _news = Completer<void>();
  final _whole = Completer<void>();

  /// Completes when all of it is there.
  Future<void> get whole => _whole.future;
  bool isWhole = false;
  bool _failed = false;

  /// From 0 to 1.
  double get part =>
      total == 0 ? 0 : _have.fold(0, (n, h) => n + h.$2 - h.$1) / total;

  /// Asks for it. Throws when it cannot be had in this way.
  Future<void> start() async {
    _whole.future.ignore();
    final r = await insist(
      () => open(client, _url, agentHeader).timeout(_patience),
      times: 1,
    );
    total = r.contentLength ?? 0;
    final type = r.headers['content-type'] ?? '';
    if (total <= 0 || type.startsWith('text/') || cancel.isCancelled) {
      await r.stream.listen(null).cancel();
      throw const _Other();
    }
    // Where it led to stands for this copy. What the feed says does not.
    if (r case http.BaseResponseWithUrl(:final url)) _url = url;
    _parts = r.headers['accept-ranges'] == 'bytes';
    _tag = r.headers['etag'];
    _file = await File(path).open(mode: FileMode.write);
    unawaited(_work(r.stream));
  }

  Future<Stream<List<int>>> _ask(int from, int to) async {
    if (!_parts) throw const _Other();
    final tag = _tag;
    final request = http.Request('GET', _url)
      ..maxRedirects = manyRedirects
      ..headers.addAll({
        ...agentHeader,
        'Range': 'bytes=$from-${to - 1}',
        if (tag != null && !tag.startsWith('W/')) 'If-Range': tag,
      });
    final r = await client.send(request).timeout(_patience);
    if (r.statusCode >= 500) {
      await r.stream.listen(null).cancel();
      throw http.ClientException('The server answered ${r.statusCode}');
    }
    if (r.statusCode != 206 ||
        r.headers['content-range'] != 'bytes $from-${to - 1}/$total' ||
        r.headers['etag'] != tag) {
      await r.stream.listen(null).cancel();
      throw const _Other();
    }
    return r.stream;
  }

  Future<void> _work(Stream<List<int>> first) async {
    Stream<List<int>>? stream = first;
    var fails = 0;
    try {
      for (
        (int, int)? gap = (0, total);
        gap != null && !cancel.isCancelled;
        gap = _gap()
      ) {
        final (from, to) = gap;
        _at = from;
        _elsewhere = false;
        try {
          stream ??= await _ask(from, to);
          await for (final piece in stream.timeout(_patience)) {
            if (cancel.isCancelled) break;
            final n = math.min(piece.length, to - _at);
            await _file.setPosition(_at);
            await _file.writeFrom(piece, 0, n);
            _add(_at, _at + n);
            _at += n;
            fails = 0;
            _tell();
            if (_elsewhere || _at >= to) break;
          }
          if (_at < to && !_elsewhere && !cancel.isCancelled) {
            throw const HttpException('The connection ended early');
          }
        } on _Other {
          rethrow;
        } on Exception {
          if (!_parts || ++fails > 8) rethrow;
          await Future.any([
            Future<void>.delayed(Duration(seconds: math.min(1 << fails, 10))),
            cancel.asked,
          ]);
        }
        stream = null;
      }
      if (cancel.isCancelled) throw const Cancelled();
      isWhole = true;
      _whole.complete();
    } catch (e, trace) {
      _failed = true;
      _whole.completeError(e, trace);
    } finally {
      await _file.close();
      _tell();
    }
  }

  void _tell() {
    final news = _news;
    _news = Completer();
    news.complete();
  }

  void _add(int from, int to) {
    _have.add((from, to));
    _have.sort((a, b) => a.$1.compareTo(b.$1));
    for (var i = 1; i < _have.length;) {
      final (a, b) = _have[i - 1];
      if (_have[i].$1 <= b) {
        _have[i - 1] = (a, math.max(b, _have[i].$2));
        _have.removeAt(i);
      } else {
        i++;
      }
    }
  }

  /// How far it goes without a gap from [at] on.
  int _until(int at) {
    for (final (from, to) in _have) {
      if (at >= from && at < to) return to;
    }
    return at;
  }

  /// The first that is missing after where the player is, or anywhere.
  (int, int)? _gap() {
    for (final start in [_focus, 0]) {
      final from = _until(start);
      if (from >= total) continue;
      final next = _have.where((h) => h.$1 > from).firstOrNull;
      return (from, next?.$1 ?? total);
    }
    return null;
  }

  /// Completes when the first [bytes] are there.
  Future<void> reach(int bytes) async {
    while (_until(0) < math.min(bytes, total)) {
      if (_failed) return whole;
      await _news.future;
    }
  }

  /// The bytes from [from] up to [to], as soon as they are there.
  Stream<List<int>> read(int from, int to) async* {
    final file = await File(path).open();
    try {
      DateTime? asked;
      for (var at = from; at < to;) {
        final end = math.min(_until(at), to);
        if (end > at) {
          await file.setPosition(at);
          final piece = await file.read(math.min(end - at, 1 << 16));
          yield piece;
          at += piece.length;
          asked = null;
          continue;
        }
        if (_failed) throw const HttpException('The connection ended early');
        // Two that wait in different places do not take it from each other all
        // the time.
        final now = DateTime.now();
        if (asked == null || now.difference(asked).inSeconds >= 3) {
          asked = now;
          if (_parts && (at < _at || at > _at + _near)) {
            _focus = at;
            _elsewhere = true;
          }
        }
        await _news.future.timeout(
          const Duration(seconds: 3),
          onTimeout: () {},
        );
      }
    } finally {
      await file.close();
    }
  }

  Future<void> moveTo(String to) async {
    await File(path).rename(to);
    path = to;
  }

  /// The player is done with it.
  void stop() {
    cancel();
    if (kept) return;
    unawaited(File(path).delete().then((_) {}, onError: (Object _) {}));
  }
}
