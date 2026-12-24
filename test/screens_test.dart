import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:canto/app.dart';
import 'package:canto/core/models.dart';
import 'package:canto/data/settings.dart';
import 'package:canto/main.dart';
import 'package:canto/podcasts/choices.dart';
import 'package:canto/podcasts/models.dart';
import 'package:canto/reader/curl.dart';
import 'package:canto/ui/book_page.dart';
import 'package:canto/ui/home.dart';
import 'package:canto/ui/library_page.dart';
import 'package:canto/ui/player.dart';
import 'package:canto/ui/discover_page.dart';
import 'package:canto/ui/eink.dart';
import 'package:canto/ui/episode_lists.dart';
import 'package:canto/ui/episodes.dart';
import 'package:canto/ui/player_sheets.dart';
import 'package:canto/ui/playlist_pages.dart';
import 'package:canto/ui/podcast_pages.dart';
import 'package:canto/ui/podcasts_page.dart';
import 'package:canto/ui/reader.dart';
import 'package:canto/ui/reader_sheets.dart';
import 'package:canto/ui/reading_now.dart';
import 'package:canto/ui/search_page.dart';
import 'package:canto/ui/settings_page.dart';
import 'package:canto/ui/theme.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'fakes.dart';
import 'fonts.dart';

/// Set to a folder to get every screen as a picture.
final _out = Platform.environment['SCREENS'];

const _phone = Size(390, 844), _small = Size(320, 568), _mac = Size(1180, 780);

late Services _app;
late FakeEngine _engine;

