import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../core/text.dart';
import '../servers/api.dart';
import '../servers/audiobookshelf.dart';
import '../servers/bookorbit.dart';
import '../servers/server.dart';
import 'downloads.dart';
import 'files.dart';
import 'saver.dart';
import 'secrets.dart';
import 'settings.dart';
import 'storage.dart';

/// The shelf with books to read later, which only exists on this device.
const wantShelf = 'want';

/// Every book, from every server and from this device, and what the user did
/// with it. All of it works offline; what the servers have not heard yet waits.
class Library extends ChangeNotifier {
  Library({
    required this.storage,
    required this.secrets,
    required this.client,
    required this.files,
    required this.settings,
    required this.downloads,
  });

  final Storage storage;
  final SecretStore secrets;
  final http.Client client;
  final LocalFiles files;
  final Settings settings;
  final Downloads downloads;

  List<Account> accounts = [];
  final servers = <String, BookServer>{};
  final _books = <String, Map<String, Book>>{};
  final _places = <String, Place>{};
  List<Shelf> shelves = [
    const Shelf(id: wantShelf, name: 'Want to Read', books: []),
  ];
  final _marks = <String, List<Mark>>{};

  /// Seconds read and heard on a day, by `2026-03-14`.
  final _days = <String, int>{};

  /// Books whose place a server has not heard yet, and whose finished mark.
  final _unsent = <String>{};
  final _unsentFinished = <String>{};

  /// Marks to add, change or remove once the server answers again.
  List<Json> _outbox = [];

  final syncing = <String>{};
  final problems = <String, String>{};

  late final _account = Saver(storage, 'accounts', () => accounts);
  late final _state = Saver(
    storage,
    'state',
    () => {
      'places': _places,
      'shelves': shelves,
      'marks': _marks,
      'days': _days,
      'unsent': _unsent.toList(),
      'finished': _unsentFinished.toList(),
      'outbox': _outbox,
    },
  );

  // Reading

  Iterable<Book> get books => _books.values.expand((b) => b.values);
  int get length => _books.values.fold(0, (n, b) => n + b.length);
  Book? book(String id) =>
      _books[id.substring(0, id.indexOf(':').clamp(0, id.length))]?[id];
  Place? place(String id) => _places[id];
  List<Mark> marks(String book) => _marks[book] ?? const [];
  bool get hasServer => accounts.any((a) => a.kind != ServerKind.device);
  BookServer? serverOf(Book b) => servers[b.account];

  CoverSource? cover(Book b, {bool large = false}) =>
      b.account == Account.device.id
      ? b.cover == null
            ? null
            : CoverSource('device-${b.remote}', 'file:art/${b.cover}')
      : serverOf(b)?.cover(b, large: large);

  /// Started and not finished, the latest first.
  List<Book> get current {
    final open = [
      for (final e in _places.entries)
        if (e.value.started && !e.value.finished) ?book(e.key),
    ];
    return open..sort(
      (a, b) => _places[b.id]!.updated.compareTo(_places[a.id]!.updated),
    );
  }

  List<Book> get finished => [
    for (final e in _places.entries)
      if (e.value.finished) ?book(e.key),
  ]..sort((a, b) => _finishedAt(b).compareTo(_finishedAt(a)));

  DateTime _finishedAt(Book b) =>
      _places[b.id]!.finishedAt ?? _places[b.id]!.updated;

  List<Book> finishedIn(int year) => [
    for (final b in finished)
      if (_places[b.id]!.finishedAt?.year == year) b,
  ];

  List<Book> on(Shelf s) => [for (final id in s.books) ?book(id)];
  bool isOn(String shelf, Book b) =>
      shelves.any((s) => s.id == shelf && s.books.contains(b.id));

  List<Book> inSeries(String series) =>
      [
        for (final b in books)
          if (b.series == series) b,
      ]..sort(
        (a, b) => (double.tryParse(a.seriesIndex) ?? 1e9).compareTo(
          double.tryParse(b.seriesIndex) ?? 1e9,
        ),
      );

