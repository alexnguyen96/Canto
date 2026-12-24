import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../core/text.dart';
import '../podcasts/ahead.dart';

/// Lets the player reach audio that needs a sign-in. The system's players take
/// an address and nothing else, or a header that is fixed when they start, but
/// these sign-ins run out within minutes. So the player asks this small server
/// on the device, which asks the real one with a sign-in that is still good.
///
/// Episodes that are still on their way reach the player from here as well.
///
/// It only listens on the device itself, under a path no other app can guess.
class SignedAudio {
  SignedAudio(this.client);
  final http.Client client;

  HttpServer? _server;
  final _secret = newId();
  final _sources = <String, (Uri, Future<Map<String, String>> Function())>{};

  (String, Ahead)? _ahead;

  /// An address the player can open for what is still being fetched.
  Future<String> serve(Ahead a) async {
    final server = _server ??= await _start();
    _sources.clear();
    final name = '${newId()}.mp3';
    _ahead = (name, a);
    return 'http://127.0.0.1:${server.port}/$_secret/$name';
  }

  /// Addresses the player can open for [urls].
  Future<List<String>> open(
    List<({String url, String mime})> urls,
    Future<Map<String, String>> Function() headers,
  ) async {
    final server = _server ??= await _start();
    _sources.clear();
    return [
      for (final (i, u) in urls.indexed)
        () {
          // Apple's player goes by the ending when the type is unclear.
          final name = '${newId()}-$i.${_ending(u.mime)}';
          _sources[name] = (Uri.parse(u.url), headers);
          return 'http://127.0.0.1:${server.port}/$_secret/$name';
        }(),
    ];
  }

  static String _ending(String mime) => switch (mime.split('/').last) {
    'mpeg' || 'mp3' => 'mp3',
    'flac' || 'ogg' || 'opus' || 'aac' => mime.split('/').last,
    _ => 'm4a',
  };

  Future<HttpServer> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_answer);
    return server;
  }

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    final [first, ...rest] = [...request.uri.pathSegments, ''];
    if (_ahead case (final name, final a)
        when first == _secret && name == rest.first) {
      return _give(a, request);
    }
    final source = first == _secret ? _sources[rest.first] : null;
    if (source == null) {
      response.statusCode = HttpStatus.notFound;
      return response.close();
    }
    try {
      final (url, headers) = source;
      final out = http.Request(request.method, url)
        ..headers.addAll(await headers());
      final range = request.headers.value('range');
      if (range != null) out.headers['Range'] = range;
      final answer = await client.send(out);
      response.statusCode = answer.statusCode;
      for (final name in const [
        'content-type',
        'content-range',
        'accept-ranges',
        'etag',
        'last-modified',
      ]) {
        final v = answer.headers[name];
        if (v != null) response.headers.set(name, v);
      }
      response.contentLength = answer.contentLength ?? -1;
      await response.addStream(answer.stream);
      await response.close();
    } catch (_) {
      // The player went elsewhere in the file, or the network is gone. Either
      // way it finds out by the connection ending.
      try {
        await response.close();
      } catch (_) {}
    }
  }

  Future<void> _give(Ahead a, HttpRequest request) async {
    final response = request.response..bufferOutput = false;
    final range = RegExp(r'^bytes=(\d*)-(\d*)$')
        .firstMatch(request.headers.value('range') ?? '');
    var from = 0, to = a.total;
    if (range != null) {
      final first = int.tryParse(range[1]!), last = int.tryParse(range[2]!);
      if (first == null) {
        from = math.max(0, a.total - (last ?? 0));
      } else {
        from = first;
        if (last != null) to = math.min(a.total, last + 1);
      }
      response.statusCode = from < to
          ? HttpStatus.partialContent
          : HttpStatus.requestedRangeNotSatisfiable;
      response.headers.set(
        'content-range',
        from < to ? 'bytes $from-${to - 1}/${a.total}' : 'bytes */${a.total}',
      );
    }
    response.headers
      ..set('content-type', 'audio/mpeg')
      ..set('accept-ranges', 'bytes');
    response.contentLength = math.max(0, to - from);
    try {
      if (request.method != 'HEAD' && from < to) {
        await response.addStream(a.read(from, to));
      }
      await response.close();
    } catch (_) {
      // As above.
    }
  }

  Future<void> close() async {
    _sources.clear();
    _ahead = null;
    await _server?.close(force: true);
    _server = null;
  }
}
