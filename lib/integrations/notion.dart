import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../core/vault.dart';
import '../data/store.dart';
import 'calendar_bridge.dart' show CalendarEvent, EventDraft;
import 'event_store.dart';
import 'integration_exception.dart';
import 'steady.dart';

class NotionSource {
  const NotionSource(this.id, this.name);
  final String id;
  final String name;
}

/// Notion had trouble with a request and may have carried it out or not.
class _Unsure extends IntegrationException {
  const _Unsure(super.message);
}

class NotionApi {
  NotionApi(this._token, {http.Client? client, this.pause = _defaultPause})
    : _client = client ?? http.Client();

  /// Notion allows about three requests per second.
  static const _defaultPause = Duration(milliseconds: 340);
  final Duration pause;
  final String _token;
  final http.Client _client;

  final _clock = Stopwatch()..start();
  Duration _next = Duration.zero;

  /// Waits until the next request may start. Several can be under way.
  Future<void> _turn() {
    final now = _clock.elapsed;
    final at = _next > now ? _next : now;
    _next = at + pause;
    return Future<void>.delayed(at - now);
  }

  /// About one second, then two, then four.
  Future<void> _rest(int attempt) =>
      Future<void>.delayed(pause * (3 << attempt));

  static bool _isPassing(Object e) => e is _Unsure || connectionLost(e);

  /// Tries again when the connection breaks, unless [once] is set.
  Future<Json> call(
    String method,
    String path, [
    Json? body,
    bool once = false,
  ]) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _ask(() {
          final request = http.Request(method, _address(path))
            ..headers['Content-Type'] = 'application/json';
          if (body != null) request.body = jsonEncode(body);
          return request;
        });
      } catch (e) {
        if (once || attempt >= 3 || !_isPassing(e)) rethrow;
        if (e is TimeoutException) attempt++;
        await _rest(attempt);
      }
    }
  }

  static Uri _address(String path) => Uri.https('api.notion.com', '/v1/$path');

  /// [make] is called for every attempt, since a request can be sent once.
  Future<Json> _ask(
    http.BaseRequest Function() make, [
    Duration limit = const Duration(seconds: 25),
  ]) async {
    for (var attempt = 0; ; attempt++) {
      await _turn();
      final request = make()
        ..headers.addAll({
          'Authorization': 'Bearer $_token',
          'Notion-Version': '2025-09-03',
        });
      final response = await answerTo(_client, request, limit);
      final status = response.statusCode;
      if (status == 429 && attempt < 4) {
        final wait = int.tryParse(response.headers['retry-after'] ?? '') ?? 2;
        final then = _clock.elapsed + pause * (3 * wait);
        if (then > _next) _next = then;
        continue;
      }
      Json data = const {};
      try {
        data = (jsonDecode(utf8.decode(response.bodyBytes)) as Map).cast();
      } catch (_) {
        // A page from a server in between instead of an answer from Notion.
        if (status < 300) throw const _Unsure('Notion gave no proper answer');
      }
      if (status < 300) return data;
      final message = switch (status) {
        401 => 'Notion does not accept this token',
        404 =>
          'Notion can’t find that database. Share it with your integration.',
        _ => 'Notion: ${data['message'] ?? status}',
      };
      // 409: something else was written at the same moment.
      if (status == 409 || status == 429 || status >= 500) {
        throw _Unsure(message);
      }
      throw status == 401
          ? IntegrationException(message)
          : RequestRefused(message, status);
    }
  }

  /// Adds a row and returns its id. When the connection breaks, Notion may
  /// have the row already, so it is looked up by [mark] before trying again.
  Future<String> create(String source, String mark, Json properties) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final page = await call('POST', 'pages', {
          'parent': {'type': 'data_source_id', 'data_source_id': source},
          'properties': properties,
        }, true);
        return page['id'] as String;
      } catch (e) {
        if (attempt >= 3 || !_isPassing(e)) rethrow;
      }
      await _rest(attempt);
      final found = await call('POST', 'data_sources/$source/query', {
        'page_size': 1,
        'filter': {
          'property': 'Todoist ID',
          'rich_text': {'equals': mark},
        },
      });
      final pages = found['results'] as List;
      if (pages.isNotEmpty) return (pages.first as Map)['id'] as String;
    }
  }

  /// The largest file the workspace takes, in bytes.
  Future<int?> fileLimit() async {
    final me = await call('GET', 'users/me');
    final limits = (me['bot'] as Map?)?['workspace_limits'] as Map?;
    return (limits?['max_file_upload_size_in_bytes'] as num?)?.toInt();
  }

  /// Larger files go in parts.
  static const _whole = 20 << 20;
  static const _part = 10 << 20;

  /// Sends a file and returns its ID. Notion drops it again unless it is put on
  /// a page within an hour, so after a broken connection it starts over.
  Future<String> upload(List<int> bytes, String name) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _upload(bytes, name);
      } catch (e) {
        if (attempt >= 2 || !_isPassing(e)) rethrow;
        await _rest(attempt);
      }
    }
  }

  Future<String> _upload(List<int> bytes, String name) async {
    final parts = bytes.length <= _whole ? 1 : (bytes.length / _part).ceil();
    final made = await call('POST', 'file_uploads', {
      'filename': name,
      if (parts > 1) ...{'mode': 'multi_part', 'number_of_parts': parts},
    });
    final id = made['id'] as String;
    for (var i = 0; i < parts; i++) {
      final piece = parts == 1
          ? bytes
          : bytes.sublist(i * _part, min((i + 1) * _part, bytes.length));
      await _ask(
        () => http.MultipartRequest('POST', _address('file_uploads/$id/send'))
          ..fields.addAll({if (parts > 1) 'part_number': '${i + 1}'})
          ..files.add(
            http.MultipartFile.fromBytes('file', piece, filename: name),
          ),
        const Duration(minutes: 3),
      );
    }
    if (parts > 1) await call('POST', 'file_uploads/$id/complete', {});
    return id;
  }

  Future<List<NotionSource>> sources() async {
    final data = await call('POST', 'search', {
      'filter': {'property': 'object', 'value': 'data_source'},
      'page_size': 100,
    });
    return [
      for (final raw in data['results'] as List)
        NotionSource(
          (raw as Map)['id'] as String,
          _plain(raw['title']).isEmpty ? 'Untitled' : _plain(raw['title']),
        ),
    ];
  }

  static String _plain(Object? rich) => rich is! List
      ? ''
      : rich.map((r) => (r as Map)['plain_text'] ?? '').join();
}