  List<Book> by(String author) => [
    for (final b in books)
      if (b.author == author) b,
  ];

  /// [list] as the user wants it sorted.
  List<Book> sorted(Iterable<Book> list, [BookSort? by]) {
    final out = list.toList();
    final never = DateTime(1970);
    DateTime touched(Book b) {
      final at = _places[b.id]?.updated ?? never;
      return at.isAfter(b.added) ? at : b.added;
    }

    switch (by ?? settings.sort) {
      case BookSort.recent:
        out.sort((a, b) => touched(b).compareTo(touched(a)));
      case BookSort.added:
        out.sort((a, b) => b.added.compareTo(a.added));
      case BookSort.title:
        final keys = {for (final b in out) b: sortTitle(b.title)};
        out.sort((a, b) => keys[a]!.compareTo(keys[b]!));
      case BookSort.author:
        final keys = {
          for (final b in out)
            b:
                '${fold(b.author.split(',').first.split(' ').last)} '
                '${fold(b.author)} ${sortTitle(b.title)}',
        };
        out.sort((a, b) => keys[a]!.compareTo(keys[b]!));
      case BookSort.series:
        final keys = {
          for (final b in out)
            b: b.series.isEmpty
                ? '~${sortTitle(b.title)}'
                : '${sortTitle(b.series)} ${b.seriesIndex.padLeft(8, '0')}',
        };
        out.sort((a, b) => keys[a]!.compareTo(keys[b]!));
    }
    return out;
  }

  static String _day(DateTime d) =>
      '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

  Duration spentOn(DateTime day) => Duration(seconds: _days[_day(day)] ?? 0);

  /// Days in a row that met the goal, up to today.
  int get streak {
    final goal = settings.dayGoal * 60;
    var at = DateTime.now(), n = 0;
    // Today may still be short of it.
    if ((_days[_day(at)] ?? 0) < goal) {
      at = DateTime(at.year, at.month, at.day - 1);
    }
    while ((_days[_day(at)] ?? 0) >= goal && goal > 0) {
      n++;
      at = DateTime(at.year, at.month, at.day - 1);
    }
    return n;
  }

  // Loading and signing in

  Future<void> load() async {
    final list = await storage.read('accounts');
    if (list != null) {
      accounts = [
        for (final a in jsonDecode(list) as List) Account.fromJson(a as Json),
      ];
    }
    if (!accounts.any((a) => a.kind == ServerKind.device)) {
      accounts = [...accounts, Account.device];
    }
    final state = await storage.read('state');
    if (state != null) {
      final j = jsonDecode(state) as Json;
      (j['places'] as Json).forEach(
        (k, v) => _places[k] = Place.fromJson(v as Json),
      );
      shelves = [
        for (final s in j['shelves'] as List) Shelf.fromJson(s as Json),
      ];
      (j['marks'] as Json).forEach(
        (k, v) =>
            _marks[k] = [for (final m in v as List) Mark.fromJson(m as Json)],
      );
      _days.addAll((j['days'] as Json).cast<String, int>());
      _unsent.addAll((j['unsent'] as List).cast<String>());
      _unsentFinished.addAll((j['finished'] as List).cast<String>());
      _outbox = (j['outbox'] as List).cast<Json>().toList();
    }
    for (final a in accounts) {
      final text = await storage.read('books-${a.id}');
      _books[a.id] = {
        if (text != null)
          for (final j in jsonDecode(text) as List)
            '${a.id}:${(j as Json)['r']}': Book.fromJson(j),
      };
      if (a.kind == ServerKind.device) continue;
      final session = await secrets.read('session-${a.id}');
      if (session == null) {
        problems[a.id] = 'Signed out';
      } else {
        _open(a, Session.fromJson(jsonDecode(session) as Json));
      }
    }
    notifyListeners();
  }

