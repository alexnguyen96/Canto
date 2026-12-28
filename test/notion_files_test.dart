import 'package:canto/core/notion_file.dart';
import 'package:canto/data/storage_base.dart';
import 'package:canto/data/store.dart';
import 'package:canto/integrations/calendar_hub.dart';
import 'package:canto/integrations/event_store.dart';
import 'package:canto/integrations/integration_exception.dart';
import 'package:canto/integrations/notion.dart';
import 'package:canto/integrations/notion_files.dart';
import 'package:canto/services/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_google.dart';
import 'support/fake_notion.dart';

const _page = '0123456789abcdef0123456789abcdef';

void main() {
  late AppStore store;
  late FakeNotion notion;
  late NotionApi api;
  late NotionFiles files;
  setUp(() async {
    store = AppStore(
      storage: MemoryStorage(),
      autoSync: false,
      saveDelay: Duration.zero,
    );
    await store.load();
    store.startLocal();
    notion = FakeNotion()..pages[_page] = {'id': _page, 'properties': {}};
    api = NotionApi('t', client: notion.client, pause: Duration.zero);
    files = NotionFiles(store, api);
  });

  Matcher says(String text) => throwsA(
    isA<IntegrationException>().having((e) => e.message, '', contains(text)),
  );

  test('a comment keeps its text and the file apart', () {
    final file = NotionFile.of(
      name: 'Plan [v2].pdf',
      page: '01234567-89ab-cdef-0123-456789abcdef',
      block: 'b' * 32,
    );
    final comment = file.after('See page 3 ');
    expect(
      comment,
      'See page 3\n\n[Plan (v2).pdf](https://www.notion.so/$_page#${'b' * 32})',
    );
    final (text, found) = NotionFile.split(comment);
    expect(text, 'See page 3');
    expect(found!.name, 'Plan (v2).pdf');
    expect(found.address, file.address);
    expect(NotionFile.split(file.after('')).$1, '');

    // Other links stay part of the text.
    const other = 'Look at [this](https://www.notion.so/some-page)';
    expect(NotionFile.split(other), (other, null));
  });

  test('puts a file on the page, finds it again and deletes it', () async {
    final file = await files.add(_page, [1, 2, 3], 'photo.PNG');
    expect(file.name, 'photo.PNG');
    expect(file.page, _page);
    expect(notion.blocks[file.block]!['type'], 'image');
    expect('${await files.addressOf(file)}', 'https://files.example/upload0');
    await files.remove(file);
    expect(await files.addressOf(file), isNull);
    notion.blocks.clear();
    expect(await files.addressOf(file), isNull);
  });

  test('sends a large file in parts', () async {
    await files.add(_page, List.filled((20 << 20) + 5, 0), 'film.mp4');
    expect(notion.uploads['upload0'], hasLength(3));
  });

  test('starts over when the connection breaks', () async {
    await api.fileLimit();
    notion.cuts = 1;
    await files.add(_page, [1], 'a.txt');
    expect(notion.blocks, hasLength(1));
  });

  test('says what is wrong with a file', () async {
    notion.fileLimit = 5 << 20;
    await expectLater(
      files.add(_page, List.filled(6 << 20, 0), 'film.mp4'),
      says('up to 5 MB'),
    );
    await expectLater(files.add(_page, [1], 'art.psd'), says('no .psd files'));
    await expectLater(files.add(_page, [], 'a.txt'), says('empty'));
    await expectLater(files.add('gone', [1], 'a.txt'), says('was deleted'));
    expect(notion.blocks, isEmpty);
  });

  test('a new task gets its row before its file', () async {
    final events = EventStore(MemoryStorage(), saveDelay: Duration.zero);
    final secrets = MemorySecrets();
    final link = NotionLink(
      store,
      secrets,
      events,
      CalendarHub(store, secrets, events: events),
      open: (_) => api,
    );
    await link.connect('t');
    expect(link.keepsFiles, isFalse);
    await link.choose(const NotionSource('ds', 'Tasks'));
    // Without Todoist there is no other place for files.
    expect(link.keepsFiles, isTrue);

    final task = store.addTask(content: 'Report');
    final file = await link.addFile(task, [1, 2], 'report.pdf');
    expect(notion.title(file.page), 'Report');
    expect(notion.blocks[file.block]!['type'], 'pdf');
  });
}