Future<void> _settle(WidgetTester t, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    // Pictures are decoded outside of the test's own time.
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await t.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _shoot(WidgetTester t, String name) async {
  expect(t.takeException(), isNull, reason: name);
  if (_out == null) return;
  final view = t.binding.renderViews.first;
  // ignore: invalid_use_of_protected_member
  final layer = view.layer! as OffsetLayer;
  await t.runAsync(() async {
    final image = await layer.toImage(
      Offset.zero & view.size * view.flutterView.devicePixelRatio,
    );
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Future<void> _start(WidgetTester t, {Size size = _phone}) async {
  t.view
    ..physicalSize = size * 2
    ..devicePixelRatio = 2
    ..padding = size == _phone
        ? const FakeViewPadding(top: 94, bottom: 68)
        : FakeViewPadding.zero
    ..viewPadding = size == _phone
        ? const FakeViewPadding(top: 94, bottom: 68)
        : FakeViewPadding.zero;
  addTearDown(t.view.reset);
  final net = FakeNet();
  addAudiobookshelf(net);
  addPodcasts(net);
  _engine = FakeEngine();
  _app = servicesFor(net, engine: _engine);
  await t.runAsync(() async {
    if (covers.isEmpty) {
      await loadFonts();
      await drawCovers();
      await CurlShader.load();
    }
    await _app.load();
    await _app.library.signIn(
      ServerKind.audiobookshelf,
      'abs.example',
      'root',
      'right',
    );
    await _app.library.sync();
    for (final s in await _app.podcasts.directory.search('night')) {
      await _app.podcasts.follow(s);
    }
    await _app.podcasts.refresh();
  });
}

Future<void> _show(WidgetTester t, [Widget? home]) async {
  await t.pumpWidget(CantoApp(_app, home: home));
  await _settle(t);
}

Future<void> _end(WidgetTester t) async {
  await t.runAsync(_app.player.close);
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 5));
}

List<Episode> get _fresh =>
    _app.podcasts.episodesOf(_app.podcasts.playlists.first);

Book _book(String id) => _app.library.books.firstWhere((b) => b.remote == id);

void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  for (final (label, size) in [
    ('phone', _phone),
    ('small', _small),
    ('mac', _mac),
  ]) {
    testWidgets('the tabs, $label', (t) async {
      await _start(t, size: size);
      await _show(t);
      expect(find.text('Reading Now'), findsWidgets);
      await _shoot(t, '$label-1-now');
      final wide = size == _mac;
      for (final tab in ['Library', 'Audiobooks', 'Podcasts', 'Search']) {
        final f = find.text(tab);
        await t.tap(wide ? f.first : f.last, warnIfMissed: false);
        await _settle(t);
        await _shoot(t, '$label-2-${tab.toLowerCase()}');
      }
      await _end(t);
    });

    testWidgets('the player, $label', (t) async {
      await _start(t, size: size);
      await _show(t);
      await t.runAsync(() => _app.player.playBook(_book('li1')));
      await _settle(t);
      expect(_app.player.playing, isTrue);
      await _shoot(t, '$label-3-mini');
      unawaited(openPlayer(t.element(find.byType(ReadingNow))));
      for (final look in PlayerLook.values) {
        _app.settings.look = look;
        await _settle(t, 10);
        await _shoot(t, '$label-4-player-${look.name}');
      }
      await t.tap(find.text('Chapter 8').last);
      await _settle(t, 10);
      expect(find.text('Bookmarks'), findsOneWidget);
      await _shoot(t, '$label-5-chapters');
      await _end(t);
    });
  }

  for (final (label, size) in const [
    ('desk', Size(1440, 900)),
    ('huge', Size(1920, 1080)),
    ('half', Size(900, 760)),
    ('lying', Size(844, 390)),
    ('narrow', Size(420, 800)),
  ]) {
    testWidgets('a window, $label', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await _start(t, size: size);
        await _show(t);
        final room = Room.of(size);
        for (final e in _fresh.reversed) {
          _app.podcasts.queue(e, 'next');
        }
        await t.runAsync(() => _app.player.playEpisode(_fresh.first));
        await _settle(t);
        await _shoot(t, '$label-1-now');
        // Keys, from wherever one is.
        await t.sendKeyEvent(LogicalKeyboardKey.space);
        await _settle(t, 2);
        expect(_app.player.playing, isFalse);
        await t.sendKeyEvent(LogicalKeyboardKey.space);
        await _settle(t, 2);
        expect(_app.player.playing, isTrue);
        for (final (i, tab) in ['library', 'audiobooks', 'podcasts'].indexed) {
          await t.sendKeyEvent(
            [
              LogicalKeyboardKey.digit2,
              LogicalKeyboardKey.digit3,
              LogicalKeyboardKey.digit4,
            ][i],
          );
          await _settle(t);
          await _shoot(t, '$label-2-$tab');
        }
        await t.tap(find.text('Up Next').first);
        await _settle(t);
        expect(find.byType(UpNextPage), findsOneWidget);
        await _shoot(t, '$label-3-upnext');
        if (room == Room.sidebar) {
          await t.tap(find.text('New Releases').first);
          await _settle(t);
          expect(find.byType(UpNextPage), findsNothing);
          expect(find.byType(PlaylistPage), findsOneWidget);
          await t.tap(find.text('Rainy days').first);
          await _settle(t);
          expect(find.byType(ShelfPage), findsOneWidget);
          await _shoot(t, '$label-3-shelf');
        }
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(t);
        expect(find.byType(UpNextPage), findsNothing);
        expect(find.byType(ShelfPage), findsNothing);
        Home.open(ShowScreen(_app.podcasts.shows.first));
        await _settle(t);
        await _shoot(t, '$label-4-show');
        Home.open(BookPage(_book('li1')));
        await _settle(t);
        await _shoot(t, '$label-4-book');
        Home.open(EpisodePage(_fresh.first));
        await _settle(t);
        await _shoot(t, '$label-4-episode');
        await t.sendKeyEvent(LogicalKeyboardKey.keyP);
        await _settle(t, 10);
        expect(find.byType(PlayerScreen), findsOneWidget);
        await _shoot(t, '$label-5-player');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(t, 10);
        expect(find.byType(PlayerScreen), findsNothing);
        await t.sendKeyEvent(LogicalKeyboardKey.slash, character: '/');
        await _settle(t);
        await t.enterText(find.byType(CupertinoSearchTextField), 'pride');
        await _settle(t);
        await _shoot(t, '$label-6-search');
        // Now a space is only a space.
        await t.sendKeyEvent(LogicalKeyboardKey.space);
        await _settle(t, 2);
        expect(_app.player.playing, isTrue);
        await _end(t);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('the player at night, and a podcast in it', (t) async {
    await _start(t);
    _app.settings.theme = ThemeMode.dark;
    await _show(t);
    await _shoot(t, 'night-1-now');
    for (final e in _fresh.reversed) {
      _app.podcasts.queue(e, 'next');
    }
    final e = _fresh.first;
    await t.runAsync(() => _app.player.playEpisode(e));
    await _settle(t);
    unawaited(openPlayer(t.element(find.byType(ReadingNow))));
    await _settle(t, 10);
    _app.player.skipped.value = const Skip(10, 70, 'ad', 'test');
    await _settle(t);
    expect(find.text('Hear it'), findsOneWidget);
    await _shoot(t, 'night-2-player');

    await t.tap(find.bySemanticsLabel('Sleep timer'));
    await _settle(t);
    await _shoot(t, 'night-3-sleep');
    await t.tap(find.text('After 2 Episodes'));
    await _settle(t);
    expect(_app.player.sleep?.episodes, 2);

    await t.tap(find.bySemanticsLabel('Speed'));
    await _settle(t);
    await t.tap(find.text('Trim Silence and More…'));
    await _settle(t);
    await t.tap(find.text('This Show'));
    await _settle(t);
    expect(_app.podcasts.prefs(e.show).ownEffects, isTrue);
    await _shoot(t, 'night-4-effects');
    await t.tap(find.text('Done'));
    await _settle(t);

    _app.podcasts.mark(e, 75, 'Where the lamp speaks');
    unawaited(openContents(t.element(find.byType(PlayerScreen)), _app.player));
    await _settle(t);
    for (final tab in ['Chapters', 'Up Next', 'Bookmarks', 'Notes']) {
      await t.tap(find.text(tab).last);
      await _settle(t);
      await _shoot(t, 'night-5-${tab.toLowerCase().replaceAll(' ', '')}');
    }
    expect(find.textContaining('Tonight'), findsOneWidget);
    await _end(t);
  });

  for (final (label, size) in [('phone', _phone), ('mac', _mac)]) {
    testWidgets('podcast pages, $label', (t) async {
      await _start(t, size: size);
      final pods = _app.podcasts, night = pods.shows[1];
      pods
        ..saveFolder(
          const Folder(id: 'f1', name: 'Evenings'),
          pods.shows.take(2).map((s) => s.id),
        )
        ..queueAll(_fresh, 'last')
        ..star(_fresh[1], true)
        ..setPlayed(_fresh[2], true)
        ..mark(_fresh[3], 754, 'A letter worth hearing twice');
      await _show(t, const PodcastsPage());
      expect(find.text('New Releases'), findsOneWidget);
      await _shoot(t, 'pod-$label-1-home');
      _app.settings.showList = true;
      await _show(t, const FolderPage('f1'));
      expect(find.text('Evenings'), findsWidgets);
      await _shoot(t, 'pod-$label-2-folder');
      await _show(t, PlaylistPage(pods.playlists.first.id));
      await _shoot(t, 'pod-$label-3-playlist');
      await t.tap(find.text('Edit'));
      await _settle(t);
      expect(find.textContaining('right now'), findsNothing);
      await _shoot(t, 'pod-$label-4-edit');
      await t.tap(find.text('Save'));
      await _settle(t);
      await _show(t, const UpNextPage());
      await _shoot(t, 'pod-$label-5-upnext');
      await _show(t, const YourEpisodes());
      await _shoot(t, 'pod-$label-6-yours');
      await _show(t, const BookmarksPage());
      expect(find.text('12:34'), findsOneWidget);
      await _shoot(t, 'pod-$label-7-bookmarks');
      await _show(t, const DownloadsPage());
      expect(find.text('Nothing here'), findsOneWidget);
      await _show(t, const HistoryPage());
      await _show(t, const StarredPage());
      expect(find.byType(EpisodeTile), findsOneWidget);

      pods.choose(night.id, Pref.group, Grouping.unplayed.index);
      await _show(t, ShowScreen(night));
      await _shoot(t, 'pod-$label-9-show');
      await t.tap(find.bySemanticsLabel('Settings for this show'));
      await _settle(t);
      await t.tap(find.text('Own Speed and Effects'));
      await _settle(t);
      await _shoot(t, 'pod-$label-10-settings');
      await _end(t);
    });
  }

  testWidgets('swiping and picking episodes', (t) async {
    await _start(t);
    final pods = _app.podcasts, list = [..._fresh];
    await _show(t, PlaylistPage(pods.playlists.first.id));
    final tile = find.byType(EpisodeTile);
    // A short way to the right puts it next, further puts it last.
    await t.drag(tile.at(0), const Offset(100, 0));
    await _settle(t);
    expect(pods.upNext.single.id, list[0].id);
    await t.drag(tile.at(1), const Offset(190, 0));
    await _settle(t);
    expect(pods.upNext.last.id, list[1].id);
    await t.drag(tile.at(2), const Offset(-100, 0));
    await _settle(t);
    expect(pods.state(list[2].id).archived, isTrue);
    expect(pods.episodesOf(pods.playlists.first), hasLength(list.length - 1));

    await t.tap(find.bySemanticsLabel('More'));
    await _settle(t);
    await t.tap(find.text('Select Episodes'));
    await _settle(t);
    await t.tap(find.text('Select All'));
    await _settle(t);
    await _shoot(t, 'page-select');
    await t.tap(find.bySemanticsLabel('Mark as played'));
    await _settle(t);
    expect(pods.state(list[0].id).played, isTrue);
    expect(find.text('Nothing here'), findsOneWidget);
    await _end(t);
  });

  testWidgets('on paper', (t) async {
    await _start(t);
    _app.settings.paper = true;
    await _show(t);
    await _shoot(t, 'paper-1-now');
    final list = find.byType(ListPages);
    double at() => Scrollable.of(
      t.element(
        find.descendant(of: list, matching: find.text('Reading Now')).last,
      ),
    ).position.pixels;

    // A swipe turns to the next page at once, and moves nothing on its way.
    final hand = await t.startGesture(const Offset(200, 600));
    await hand.moveBy(const Offset(0, -60));
    await hand.moveBy(const Offset(0, -60));
    await t.pump();
    expect(at(), 0);
    await hand.up();
    await t.pump();
    final page = at();
    expect(page, greaterThan(200));
    await _shoot(t, 'paper-2-next');

    // The volume buttons do the same, but only while nothing plays.
    await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
    await t.pump();
    expect(at(), page, reason: 'not asked for');
    _app.settings.volumeKeys = true;
    await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
    await t.pump();
    expect(at(), 0);
    await t.runAsync(() => _app.player.playEpisode(_fresh.first));
    await _settle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
    await t.pump();
    expect(at(), 0);
    await t.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await t.pump();
    expect(at(), greaterThan(200));

    for (final tab in ['Library', 'Podcasts', 'Search']) {
      await t.tap(find.text(tab).last, warnIfMissed: false);
      await _settle(t);
      await _shoot(t, 'paper-3-${tab.toLowerCase()}');
    }
    unawaited(openPlayer(t.element(find.byType(SearchPage))));
    await _settle(t);
    await _shoot(t, 'paper-4-player');
    await t.tap(find.bySemanticsLabel('Sleep timer'));
    await t.pump();
    expect(find.text('After 2 Episodes'), findsOneWidget);
    await _shoot(t, 'paper-5-menu');
    await t.tapAt(const Offset(20, 60));
    await _settle(t);
    // Pulled down, a sheet goes at once.
    await t.drag(find.byType(PlayerScreen), const Offset(0, 200));
    await t.pump();
    await t.pump();
    expect(find.byType(PlayerScreen), findsNothing);

    await _show(t, ShowScreen(_app.podcasts.shows.first));
    await _shoot(t, 'paper-6-show');
    unawaited(openSettings(t.element(find.byType(ShowScreen))));
    await _settle(t);
    await _shoot(t, 'paper-7-settings');
    await t.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await _settle(t);
    await _shoot(t, 'paper-8-settings');
    await _end(t);
  });

  testWidgets('pages for books and podcasts', (t) async {
    await _start(t);
    await _show(t, BookPage(_book('li1')));
    expect(find.text('About This Book'), findsOneWidget);
    await _shoot(t, 'page-book');
    await _show(t, const CollectionsPage());
    expect(find.text('Rainy days'), findsOneWidget);
    await _shoot(t, 'page-collections');
    final show = _app.podcasts.shows.first;
    await _show(t, ShowScreen(show));
    expect(find.text('Following'), findsOneWidget);
    await _shoot(t, 'page-show');
    await _show(t, EpisodePage(_fresh.first));
    expect(find.textContaining('Tonight'), findsOneWidget);
    await _shoot(t, 'page-episode');
    await _show(t, const DiscoverPage());
    expect(find.text('Trending'), findsOneWidget);
    expect(find.text('Paid For'), findsNothing);
    await _shoot(t, 'page-discover');
    await t.tap(find.text('Trending'));
    await _settle(t, 10);
    expect(find.text('Shows to end the day with.'), findsOneWidget);
    await _shoot(t, 'page-ranks');
    Navigator.pop(t.element(find.byType(ShowListPage)));
    await _settle(t);
    _app.settings.list = true;
    await _show(t, const LibraryPage());
    await _shoot(t, 'page-list');
    await _show(t, const SearchPage());
    await t.enterText(find.byType(CupertinoSearchTextField), 'doyle');
    await t.pump(const Duration(seconds: 1));
    await _settle(t);
    expect(find.text('A Study in Scarlet'), findsOneWidget);
    await _shoot(t, 'page-search');
    await _end(t);
  });

  testWidgets('settings and signing in', (t) async {
    await _start(t);
    await _show(t);
    final at = t.element(find.byType(ReadingNow));
    unawaited(openSettings(at));
    await _settle(t);
    await _shoot(t, 'settings-1');
    await t.tap(find.text('Player Colour'));
    await _settle(t);
    await t.tap(find.text('Black'));
    await _settle(t);
    expect(_app.settings.look, PlayerLook.black);
    await _shoot(t, 'settings-2-look');
    await t.tap(find.bySemanticsLabel('Back').last);
    await _settle(t);
    await t.tap(find.text('Pocket Casts'));
    await _settle(t);
    expect(find.text('Create an Account'), findsOneWidget);
    await _shoot(t, 'settings-4-pocketcasts');
    await t.tap(find.text('Done').last);
    await _settle(t);
    unawaited(openSignIn(t.element(find.byType(ReadingNow))));
    await _settle(t);
    await _shoot(t, 'settings-3-signin');
    await _end(t);
  });

  for (final (label, size) in [('phone', _phone), ('mac', _mac)]) {
    testWidgets('reading, $label', (t) async {
      await _start(t, size: size);
      final book = _book('li4');
      await t.runAsync(() => _app.library.textFile(book));
      await _show(t, ReaderScreen(book));
      await _settle(t, 20);
      final state = t.state<ReaderScreenState>(find.byType(ReaderScreen));
      expect(state.session, isNotNull);
      await _shoot(t, 'read-$label-1');
      final first = state.number;

      // A finger carries the page over.
      final g = await t.startGesture(Offset(size.width * .9, size.height * .8));
      await g.moveBy(const Offset(-30, 0));
      await g.moveBy(Offset(-size.width * .35, -20));
      await t.pump();
      await _shoot(t, 'read-$label-2-turning');
      await g.moveBy(Offset(-size.width * .2, 0));
      await t.pump(const Duration(milliseconds: 200));
      await g.up();
      await _settle(t, 10);
      expect(state.number, greaterThan(first));

      // Back with a tap on the left edge.
      await t.tapAt(Offset(12, size.height * .7));
      await _settle(t, 10);
      expect(state.number, first);

      await t.tapAt(Offset(size.width / 2 + 40, size.height * .93));
      await _settle(t);
      await _shoot(t, 'read-$label-3-bars');

      await t.tap(find.text('AA'));
      await _settle(t);
      await _shoot(t, 'read-$label-4-text');
      expect(find.byType(TextSheet), findsOneWidget);
      _app.settings
        ..page = ReaderTheme.sepia
        ..textSize = 23;
      await _settle(t);
      await t.tap(find.text('Done'));
      await _settle(t);
      await t.tapAt(Offset(size.width / 2 + 40, size.height * .5));
      await _settle(t);

      // Hold a word, then colour it.
      final h = await t.startGesture(Offset(size.width * .2, size.height * .4));
      await t.pump(const Duration(milliseconds: 600));
      await h.moveBy(const Offset(60, 50));
      await t.pump();
      await h.up();
      await _settle(t);
      await _shoot(t, 'read-$label-5-select');
      expect(find.text('Copy'), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Highlight in green'));
      await _settle(t);
      final marks = _app.library.marks(book.id).where((m) => m.isHighlight);
      expect(marks.single.color, 'green');
      expect(marks.single.cfi, startsWith('epubcfi('));
      await _shoot(t, 'read-$label-6-highlight');

      _app.settings.turn = PageTurn.scroll;
      await _settle(t);
      await t.dragFrom(
        Offset(size.width / 2, size.height * .7),
        const Offset(0, -400),
      );
      await _settle(t);
      await _shoot(t, 'read-$label-7-scroll');
      await _end(t);
      expect(_app.library.place(book.id)?.cfi, startsWith('epubcfi('));
    });
  }
}