  void _open(Account a, Session session) {
    Future<void> keep(Session s) =>
        secrets.write('session-${a.id}', jsonEncode(s));
    servers[a.id] = a.kind == ServerKind.audiobookshelf
        ? Audiobookshelf(
            a,
            client,
            session,
            onSession: keep,
            device: settings.device(newId),
          )
        : BookOrbit(a, client, session, onSession: keep);
  }

  /// Signs in, or in again. An empty [user] means that [password] is an API key.
  Future<Account> signIn(
    ServerKind kind,
    String address,
    String user,
    String password,
  ) async {
    final url = cleanAddress(address);
    final (name, session) = await (kind == ServerKind.audiobookshelf
        ? Audiobookshelf.signIn(client, url, user.trim(), password)
        : BookOrbit.signIn(client, url, user.trim(), password));
    final same = accounts
        .where((a) => a.kind == kind && a.url == url && a.user == name)
        .firstOrNull;
    final account =
        same ??
        Account(id: newId().substring(0, 8), kind: kind, url: url, user: name);
    if (same == null) accounts = [account, ...accounts];
    await secrets.write('session-${account.id}', jsonEncode(session));
    _books.putIfAbsent(account.id, () => {});
    problems.remove(account.id);
    _open(account, session);
    await _account.now();
    notifyListeners();
    unawaited(sync(only: account.id));
    return account;
  }

  /// Forgets a server and everything that came from it.
  Future<void> signOut(Account a) async {
    accounts = [
      for (final b in accounts)
        if (b.id != a.id) b,
    ];
    servers.remove(a.id);
    problems.remove(a.id);
    final gone = _books.remove(a.id)?.keys.toSet() ?? {};
    _places.removeWhere((k, _) => gone.contains(k));
    _marks.removeWhere((k, _) => gone.contains(k));
    _unsent.removeAll(gone);
    _unsentFinished.removeAll(gone);
    _outbox.removeWhere((o) => gone.contains(o['book']));
    shelves = [
      for (final s in shelves)
        if (s.account != a.id)
          s.copyWith(books: s.books.where((b) => !gone.contains(b)).toList()),
    ];
    notifyListeners();
    await secrets.write('session-${a.id}', null);
    await storage.delete('books-${a.id}');
    for (final id in gone) {
      await downloads.remove('text:$id');
      await downloads.remove('audio:$id');
    }
    await _account.now();
    await _state.now();
  }

  Future<void> hide(Account a, String library, bool hidden) async {
    final next = a.copyWith(
      hidden: hidden
          ? {...a.hidden, library}
          : ({...a.hidden}..remove(library)),
    );
    accounts = [for (final b in accounts) b.id == a.id ? next : b];
    servers[a.id]?.account = next;
    await _account.now();
    notifyListeners();
    await sync(only: a.id);
  }

  // Keeping up with the servers

  /// Asks every server for its books and places, after telling it what it
  /// missed.
  Future<void> sync({String? only}) async {
    await flushUnsent();
    await Future.wait([
      for (final s in servers.values)
        if ((only == null || only == s.account.id) && syncing.add(s.account.id))
          _syncOne(s),
    ]);
  }

  Future<void> _syncOne(BookServer s) async {
    final id = s.account.id, started = DateTime.now();
    notifyListeners();
    try {
      final first = _books[id]?.isEmpty ?? true;
      final all = await s.books(
        // A first look fills as it arrives. Later ones replace all at once.
        onSome: first ? (some) => _take(id, some, started) : null,
      );
      if (!servers.containsKey(id)) return; // signed out meanwhile
      _take(id, all, started);
      await storage.write('books-$id', jsonEncode(all.books));
      final theirs = await s.shelves();
      shelves = [
        for (final s in shelves)
          if (s.account != id) s,
        ...theirs,
      ];
      problems.remove(id);
      _state.soon();
    } on ServerException catch (e) {
      problems[id] = e.isSignedOut
          ? 'The sign-in ran out. Sign in again.'
          : e.message;
    } catch (e) {
      debugPrint('$e');
      problems[id] = 'The server answered in a way Canto does not know.';
    } finally {
      syncing.remove(id);
      notifyListeners();
    }
  }