/// A row in the database: a task, or an event brought in from a calendar.
class _Row {
  const _Row({
    required this.title,
    required this.locked,
    this.start,
    this.end,
    this.timed = false,
    this.priority,
    this.labels = const [],
    required this.project,
  });

  _Row.task(Task t, String project, {required bool locked})
    : this(
        title: t.title,
        locked: locked,
        start: t.due?.date,
        end: t.due?.hasTime == true && t.durationMinutes != null ? t.end : null,
        timed: t.due?.hasTime ?? false,
        priority: t.priority,
        labels: t.labels,
        project: project,
      );

  _Row.event(CalendarEvent e, String calendar, {required bool locked})
    : this(
        title: e.title,
        locked: locked,
        start: e.start,
        end: e.end.isAfter(e.start) ? e.end : null,
        timed: !e.allDay,
        project: calendar,
      );

  final String title;

  /// Whether the text is encrypted with the user's key.
  final bool locked;
  final DateTime? start;

  /// Inclusive for whole days, like Notion shows it.
  final DateTime? end;
  final bool timed;

  /// Null for events, which have neither priority nor labels.
  final int? priority;
  final List<String> labels;
  final String project;

  int? get minutes => timed && start != null && end != null
      ? end!.difference(start!).inMinutes
      : null;

  String? _iso(DateTime? d) => d == null
      ? null
      : timed
      ? isoDateTime(d)
      : isoDate(d);

  /// As an event, of an hour unless it says otherwise. It must have a start.
  EventDraft draft({
    String? title,
    Duration length = const Duration(hours: 1),
    String notes = '',
  }) => (
    title: title ?? this.title,
    start: start!,
    end: end ?? (timed ? start!.add(length) : start!),
    allDay: !timed,
    notes: notes,
  );

  /// What both sides are compared by. Labels are not written when locked, so
  /// they are not compared either.
  String get print => jsonEncode([
    title,
    _iso(start),
    if (priority != null) ...[
      priority,
      locked ? const <String>[] : ([...labels]..sort()),
    ] else
      _iso(end),
    if (locked) 'locked',
  ]);
}

/// Two-way sync between the app and one Notion database.
class NotionBridge {
  NotionBridge(
    this.store,
    this.api, {
    this.events,
    this.addEvent,
    this.readsCalendar,
  });

  final AppStore store;
  final NotionApi api;

  /// Events brought in from calendars. They get rows of their own, unless the
  /// user switched that off.
  final EventStore? events;

  /// Makes an event for a row typed in Notion, in the calendar of that name if
  /// there is one, and returns its key. Null without a calendar to put it in.
  final Future<String> Function(EventDraft draft, String calendar)? addEvent;

  /// Whether this device has the events of a calendar from that calendar, so
  /// it needs none of its rows. Null while that is not known.
  final bool? Function(String source, String calendar)? readsCalendar;

  bool _stopped = false;

