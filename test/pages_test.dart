import 'dart:async';

import 'package:canto/data/settings.dart';
import 'package:canto/ui/book_page.dart';
import 'package:canto/ui/library_page.dart';
import 'package:canto/ui/discover_page.dart';
import 'package:canto/ui/podcast_pages.dart';
import 'package:canto/ui/reading_now.dart';
import 'package:canto/ui/search_page.dart';
import 'package:canto/ui/settings_page.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

void main() {
  quietSystem();

  testWidgets('pages for books and podcasts', (t) async {
    await start(t);
    await visit(t, BookPage(bookOf('li1')));
    expect(find.text('About This Book'), findsOneWidget);
    await shoot(t, 'page-book');
    await visit(t, const LibraryPage());
    expect(find.text('Collections'), findsOneWidget);
    await shoot(t, 'page-books');
    await visit(t, const LibraryPage(audio: true));
    await shoot(t, 'page-audiobooks');
    final show = app.podcasts.shows.first;
    await visit(t, ShowScreen(show));
    expect(find.text('Following'), findsOneWidget);
    await shoot(t, 'page-show');
    await visit(t, EpisodePage(fresh.first));
    expect(find.textContaining('Tonight'), findsOneWidget);
    await shoot(t, 'page-episode');
    await visit(t, const DiscoverPage());
    expect(find.text('Trending'), findsOneWidget);
    expect(find.text('Paid For'), findsNothing);
    await shoot(t, 'page-discover');
    await t.tap(find.text('Trending'));
    await settle(t, 10);
    expect(find.text('Shows to end the day with.'), findsOneWidget);
    await shoot(t, 'page-ranks');
    Navigator.pop(t.element(find.byType(ShowListPage)));
    await settle(t);
    app.settings.list = true;
    await visit(t, const LibraryPage());
    await shoot(t, 'page-list');
    await visit(t, const SearchPage());
    await t.enterText(find.byType(CupertinoSearchTextField), 'doyle');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(find.text('A Study in Scarlet'), findsOneWidget);
    await shoot(t, 'page-search');
    await end(t);
  });

  testWidgets('settings and signing in', (t) async {
    await start(t);
    await visit(t);
    final at = t.element(find.byType(ReadingNow));
    unawaited(openSettings(at));
    await settle(t);
    await shoot(t, 'settings-1');
    await t.tap(find.text('Player Colour'));
    await settle(t);
    await t.tap(find.text('Black'));
    await settle(t);
    expect(app.settings.look, PlayerLook.black);
    await shoot(t, 'settings-2-look');
    await t.tap(find.bySemanticsLabel('Back').last);
    await settle(t);
    await t.tap(find.text('Pocket Casts'));
    await settle(t);
    expect(find.text('Create an Account'), findsOneWidget);
    await shoot(t, 'settings-4-pocketcasts');
    await t.tap(find.text('Done').last);
    await settle(t);
    unawaited(openSignIn(t.element(find.byType(ReadingNow))));
    await settle(t);
    await shoot(t, 'settings-3-signin');
    await end(t);
  });
}