  void _take(String account, Catalog c, DateTime started) {
    final old = _books[account] ?? const {};
    _books[account] = {
      for (final b in c.books)
        // What was looked up for one book is not in the list of all.
        b.id: b.description.isEmpty && (old[b.id]?.description ?? '') != ''
            ? _withDetails(b, old[b.id]!)
            : b,
    };
    c.places.forEach((id, theirs) {
      final mine = _places[id];
      if (mine != null &&
          (_unsent.contains(id) ||
              _unsentFinished.contains(id) ||
              mine.updated.isAfter(started))) {
        return;
      }
      if (mine == null) {
        _places[id] = theirs;
        return;
      }
      final same =
          (mine.read - theirs.read).abs() < .002 &&
          (mine.heard - theirs.heard).abs() < .002;
      _places[id] = Place(
        seconds: theirs.seconds > 0 ? theirs.seconds : mine.seconds,
        heard: theirs.heard > 0 ? theirs.heard : mine.heard,
        read: theirs.read > 0 ? theirs.read : mine.read,
        cfi: theirs.cfi ?? (same ? mine.cfi : null),
        page: theirs.page ?? (same ? mine.page : null),
        finished: theirs.finished,
        finishedAt: theirs.finished
            ? theirs.finishedAt ?? mine.finishedAt
            : null,
        updated: same && mine.updated.isAfter(theirs.updated)
            ? mine.updated
            : theirs.updated,
      );
    });
    notifyListeners();
  }

  static Book _withDetails(Book b, Book d) =>
      Book.fromJson({...d.toJson(), ...b.toJson()});

  /// Looks up what the list of all books leaves out.
  Future<void> lookUp(Book b) async {
    final s = serverOf(b);
    if (s is! BookOrbit || b.description.isNotEmpty) return;
    final j = await s.details(b);
    _books[b.account]?[b.id] = _withDetails(
      b,
      Book.fromJson({
        ...b.toJson(),
        'd': j['description'] as String? ?? '',
        if ((j['durationSeconds'] ?? j['duration']) case final num d) 'du': d,
      }),
    );
    notifyListeners();
  }

  /// Sends what waited for the servers.
  Future<void> flushUnsent() async {
    for (final id in _unsent.toList()) {
      final b = book(id), p = _places[id];
      if (b == null || p == null) continue;
      if (await _send(b, () => _sendPlace(b, p))) _unsent.remove(id);
    }
    for (final id in _unsentFinished.toList()) {
      final b = book(id), p = _places[id];
      if (b == null || p == null) continue;
      if (await _send(b, () => serverOf(b)!.setFinished(b, p.finished))) {
        _unsentFinished.remove(id);
      }
    }
    for (final job in _outbox.toList()) {
      final b = book(job['book'] as String);
      if (b == null) {
        _outbox.remove(job);
        continue;
      }
      final m = Mark.fromJson(job['mark'] as Json);
      final done = await _send(b, () async {
        final s = serverOf(b)!;
        // It may have reached the server since this was written down.
        final now = marks(b.id).where((x) => x.id == m.id).firstOrNull;
        switch (job['do']) {
          case 'add' when now != null:
            final remote = await s.addMark(b, now);
            if (remote != null) _replace(now.copyWith(remote: remote));
          case 'change' when now != null:
            await s.updateMark(b, now);
          case 'remove':
            await s.removeMark(b, m);
        }
      });
      if (done) _outbox.remove(job);
    }
    _state.soon();
  }

