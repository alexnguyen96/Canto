import 'dart:js_interop';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import '../data/files_base.dart';

/// Browsers cannot send a sign-in along with audio, so the files are fetched
/// first and played from memory.
class SignedAudio {
  SignedAudio(this.client);
  final http.Client client;
  final _open = <String>[];

  Future<List<String>> open(
    List<({String url, String mime})> urls,
    Future<Map<String, String>> Function() headers,
  ) async {
    await close();
    for (final u in urls) {
      final bytes = await gather(
        client,
        Uri.parse(u.url),
        await headers(),
        null,
        null,
      );
      final type = u.mime.contains('/') ? u.mime : 'audio/${u.mime}';
      final blob = web.Blob(
        [bytes.toJS].toJS,
        web.BlobPropertyBag(type: type == 'audio/m4b' ? 'audio/mp4' : type),
      );
      _open.add(web.URL.createObjectURL(blob));
    }
    return List.of(_open);
  }

  Future<void> close() async {
    for (final url in _open) {
      web.URL.revokeObjectURL(url);
    }
    _open.clear();
  }
}
