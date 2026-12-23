import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:canto/app.dart';
import 'package:canto/core/models.dart';
import 'package:canto/data/settings.dart';
import 'package:canto/main.dart';
import 'package:canto/podcasts/models.dart';
import 'package:canto/reader/curl.dart';
import 'package:canto/ui/book_page.dart';
import 'package:canto/ui/library_page.dart';
import 'package:canto/ui/player.dart';
import 'package:canto/ui/podcast_pages.dart';
import 'package:canto/ui/podcasts_page.dart';
import 'package:canto/ui/reader.dart';
import 'package:canto/ui/reader_sheets.dart';
import 'package:canto/ui/reading_now.dart';
import 'package:canto/ui/search_page.dart';
import 'package:canto/ui/settings_page.dart';
import 'package:flutter/cupertino.dart';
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

  testWidgets('the player at night, and a podcast in it', (t) async {
    await _start(t);
    _app.settings.theme = ThemeMode.dark;
    await _show(t);
    await _shoot(t, 'night-1-now');
    final e = _app.podcasts.newReleases.first;
    await t.runAsync(() => _app.player.playEpisode(e));
    await _settle(t);
    unawaited(openPlayer(t.element(find.byType(ReadingNow))));
    await _settle(t, 10);
    _app.player.skipped.value = const Skip(10, 70, 'ad', 'test');
    await _settle(t);
    expect(find.text('Hear it'), findsOneWidget);
    await _shoot(t, 'night-2-player');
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
    await _show(t, EpisodePage(_app.podcasts.newReleases.first));
    expect(find.textContaining('Tonight'), findsOneWidget);
    await _shoot(t, 'page-episode');
    await _show(t, const DiscoverPage());
    expect(find.text('Most Played'), findsOneWidget);
    await _shoot(t, 'page-discover');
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