  Future<void> _sendPlace(Book b, Place p) async {
    final s = serverOf(b)!;
    await s.savePlace(b, p);
    // BookOrbit keeps the place in the audio with the playback.
    if (s is BookOrbit && b.audio && p.seconds > 0) {
      await (await s.listen(b)).report(p.seconds, 0);
    }
  }

  /// True when it went through, or never will.
  Future<bool> _send(Book b, Future<void> Function() what) async {
    if (b.account == Account.device.id) return true;
    if (serverOf(b) == null) return false;
    try {
      await what();
      return true;
    } on ServerException catch (e) {
      return !e.isOffline && !e.isSignedOut && e.status < 500;
    } catch (e) {
      debugPrint('$e');
      return true;
    }
  }

  // Places

  /// Keeps a place. [send] is off while the player tells the server itself.
  Future<void> savePlace(Book b, Place p, {bool send = true}) async {
    final before = _places[b.id];
    _places[b.id] = p;
    if (p.finished && !(before?.finished ?? false)) {
      _unsentFinished.add(b.id);
    }
    if (send) _unsent.add(b.id);
    _state.soon();
    notifyListeners();
    if (!send) return;
    if (await _send(b, () => serverOf(b)!.savePlace(b, p)) &&
        identical(_places[b.id], p)) {
      _unsent.remove(b.id);
      _state.soon();
    }
  }

  /// The place here is newer than what the server knows.
  bool owes(Book b) => _unsent.contains(b.id);

  /// The player could not tell the server; it is told later.
  void owe(Book b) {
    _unsent.add(b.id);
    _state.soon();
  }

  Future<void> setFinished(Book b, bool finished) async {
    final p = _places[b.id];
    final next = finished
        ? (p ?? Place(updated: DateTime.now())).copyWith(
            finished: true,
            finishedAt: DateTime.now(),
          )
        : Place(updated: DateTime.now());
    _places[b.id] = next;
    if (finished) _putOn(wantShelf, b, false);
    _unsentFinished.add(b.id);
    _state.soon();
    notifyListeners();
    if (await _send(b, () => serverOf(b)!.setFinished(b, finished))) {
      _unsentFinished.remove(b.id);
      _state.soon();
    }
  }

  /// The place to open a book at: the newest of the server's and this device's.
  Future<Place?> newestPlace(Book b) async {
    final mine = _places[b.id], s = serverOf(b);
    if (s == null || _unsent.contains(b.id)) return mine;
    try {
      final theirs = await s.place(b).timeout(const Duration(seconds: 4));
      if (theirs == null) return mine;
      if (mine != null &&
          (!theirs.updated.isAfter(mine.updated) ||
              (theirs.cfi == null && (mine.read - theirs.read).abs() < .002))) {
        return mine;
      }
      final next = theirs.copyWith(
        seconds: theirs.seconds > 0 ? null : mine?.seconds,
        heard: theirs.heard > 0 ? null : mine?.heard,
        finished: mine?.finished,
        finishedAt: mine?.finishedAt,
        updated: theirs.updated,
      );
      _places[b.id] = next;
      _state.soon();
      return next;
    } on Exception {
      return mine;
    }
  }

  /// Counts time spent towards today's goal.
  void spend(Duration time) {
    if (time.inSeconds <= 0) return;
    _days.update(
      _day(DateTime.now()),
      (n) => n + time.inSeconds,
      ifAbsent: () => time.inSeconds,
    );
    _state.soon();
    notifyListeners();
  }

  Future<void> logReading(Book b, DateTime from, Duration spent) async {
    final p = _places[b.id];
    if (p == null) return;
    await _send(b, () => serverOf(b)!.logReading(b, from, spent, p));
  }

  // Marks

