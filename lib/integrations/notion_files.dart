import '../core/models.dart';
import '../core/notion_file.dart';
import '../data/store.dart';
import 'integration_exception.dart';
import 'notion.dart';

/// Keeps the files of tasks on their pages in Notion.
class NotionFiles {
  NotionFiles(this.store, this.api);
  final AppStore store;
  final NotionApi api;

  static bool isChosen(AppStore store) =>
      store.setting<bool>('notion_files') == true;

  static void choose(AppStore store, bool on) =>
      store.setSetting('notion_files', on);

  /// The page of a task, or null while it has none.
  String? pageOf(String task) {
    final links = store.module('notion')['links'];
    if (links is! Map) return null;
    for (final e in links.entries) {
      if (store.resolve('${e.key}') == store.resolve(task)) {
        return (e.value as Map)['page'] as String?;
      }
    }
    return null;
  }

  static const _kinds = {
    'image': {'png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'svg'},
    'pdf': {'pdf'},
    'audio': {'mp3', 'm4a', 'wav', 'ogg'},
    'video': {'mp4', 'mov', 'webm'},
  };

  static String endingOf(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  /// How Notion shows a file: a picture as a picture, others as a row.
  static String kindOf(String name) =>
      _kinds.entries
          .where((e) => e.value.contains(endingOf(name)))
          .map((e) => e.key)
          .firstOrNull ??
      'file';

  /// Puts a file at the end of a page.
  Future<NotionFile> add(String page, List<int> bytes, String name) async {
    if (bytes.isEmpty) throw const IntegrationException('The file is empty');
    int? limit;
    try {
      limit = await api.fileLimit();
    } on RequestRefused {
      // Only a better message is lost.
    }
    if (limit != null && bytes.length > limit) {
      throw IntegrationException(
        'Your Notion workspace takes files up to ${limit >> 20} MB, and this '
        'one has ${(bytes.length / (1 << 20)).toStringAsFixed(1)} MB',
      );
    }
    final String upload;
    try {
      upload = await api.upload(bytes, name);
    } on RequestRefused catch (e) {
      if (e.status != 400 ||
          !RegExp(
            'extension|content.?type|mime|support',
            caseSensitive: false,
          ).hasMatch(e.message)) {
        rethrow;
      }
      final ending = endingOf(name);
      throw IntegrationException(
        ending.isEmpty
            ? 'Notion takes no files without an ending like .pdf'
            : 'Notion takes no .$ending files. Put it into a ZIP file first.',
      );
    }
    final kind = kindOf(name);
    final Json answer;
    try {
      answer = await api.call('PATCH', 'blocks/$page/children', {
        'children': [
          {
            'type': kind,
            kind: {
              'type': 'file_upload',
              'file_upload': {'id': upload},
            },
          },
        ],
      });
    } on RequestRefused catch (e) {
      if (!_isGone(e)) rethrow;
      throw const IntegrationException(
        'The row of this task was deleted in Notion, so it cannot hold a file',
      );
    }
    return NotionFile.of(
      name: name,
      page: page,
      block: ((answer['results'] as List).first as Map)['id'] as String,
    );
  }

  /// Where the file can be loaded from, for an hour. Null when it was deleted
  /// in Notion.
  Future<Uri?> addressOf(NotionFile file) async {
    final Json block;
    try {
      block = await api.call('GET', 'blocks/${file.block}');
    } on RequestRefused catch (e) {
      if (_isGone(e)) return null;
      rethrow;
    }
    if (block['in_trash'] == true || block['archived'] == true) return null;
    final content = block[block['type']];
    final hosted = content is Map
        ? content['file'] ?? content['external']
        : null;
    return hosted is Map ? Uri.tryParse('${hosted['url']}') : null;
  }

  /// Moves the file into the trash of Notion.
  Future<void> remove(NotionFile file) async {
    try {
      await api.call('DELETE', 'blocks/${file.block}');
    } on RequestRefused catch (e) {
      if (!_isGone(e)) rethrow;
    }
  }

  static bool _isGone(RequestRefused e) =>
      e.status == 404 || RegExp('archiv|trash').hasMatch(e.message);
}