  /// Ends a run at its next request. Its links are not saved.
  void stop() => _stopped = true;

  static bool syncsEvents(AppStore store) =>
      store.setting<bool>('notion_events') ?? true;

  /// Rows that exist stay in Notion when this is switched off.
  static void setSyncsEvents(AppStore store, bool on) {
    store.setSetting('notion_events', on);
    // Read everything once, to find rows from an earlier time.
    if (on) _readAll(store);
  }

  static void _readAll(AppStore store) {
    final state = store.module('notion');
    if (state['source'] == null) return;
    store.saveModule('notion', {...state, 'full': null, 'unwanted': null});
  }

  /// Rows do not say which color their calendar has. The user can choose one,
  /// and until then every calendar gets one that stays the same.
  static int colorOf(AppStore store, String calendar) {
    final chosen = (store.setting<Map>('notion_colors') ?? const {})[calendar];
    if (todoistColors[chosen] case final color?) return color;
    final project = store.projects
        .where((p) => p.name.toLowerCase() == calendar.toLowerCase())
        .firstOrNull;
    if (todoistColors[project?.color] case final color?) return color;
    const names = [
      'blue',
      'orange',
      'green',
      'violet',
      'red',
      'teal',
      'magenta',
      'yellow',
      'grape',
      'mint_green',
    ];
    final sum = calendar.codeUnits.fold(7, (h, c) => (h * 31 + c) % 1000003);
    return todoistColors[names[sum % names.length]]!;
  }

  static void setColor(
    AppStore store,
    EventStore events,
    String calendar,
    String color,
  ) {
    store.setSetting('notion_colors', {
      ...?store.setting<Map>('notion_colors'),
      calendar: color,
    });
    events.colorLent(calendar, colorOf(store, calendar));
  }

  static const _properties = {
    'Due': {'date': <String, dynamic>{}},
    'Priority': {
      'select': {
        'options': [
          {'name': 'P1', 'color': 'red'},
          {'name': 'P2', 'color': 'orange'},
          {'name': 'P3', 'color': 'blue'},
          {'name': 'P4', 'color': 'gray'},
        ],
      },
    },
    'Done': {'checkbox': <String, dynamic>{}},
    'Project': {'rich_text': <String, dynamic>{}},
    'Labels': {'multi_select': <String, dynamic>{}},
    'Kind': {
      'select': {
        'options': [
          {'name': 'Task', 'color': 'default'},
          {'name': 'Event', 'color': 'purple'},
        ],
      },
    },
    'Todoist ID': {'rich_text': <String, dynamic>{}},
  };

  static const _eventMark = 'event:';

  /// How far ahead occurrences of repeating events get rows.
  static const _repeatsBack = 30;
  static const _repeatsAhead = 60;

  Json get _state => store.module('notion');
  String? get source => _state['source'] as String?;
  bool get _locks =>
      store.vault != null && store.setting<bool>('lock_notion') == true;

  /// Adds the columns Canto needs and leaves every other column alone.
  Future<void> connect(NotionSource choice) async {
    final title = await _prepare(choice.id);
    store.saveModule('notion', {
      'source': choice.id,
      'name': choice.name,
      'title': title,
      'columns': _properties.length,
      'links': <String, dynamic>{},
      'events': <String, dynamic>{},
    });
  }

  /// Returns the name of the title column.
  Future<String> _prepare(String id) async {
    final data = await api.call('GET', 'data_sources/$id');
    final existing = (data['properties'] as Map).cast<String, dynamic>();
    final title = existing.entries
        .firstWhere((e) => (e.value as Map)['type'] == 'title')
        .key;
    final missing = <String, dynamic>{};
    for (final e in _properties.entries) {
      final current = existing[e.key] as Map?;
      if (current == null) {
        missing[e.key] = e.value;
      } else if (current['type'] != e.value.keys.first) {
        throw IntegrationException(
          'The "${e.key}" column must be of type ${e.value.keys.first}',
        );
      }
    }
    if (missing.isNotEmpty) {
      await api.call('PATCH', 'data_sources/$id', {'properties': missing});
    }
    return title;
  }

  void disconnect() => store.saveModule('notion', <String, dynamic>{});

  /// Events deleted from the app on purpose keep their rows in Notion. With
  /// [unwanted], rows from that source do not bring them back.
  static void forgetEvents(
    AppStore store,
    Set<String> keys, {
    String? unwanted,
  }) {
    final state = store.module('notion');
    final links = state['events'];
    if (links is! Map) return;
    store.saveModule('notion', {
      ...state,
      if (unwanted != null)
        'unwanted': [...?(state['unwanted'] as List?), unwanted],
      // The same events may come back, and then belong to these rows again.
      'orphans': true,
      'events': {
        for (final e in links.entries)
          if (!keys.contains(e.key)) e.key: e.value,
      },
    });
  }