  Future<void> refreshMarks(Book b) async {
    final s = serverOf(b);
    if (s == null) return;
    try {
      final theirs = await s.marks(b);
      final waiting = {
        for (final o in _outbox)
          if (o['book'] == b.id) (o['mark'] as Json)['id'],
      };
      final known = {for (final m in marks(b.id)) m.remote: m};
      _marks[b.id] = [
        // Marks the server has no place for, or has not heard of yet.
        for (final m in marks(b.id))
          if (m.remote == null || waiting.contains(m.id)) m,
        for (final m in theirs)
          if (!waiting.contains(known[m.remote]?.id ?? m.id))
            _joined(m, known[m.remote]),
      ];
      _state.soon();
      notifyListeners();
    } on Exception {
      // The ones on the device do.
    }
  }

  /// The server's version, with what only this device knows.
  static Mark _joined(Mark theirs, Mark? mine) => mine == null
      ? theirs
      : Mark(
          id: mine.id,
          book: theirs.book,
          seconds: theirs.seconds,
          cfi: theirs.cfi,
          page: theirs.page ?? mine.page,
          text: theirs.text,
          note: theirs.note,
          color: theirs.color,
          chapter: theirs.chapter.isEmpty ? mine.chapter : theirs.chapter,
          fraction: mine.fraction,
          created: mine.created,
          remote: theirs.remote,
        );

  void _replace(Mark m) {
    _marks[m.book] = [for (final x in marks(m.book)) x.id == m.id ? m : x];
    _state.soon();
    notifyListeners();
  }

  void _owe(String what, Book b, Mark m) {
    if (what == 'remove') {
      _outbox.removeWhere((o) => (o['mark'] as Json)['id'] == m.id);
      if (m.remote == null) return;
    }
    _outbox.add({'do': what, 'book': b.id, 'mark': m.toJson()});
    _state.soon();
  }

  Future<void> addMark(Book b, Mark m) async {
    _marks[b.id] = [...marks(b.id), m];
    _state.soon();
    notifyListeners();
    String? remote;
    if (!await _send(
      b,
      () async => remote = await serverOf(b)!.addMark(b, m),
    )) {
      _owe('add', b, m);
    } else if (remote != null) {
      _replace(m.copyWith(remote: remote));
    }
  }

  Future<void> changeMark(Book b, Mark m) async {
    _replace(m);
    if (m.remote == null) return; // goes along when it is added
    if (!await _send(b, () => serverOf(b)!.updateMark(b, m))) {
      _owe('change', b, m);
    }
  }

  Future<void> removeMark(Book b, Mark m) async {
    _marks[b.id] = [
      for (final x in marks(b.id))
        if (x.id != m.id) x,
    ];
    _state.soon();
    notifyListeners();
    if (m.remote == null) return _owe('remove', b, m);
    if (!await _send(b, () => serverOf(b)!.removeMark(b, m))) {
      _owe('remove', b, m);
    }
  }

  // Collections

  void _putOn(String shelf, Book b, bool on) {
    shelves = [
      for (final s in shelves)
        s.id == shelf
            ? s.copyWith(
                books: [
                  if (on) b.id,
                  for (final x in s.books)
                    if (x != b.id) x,
                ],
              )
            : s,
    ];
    _state.soon();
    notifyListeners();
  }

  Future<void> putOn(Shelf shelf, Book b, bool on) async {
    _putOn(shelf.id, b, on);
    if (shelf.account == null) return;
    try {
      await servers[shelf.account]!.putOnShelf(shelf, b, on);
    } on ServerException {
      _putOn(shelf.id, b, !on);
      rethrow;
    }
  }

  /// A new collection on this device, or on the server the books are on.
  Future<void> addShelf(
    String name,
    List<Book> books, {
    String? account,
  }) async {
    final server = servers[account];
    final shelf = server == null || books.isEmpty
        ? Shelf(id: newId(), name: name, books: [for (final b in books) b.id])
        : await server.addShelf(name, books);
    shelves = [...shelves, shelf];
    _state.soon();
    notifyListeners();
  }

