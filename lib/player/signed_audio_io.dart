import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/text.dart';

/// Lets the player reach audio that needs a sign-in. The system's players take
/// an address and nothing else, or a header that is fixed when they start, but
/// these sign-ins run out within minutes. So the player asks this small server
/// on the device, which asks the real one with a sign-in that is still good.
///
/// It only listens on the device itself, under a path no other app can guess.
class SignedAudio {
  SignedAudio(this.client);
  final http.Client client;

  HttpServer? _server;
  final _secret = newId();
  final _sources = <String, (Uri, Future<Map<String, String>> Function())>{};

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

  Future<void> close() async {
    _sources.clear();
    await _server?.close(force: true);
    _server = null;
  }
}