  /// A backup can come from another device. Its links to events that are not
  /// here do not mean that these events were deleted.
  static void restored(AppStore store, EventStore events) {
    final links = store.module('notion')['events'];
    if (links is! Map) return;
    forgetEvents(store, {
      for (final key in links.keys)
        if (events.event('$key') == null) '$key',
    });
    _readAll(store);
  }

  String _text(String value, String field, {required bool lock}) {
    if (value.isEmpty) return value;
    if (lock) return store.vault!.seal(value, 'notion.$field');
    // Notion takes 2000 characters per piece of text.
    return value.length > 1900 ? value.substring(0, 1900) : value;
  }

  Json _toNotion(_Row row, String titleKey, String mark, {bool? done}) {
    List<Json> rich(String value) => [
      // A locked text is longer, so it may need several pieces.
      for (var i = 0; i < value.length; i += 1900)
        {
          'text': {
            'content': value.substring(
              i,
              i + 1900 > value.length ? value.length : i + 1900,
            ),
          },
        },
    ];
    String at(DateTime d) =>
        row.timed ? d.toUtc().toIso8601String() : isoDate(d);
    return {
      titleKey: {'title': rich(_text(row.title, 'title', lock: row.locked))},
      'Due': {
        'date': row.start == null
            ? null
            : {
                'start': at(row.start!),
                if (row.end != null) 'end': at(row.end!),
              },
      },
      if (row.priority != null) ...{
        'Priority': {
          'select': {'name': 'P${row.priority}'},
        },
        'Labels': {
          'multi_select': [
            if (!row.locked)
              for (final l in row.labels) {'name': l.replaceAll(',', ' ')},
          ],
        },
      },
      'Done': {'checkbox': ?done},
      'Project': {
        'rich_text': rich(_text(row.project, 'project', lock: row.locked)),
      },
      'Kind': {
        'select': {'name': row.priority == null ? 'Event' : 'Task'},
      },
      'Todoist ID': {'rich_text': rich(mark)},
    }..removeWhere((_, v) => v is Map && v.isEmpty);
  }

  /// The key of an event typed in Notion, which has no calendar anywhere yet.
  static String _typedKey(String page) => '${EventStore.notion}/typed/$page';