  /// Only collections on this device; the servers' stay the servers' matter.
  void renameShelf(Shelf shelf, String name) {
    shelves = [
      for (final s in shelves) s.id == shelf.id ? s.copyWith(name: name) : s,
    ];
    _state.soon();
    notifyListeners();
  }

  void removeShelf(Shelf shelf) {
    shelves = [
      for (final s in shelves)
        if (s.id != shelf.id) s,
    ];
    _state.soon();
    notifyListeners();
  }

  // Files

  /// The file to read, fetched when it is not here yet.
  Future<String?> textFile(Book b) async {
    final key = 'text:${b.id}';
    if (!downloads.has(key) && !await fetchText(b)) return null;
    return downloads[key]!.files.first;
  }

  Future<bool> fetchText(Book b) =>
      downloads.add('text:${b.id}', (onProgress, cancel) async {
        final (url, headers) = await serverOf(b)!.readable(b);
        final name = 'books/${fileName(b.id)}.${b.format}';
        final size = await files.fetch(
          name,
          client,
          url,
          headers,
          onProgress: (got, total) => onProgress(total > 0 ? got / total : 0),
          cancel: cancel,
        );
        return Kept([name], size);
      });

  /// Keeps an audiobook on the device, all its files.
  Future<bool> fetchAudio(Book b) => downloads.add('audio:${b.id}', (
    onProgress,
    cancel,
  ) async {
    final server = serverOf(b)!;
    final r = (await server.listen(b)).recording;
    final names = <String>[];
    var size = 0;
    try {
      for (final t in r.tracks) {
        final name =
            'audio/${fileName(b.id)}-${names.length}.${_extension(t.mime)}';
        // The address may carry a token of its own.
        size += await files.fetch(
          name,
          client,
          Uri.parse(t.url),
          server is BookOrbit ? await server.api.freshHeaders() : agentHeader,
          onProgress: (got, total) => onProgress(
            r.duration <= 0 || total <= 0
                ? 0
                : (t.start + t.duration * got / total) / r.duration,
          ),
          cancel: cancel,
        );
        names.add(name);
      }
    } catch (_) {
      for (final n in names) {
        await files.remove(n);
      }
      rethrow;
    }
    return Kept(names, size, info: r.toJson());
  });

  static String _extension(String mime) => switch (mime.split('/').last) {
    'mpeg' || 'mp3' => 'mp3',
    'flac' || 'x-flac' => 'flac',
    'ogg' => 'ogg',
    'opus' => 'opus',
    'aac' => 'aac',
    _ => 'm4a',
  };

  Future<void> removeDownloads(Book b) async {
    await downloads.remove('audio:${b.id}');
    if (b.account != Account.device.id) {
      await downloads.remove('text:${b.id}');
    }
  }

  // Books opened from this device

  Future<Book> addLocal(Book b, Uint8List bytes, Uint8List? cover) async {
    final name = 'books/${fileName(b.id)}.${b.format}';
    await files.put(name, bytes);
    // Not under covers/, which the system may clear: there is no server to ask.
    if (cover != null) await files.put('art/${b.cover}', cover);
    await downloads.add(
      'text:${b.id}',
      (_, _) async => Kept([name], bytes.length),
    );
    (_books[Account.device.id] ??= {})[b.id] = b;
    await _saveLocal();
    notifyListeners();
    return b;
  }

  Future<void> removeLocal(Book b) async {
    _books[Account.device.id]?.remove(b.id);
    _places.remove(b.id);
    _marks.remove(b.id);
    await downloads.remove('text:${b.id}');
    if (b.cover != null) await files.remove('art/${b.cover}');
    await _saveLocal();
    _state.soon();
    notifyListeners();
  }

  Future<void> _saveLocal() => storage.write(
    'books-${Account.device.id}',
    jsonEncode(_books[Account.device.id]!.values.toList()),
  );

  Future<void> flush() async {
    await _state.flush();
    await _account.flush();
  }
}
