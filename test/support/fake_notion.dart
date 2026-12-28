import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Stores pages the way Notion returns them.
class FakeNotion {
  final pages = <String, Map<String, dynamic>>{};
  final columns = <String, dynamic>{
    'Name': {'type': 'title'},
  };
  var _next = 0;

  /// Pages edited since the last time the database was read.
  final recent = <String>{};

  /// How many of the next requests lose their connection. Notion gets them, or
  /// not, as [arrives] says.
  int cuts = 0;
  bool arrives = false;

  /// Titles it does not accept.
  final refused = <String>{};
  int fullReads = 0;

  /// Files sent so far, in the parts they came in, and the blocks they are in.
  final uploads = <String, List<int>>{};
  final blocks = <String, Map<String, dynamic>>{};
  int fileLimit = 50 << 20;

  late final client = MockClient((request) async {
    if (cuts == 0) return _answer(request);
    cuts--;
    if (arrives) await _answer(request);
    throw http.ClientException('Bad file descriptor', request.url);
  });

  Future<http.Response> _answer(http.Request request) async {
    final path = request.url.path;
    if (_ofFiles(request) case (final status, final reply)) {
      return http.Response.bytes(utf8.encode(jsonEncode(reply)), status);
    }
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : (jsonDecode(request.body) as Map).cast<String, dynamic>();
    Object reply;
    if (path.endsWith('/search')) {
      reply = {'results': <Object>[]};
    } else if (path.endsWith('/query')) {
      final filter = body['filter'] as Map?;
      final mark = (filter?['rich_text'] as Map?)?['equals'];
      if (filter == null) fullReads++;
      reply = {
        'results': [
          for (final e in pages.entries)
            if (filter == null ||
                (mark == null
                    ? recent.contains(e.key)
                    : '${(e.value['properties'] as Map)['Todoist ID']}'
                          .contains('{plain_text: $mark}')))
              e.value,
        ],
        'next_cursor': null,
      };
      if (mark == null) recent.clear();
    } else if (path.contains('/data_sources/')) {
      for (final e in ((body['properties'] as Map?) ?? {}).entries) {
        columns['${e.key}'] = {'type': (e.value as Map).keys.first};
      }
      reply = {'properties': columns};
    } else if (path.endsWith('/pages')) {
      if (refused.any(request.body.contains)) {
        return http.Response('{"message":"Not a valid title"}', 400);
      }
      final id = 'page${_next++}';
      pages[id] = {'id': id, 'properties': _read(body['properties'] as Map)};
      recent.add(id);
      reply = pages[id]!;
    } else {
      final id = path.split('/').last;
      if (pages[id] == null) {
        return http.Response('{"message":"Could not find page"}', 404);
      }
      if (body['in_trash'] == true) {
        reply = pages.remove(id)!;
        return http.Response.bytes(utf8.encode(jsonEncode(reply)), 200);
      }
      recent.add(id);
      (pages[id]!['properties'] as Map).addAll(
        _read(body['properties'] as Map),
      );
      reply = pages[id]!;
    }
    return http.Response.bytes(utf8.encode(jsonEncode(reply)), 200);
  }

  /// Answers what has to do with files.
  (int, Object)? _ofFiles(http.Request request) {
    final path = request.url.pathSegments.skip(1).toList();
    switch (path) {
      case ['users', 'me']:
        return (
          200,
          {
            'bot': {
              'workspace_limits': {'max_file_upload_size_in_bytes': fileLimit},
            },
          },
        );
      case ['file_uploads']:
        final body = jsonDecode(request.body) as Map;
        if ('${body['filename']}'.endsWith('.psd')) {
          return (400, {'message': 'Extension psd is not supported'});
        }
        final id = 'upload${uploads.length}';
        uploads[id] = [];
        return (200, {'id': id, 'status': 'pending'});
      case ['file_uploads', final id, 'send']:
        final type = request.headers['content-type']!;
        if (!type.startsWith('multipart/form-data; boundary=')) {
          return (400, {'message': 'Not a form'});
        }
        uploads[id]!.add(request.bodyBytes.length);
        return (200, {'id': id, 'status': 'uploaded'});
      case ['file_uploads', final id, 'complete']:
        return (200, {'id': id, 'status': 'uploaded'});
      case ['blocks', final page, 'children']:
        if (pages[page] == null) {
          return (404, {'message': 'Could not find block'});
        }
        final child =
            ((jsonDecode(request.body) as Map)['children'] as List).single
                as Map;
        final kind = child['type'] as String;
        final sent = ((child[kind] as Map)['file_upload'] as Map)['id'];
        final id = '${blocks.length}'.padLeft(32, 'b');
        blocks[id] = {
          'id': id,
          'type': kind,
          kind: {
            'type': 'file',
            'file': {'url': 'https://files.example/$sent'},
          },
        };
        return (
          200,
          {
            'results': [blocks[id]],
          },
        );
      case ['blocks', final id]:
        final block = blocks[id];
        if (block == null) return (404, {'message': 'Could not find block'});
        if (request.method == 'DELETE') block['in_trash'] = true;
        return (200, block);
    }
    return null;
  }

  static Map<String, dynamic> _read(Map properties) => {
    for (final e in properties.entries)
      '${e.key}': {
        for (final v in (e.value as Map).entries)
          '${v.key}': v.key == 'title' || v.key == 'rich_text'
              ? [
                  for (final t in v.value as List)
                    {'plain_text': ((t as Map)['text'] as Map)['content']},
                ]
              : v.value,
      },
  };

  /// A property, for reading or for editing like a person would.
  Map prop(String page, String name) {
    recent.add(page);
    return (pages[page]!['properties'] as Map)[name] as Map;
  }

  String title(String page) => [
    for (final t in prop(page, 'Name')['title'] as List)
      (t as Map)['plain_text'],
  ].join();

  String named(String text) => pages.keys.firstWhere((p) => title(p) == text);
}