  /// Runs one pass. [onRead] reports how many rows were read so far, and
  /// [onProgress] finished and total new pages.
  Future<({int sent, int received})> run({
    void Function(int rows)? onRead,
    void Function(int done, int total)? onProgress,
  }) async {
    final id = source;
    if (id == null || store.shutCount > 0) return (sent: 0, received: 0);
    final generation = store.generation;
    void check() {
      if (_stopped || store.generation != generation) {
        throw const SyncStopped();
      }
    }

    var titleKey = _state['title'] as String;
    if (_state['columns'] != _properties.length) {
      // A column was added to the app after this database was connected.
      titleKey = await _prepare(id);
      check();
    }

    Map<String, Json> read(String key, String Function(String) resolve) => {
      for (final e in ((_state[key] as Map?) ?? const {}).entries)
        resolve('${e.key}'): {...(e.value as Map).cast<String, dynamic>()},
    };
    final links = read('links', store.resolve);
    final eventLinks = read('events', (k) => k);
    void remap(String from, String to) {
      final link = links.remove(from);
      if (link != null) links[to] = link;
    }

    final locked = _locks;
    final withEvents = syncsEvents(store);
    final eventRows = withEvents ? events : null;
    // Switching it off also ends the adding of rows that is under way.
    bool wantsEvents() => eventRows != null && syncsEvents(store);

    /// The events that should have a row and have none.
    List<CalendarEvent> rowless() {
      final from = addDays(store.today, -_repeatsBack);
      final until = addDays(store.today, _repeatsAhead);
      return [
        for (final e in eventRows?.all ?? const <CalendarEvent>[])
          if (!eventLinks.containsKey(e.key) &&
              !eventRows!.isLent(e.key!) &&
              (!e.isRepeating ||
                  !e.start.isBefore(from) && e.start.isBefore(until)))
            e,
      ];
    }

    // Reading a large database takes long, so most runs only ask for what
    // changed. Once a day everything is read, which shows removed rows. Events
    // that are only here because of their rows follow these more closely.
    final now = DateTime.now();
    final lastFull = DateTime.tryParse('${_state['full']}');
    final lastRun = DateTime.tryParse('${_state['read']}');
    final isFull =
        lastRun == null ||
        lastFull == null ||
        now.difference(lastFull).inHours >=
            (eventRows?.lent.isEmpty ?? true ? 24 : 1) ||
        // Older versions passed over the rows of other devices.
        eventRows != null && _state['lends'] != true ||
        _state['orphans'] == true && rowless().isNotEmpty;
    final pages = <String, _Page>{};
    final unwanted = {...?(_state['unwanted'] as List?)};
    var sent = 0;
    var received = 0;
    var created = 0;
    var unsure = false;
    Json linkTo(_Page page) => {
      'page': page.id,
      'print': page.row.print,
      if (page.row.locked) 'locked': true,
    };

    /// What events that this device has on its own look like in Notion. Their
    /// rows may be from another device, under another key.
    late final here = {
      for (final e in eventRows?.all ?? const <CalendarEvent>[])
        if (!eventRows!.isLent(e.key!))
          for (final locked in [false, true])
            _Row.event(e, '', locked: locked).print,
    };

    /// Brings in the events other devices put into Notion.
    void borrow(Iterable<_Page> rows) {
      if (eventRows == null) return;
      final found =
          <({String key, String calendar, int color, EventDraft draft})>[];
      for (final page in rows) {
        final mark = page.mark;
        final row = page.row;
        if (!page.readable || page.done) continue;
        if (row.title.isEmpty || row.start == null) continue;
        final String key;
        if (mark == null) {
          // Where there is a calendar for new events, it goes in there.
          if (!page.isEvent || addEvent != null) continue;
          key = _typedKey(page.id);
        } else {
          if (!mark.startsWith(_eventMark)) continue;
          key = mark.substring(_eventMark.length);
          final source = key.split('/').first;
          if (unwanted.contains(source) || here.contains(row.print)) continue;
          if (readsCalendar case final reads?) {
            final own = reads(source, page.project);
            if (own == null) unsure = true;
            if (own != false) continue;
          }
        }
        if (eventRows.event(key) != null || eventLinks.containsKey(key)) {
          continue;
        }
        found.add((
          key: key,
          calendar: page.project,
          color: colorOf(store, page.project),
          // Only an event typed there has no end yet.
          draft: mark == null ? row.draft() : row.draft(length: Duration.zero),
        ));
        eventLinks[key] = linkTo(page);
        received++;
      }
      eventRows.lend(found);
    }

    String? cursor;
    do {
      final data = await api.call('POST', 'data_sources/$id/query', {
        'page_size': 100,
        'start_cursor': ?cursor,
        // What lies ahead first, since a first run can take minutes.
        if (isFull)
          'sorts': [
            {'property': 'Due', 'direction': 'descending'},
          ],
        if (!isFull)
          'filter': {
            'timestamp': 'last_edited_time',
            'last_edited_time': {
              // Notion rounds to whole minutes.
              'on_or_after': lastRun
                  .toUtc()
                  .subtract(const Duration(minutes: 3))
                  .toIso8601String(),
            },
          },
      });
      check();
      final batch = [
        for (final raw in data['results'] as List)
          _Page((raw as Map).cast(), titleKey, store.vault),
      ];
      final known = {
        for (final l in links.values) l['page'],
        for (final l in eventLinks.values) l['page'],
      };
      for (final page in batch) {
        pages[page.id] = page;
        // Recover links after a reinstall instead of duplicating every page.
        final typed = _typedKey(page.id);
        if (eventRows?.event(typed) != null) {
          eventLinks.putIfAbsent(typed, () => linkTo(page));
          continue;
        }
        final mark = page.mark;
        if (mark == null) continue;
        if (mark.startsWith(_eventMark)) {
          final key = mark.substring(_eventMark.length);
          if (eventRows?.event(key) != null) {
            eventLinks.putIfAbsent(key, () => linkTo(page));
          }
        } else if (store.task(mark) case final task?) {
          links.putIfAbsent(
            task.id,
            () => {'page': page.id, 'print': page.row.print},
          );
        }
      }
      borrow(batch.where((p) => !known.contains(p.id)));
      if (isFull) onRead?.call(pages.length);
      cursor = data['next_cursor'] as String?;
    } while (cursor != null);

    void save({bool finished = false}) {
      if (_stopped || store.generation != generation) return;
      final isComplete = finished && isFull && syncsEvents(store) == withEvents;
      store.saveModule('notion', {
        ..._state,
        'title': titleKey,
        'columns': _properties.length,
        'links': links,
        'events': eventLinks,
        if (finished) 'read': now.toIso8601String(),
        if (isComplete) 'full': now.toIso8601String(),
        if (isComplete && withEvents && !unsure) 'lends': true,
      });
    }

    /// Writes a page. False when it no longer exists.
    Future<bool> patch(String page, Json body) async {
      check();
      try {
        await api.call('PATCH', 'pages/$page', body);
        return true;
      } on RequestRefused catch (e) {
        // Deleted pages are archived, and those cannot be edited.
        final gone =
            e.status == 404 || RegExp('archiv|trash').hasMatch(e.message);
        if (!gone) rethrow;
        return false;
      }
    }

    /// The page of a link, or null when nothing was changed or it was removed.
    _Page? pageOf(Json link) {
      final page = pages[link['page']];
      if (page == null && isFull) link['page'] = null;
      return page;
    }

    store.remapListeners.add(remap);
    try {
      _Row row(Task t) => _Row.task(
        t,
        store.project(t.projectId)?.name ?? 'Inbox',
        locked: locked,
      );
      _Row eventRow(String key) => _Row.event(
        eventRows!.event(key)!,
        eventRows.calendarName(key),
        // Lent ones stay as the other device wants them.
        locked: eventRows.isLent(key)
            ? (eventLinks[key] ?? const {})['locked'] == true
            : locked,
      );

      for (final e in links.entries.toList()) {
        check();
        final link = e.value;
        final page = pageOf(link);
        // Removed in Notion: stop following it, keep the task.
        if (link['page'] == null) continue;
        final pageId = link['page'] as String;
        final t = store.task(e.key);
        if (t == null) {
          // Taken off this device, which does not finish it.
          if (link['away'] == true) continue;
          if (page?.done != true) {
            await patch(pageId, {
              'properties': {
                'Done': {'checkbox': true},
              },
            });
            sent++;
          }
          links.removeWhere((_, l) => identical(l, link));
          continue;
        }
        link.remove('away');
        if (page?.done == true) {
          store.completeTask(t.id);
          received++;
          final after = store.task(t.id);
          if (after == null) {
            links.removeWhere((_, l) => identical(l, link));
          } else {
            // Repeating: show the next occurrence as open again.
            await patch(pageId, {
              'properties': _toNotion(row(after), titleKey, t.id, done: false),
            });
            link['print'] = row(after).print;
          }
          continue;
        }
        final mine = row(t).print;
        if (mine != link['print']) {
          final kept = await patch(pageId, {
            'properties': _toNotion(row(t), titleKey, t.id, done: false),
          });
          link['print'] = mine;
          if (!kept) link['page'] = null;
          sent++;
        } else if (page != null &&
            page.readable &&
            page.row.print != link['print']) {
          final theirs = page.row;
          store.updateTask(t.id, {
            if (theirs.title.isNotEmpty)
              'content': '${t.isUncompletable ? '* ' : ''}${theirs.title}',
            'priority': theirs.priority,
            if (!locked) 'labels': theirs.labels,
            if (theirs.start == null) 'due': null,
          });
          if (theirs.start != null) {
            store.reschedule(
              t.id,
              theirs.start!,
              withTime: theirs.timed,
              minutes: theirs.minutes,
            );
          }
          // Text typed there in the open is locked on the next run.
          link['print'] = theirs.locked == locked
              ? row(store.task(t.id)!).print
              : theirs.print;
          received++;
        }
      }

      final trashed = <String>{};
      if (eventRows != null) {
        for (final e in eventLinks.entries.toList()) {
          check();
          final link = e.value;
          final page = pageOf(link);
          if (eventRows.isLent(e.key)) {
            final source = e.key.split('/').first;
            final own =
                isFull &&
                source != EventStore.notion &&
                readsCalendar?.call(source, eventRows.calendarName(e.key)) ==
                    true;
            if (link['page'] == null || own) {
              eventRows.giveBack([e.key]);
              eventLinks.remove(e.key);
              continue;
            }
          }
          if (link['page'] == null) continue;
          final pageId = link['page'] as String;
          final event = eventRows.event(e.key);
          if (event == null) {
            // Deleted in the calendar or in the app.
            await patch(pageId, {'in_trash': true});
            trashed.add(pageId);
            eventLinks.remove(e.key);
            sent++;
            continue;
          }
          if (eventRows.isLent(e.key)) {
            // Without the key it can be shown and not written.
            if (link['locked'] == true && store.vault == null) continue;
            final mine = eventRow(e.key);
            final theirs = page?.row;
            if (mine.print != link['print']) {
              // The key and the calendar are for the device they came from.
              final kept = await patch(pageId, {
                'properties': _toNotion(mine, titleKey, '')
                  ..remove('Todoist ID')
                  ..remove('Project'),
              });
              link['print'] = mine.print;
              if (kept) {
                eventRows.settled(e.key, sent: event.draft);
              } else {
                link['page'] = null;
              }
              sent++;
            } else if (theirs != null &&
                page!.readable &&
                theirs.title.isNotEmpty &&
                theirs.start != null &&
                (theirs.print != link['print'] ||
                    page.project != eventRows.calendarName(e.key))) {
              eventRows.lend([
                (
                  key: e.key,
                  calendar: page.project,
                  color: colorOf(store, page.project),
                  draft: theirs.draft(
                    length: event.end.difference(event.start),
                    notes: event.notes,
                  ),
                ),
              ]);
              link['locked'] = theirs.locked;
              link['print'] = eventRow(e.key).print;
              received++;
            }
            continue;
          }
          final mine = eventRow(e.key);
          final theirs = page?.row;
          final edited =
              page != null && page.readable && theirs!.print != link['print'];
          if (edited && mine.print == link['print'] && event.writable) {
            final title = theirs.title.isEmpty ? event.title : theirs.title;
            final dated = theirs.start != null;
            final EventDraft next = dated
                ? theirs.draft(
                    title: title,
                    length: event.allDay
                        ? const Duration(hours: 1)
                        : event.end.difference(event.start),
                    notes: event.notes,
                  )
                : (
                    title: title,
                    start: event.start,
                    end: event.end,
                    allDay: event.allDay,
                    notes: event.notes,
                  );
            eventRows.edit(e.key, next);
            // An event cannot be without a date, so the next run restores it.
            link['print'] = dated && theirs.locked == locked
                ? eventRow(e.key).print
                : theirs.print;
            received++;
          } else if (edited || mine.print != link['print']) {
            final kept = await patch(pageId, {
              'properties': _toNotion(mine, titleKey, '$_eventMark${e.key}'),
            });
            link['print'] = mine.print;
            if (!kept) link['page'] = null;
            sent++;
          }
        }
      }

      if (isFull && eventRows != null) {
        // From another database, or from before its links were lost.
        eventRows.giveBack(
          eventRows.lent.where((key) => !eventLinks.containsKey(key)),
        );
      }

      // New rows typed in Notion become tasks, or events if they say so.
      final linked = {
        for (final l in links.values) l['page'],
        for (final l in eventLinks.values) l['page'],
      };
      // After connecting again, a row may belong to a task that is here.
      final twins = {
        for (final t in store.tasks)
          if (!links.containsKey(t.id))
            for (final locked in [false, true])
              _Row.task(t, '', locked: locked).print: t.id,
      };
      // An event can come back under another key, such as when its calendar is
      // connected another way.
      final eventTwins = <String, List<String>>{};
      for (final e in eventRows?.all ?? const <CalendarEvent>[]) {
        if (eventLinks.containsKey(e.key)) continue;
        for (final locked in [false, true]) {
          final print = _Row.event(e, '', locked: locked).print;
          (eventTwins[print] ??= []).add(e.key!);
        }
      }
      // One item that a service refuses must not hold up all the others.
      Object? problem;
      var readAgain = false;
      for (final page in pages.values) {
        if (linked.contains(page.id) || trashed.contains(page.id)) continue;
        if (page.done || !page.readable) continue;
        final theirs = page.row;
        final mark = page.mark;
        if (theirs.title.isEmpty) continue;
        if (mark?.startsWith(_eventMark) ?? false) {
          if (eventTwins[theirs.print] case final keys? when keys.isNotEmpty) {
            eventLinks[keys.removeLast()] = {
              'page': page.id,
              'print': theirs.print,
            };
          }
          continue;
        }
        final twin = twins.remove(theirs.print);
        if (twin != null && !links.containsKey(twin)) {
          links[twin] = {'page': page.id, 'print': theirs.print};
          continue;
        }
        if (mark != null) continue;
        check();
        if (page.isEvent && addEvent != null && wantsEvents()) {
          if (theirs.start == null) continue;
          final String key;
          try {
            key = await addEvent!(theirs.draft(), page.project);
          } catch (e) {
            problem = e;
            readAgain = true;
            continue;
          }
          final mine = eventRow(key);
          // Without a print the row is written again if this stops here.
          final link = eventLinks[key] = {'page': page.id, 'print': ''};
          await patch(page.id, {
            'properties': _toNotion(mine, titleKey, '$_eventMark$key'),
          });
          link['print'] = mine.print;
          received++;
          continue;
        }
        final task = store.addTask(
          content: theirs.title,
          priority: theirs.priority ?? 4,
          labels: theirs.labels,
        );
        if (theirs.start != null) {
          store.reschedule(
            task,
            theirs.start!,
            withTime: theirs.timed,
            minutes: theirs.minutes,
          );
        }
        links[task] = {
          'page': page.id,
          'print': theirs.locked == locked
              ? row(store.task(task)!).print
              : theirs.print,
        };
        received++;
      }

      Future<Json> make(_Row row, String mark) async {
        check();
        final page = await api.create(
          id,
          mark,
          _toNotion(row, titleKey, mark, done: false),
        );
        sent++;
        return {'page': page, 'print': row.print};
      }

      Future<void> addRowOf(String task) async {
        final t = store.task(task);
        if (t == null || links.containsKey(t.id)) return;
        final link = await make(row(t), t.id);
        links[store.resolve(t.id)] = link;
      }

      Future<void> addRowOfEvent(String key) async {
        if (!wantsEvents() || eventRows!.event(key) == null) return;
        eventLinks[key] = await make(eventRow(key), '$_eventMark$key');
      }

      // What comes next first, then the past backwards.
      final fresh = rowless()
        ..sort((a, b) {
          final (pastA, pastB) = (
            a.end.isBefore(store.today),
            b.end.isBefore(store.today),
          );
          if (pastA != pastB) return pastA ? 1 : -1;
          return pastA
              ? b.start.compareTo(a.start)
              : a.start.compareTo(b.start);
        });
      final jobs = [
        for (final t in store.tasks)
          if (!links.containsKey(t.id)) () => addRowOf(t.id),
        for (final e in fresh) () => addRowOfEvent(e.key!),
      ];
      // Notion answers slower than it accepts requests, so three go at once.
      var next = 0;
      var failed = false;
      var refused = 0;
      Future<void> work() async {
        while (!failed && next < jobs.length) {
          try {
            await jobs[next++]();
          } on RequestRefused catch (e) {
            problem = e;
            if (e.status != 400 || ++refused > 5) {
              failed = true;
              rethrow;
            }
          } catch (_) {
            failed = true;
            rethrow;
          }
          onProgress?.call(++created, jobs.length);
          // iOS can end the app at any time during a long first run.
          if (created % 25 == 0) save();
        }
      }

      await Future.wait([for (var i = 0; i < 3; i++) work()]);
      check();
      if (isFull && eventRows != null) {
        final kept = {for (final l in eventLinks.values) l['page']};
        store.saveModule('notion', {
          ..._state,
          'orphans': pages.values.any(
            (p) =>
                (p.mark?.startsWith(_eventMark) ?? false) &&
                !kept.contains(p.id),
          ),
        });
      }
      save(finished: !readAgain);
      if (problem != null) throw problem!;
    } catch (_) {
      // Links made before a failure must be kept, or rows would double.
      save();
      rethrow;
    } finally {
      store.remapListeners.remove(remap);
    }
    return (sent: sent, received: received);
  }
}

class _Page {
  _Page(this.raw, String titleKey, Vault? vault)
    : _vault = vault,
      _p = (raw['properties'] as Map).cast<String, dynamic>() {
    final text = NotionApi._plain((_p[titleKey] as Map?)?['title']).trim();
    final locked = Vault.isSealed(text);
    final title = locked ? vault?.open(text, 'notion.title') : text;
    readable = title != null;
    final date = (_p['Due'] as Map?)?['date'] as Map?;
    final start = date?['start'] as String?;
    final timed = start != null && start.length > 10;
    DateTime? at(Object? value) {
      final d = DateTime.tryParse('$value');
      return d == null
          ? null
          : timed
          ? d.toLocal()
          : dateOnly(d);
    }

    final from = at(start);
    final to = at(date?['end']);
    final forEvent = mark?.startsWith(NotionBridge._eventMark) ?? isEvent;
    row = _Row(
      title: title ?? '',
      locked: locked,
      start: from,
      end: from != null && to != null && to.isAfter(from) ? to : null,
      timed: timed,
      priority: forEvent ? null : _priority,
      labels: [
        for (final o
            in (_p['Labels'] as Map?)?['multi_select'] as List? ?? const [])
          (o as Map)['name'] as String,
      ],
      project: '',
    );
  }

  final Json raw;
  final Vault? _vault;
  final Json _p;
  late final _Row row;

  /// False when the text is locked with another key.
  late final bool readable;

  String get id => raw['id'] as String;
  bool get isEvent =>
      ((_p['Kind'] as Map?)?['select'] as Map?)?['name'] == 'Event';
  late final String project = () {
    final text = NotionApi._plain((_p['Project'] as Map?)?['rich_text']);
    return Vault.isSealed(text)
        ? _vault?.open(text, 'notion.project') ?? ''
        : text;
  }();
  bool get done => (_p['Done'] as Map?)?['checkbox'] == true;
  int get _priority {
    final name = ((_p['Priority'] as Map?)?['select'] as Map?)?['name'];
    return const {'P1': 1, 'P2': 2, 'P3': 3}[name] ?? 4;
  }

  /// What the row was made from: a task id, or an event key.
  String? get mark {
    final text = NotionApi._plain((_p['Todoist ID'] as Map?)?['rich_text']);
    return text.isEmpty ? null : text;
  }
}
