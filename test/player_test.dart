import 'dart:async';

import 'package:canto/core/models.dart';
import 'package:canto/data/downloads.dart';
import 'package:canto/data/settings.dart';
import 'package:canto/podcasts/choices.dart';
import 'package:canto/podcasts/models.dart';
import 'package:canto/ui/episodes.dart';
import 'package:canto/ui/library_page.dart';
import 'package:canto/ui/player.dart';
import 'package:canto/ui/player_sheets.dart';
import 'package:canto/ui/podcast_pages.dart';
import 'package:canto/ui/reading_now.dart';
import 'package:canto/ui/widgets.dart';
import 'package:flutter/material.dart' show ThemeMode, ValueKey;
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

void main() {
  quietSystem();

  for (final (label, size) in [
    ('phone', phone),
    ('small', small),
    ('mac', mac),
  ]) {
    testWidgets('the player, $label', (t) async {
      await start(t, size: size);
      await visit(t);
      await t.runAsync(() => app.player.playBook(bookOf('li1')));
      await settle(t);
      expect(app.player.playing, isTrue);
      await shoot(t, '$label-3-mini');
      unawaited(openPlayer(t.element(find.byType(ReadingNow))));
      for (final look in PlayerLook.values) {
        app.settings.look = look;
        await settle(t, 10);
        await shoot(t, '$label-4-player-${look.name}');
      }
      await t.tap(find.text('Chapter 8').first);
      await settle(t, 10);
      // They come up from beneath the player.
      expect(find.text('Chapter 9').hitTestable(), findsOneWidget);
      await shoot(t, '$label-5-chapters');
      await t.tap(find.bySemanticsLabel('Back to the player'));
      await settle(t, 10);
      expect(find.text('Chapter 9').hitTestable(), findsNothing);
      // Pulled a little at its top, the sheet comes along and goes back.
      await t.drag(find.byType(PlayerScreen), const Offset(0, 60));
      await settle(t, 10);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Bookmarks'));
      await settle(t, 10);
      expect(find.text('The first ball'), findsOneWidget);
      await t.tap(find.text('History'));
      await settle(t);
      await shoot(t, '$label-5-history');
      await t.tap(find.bySemanticsLabel('Close').last);
      await settle(t, 10);
      // Pulled far, it goes.
      await t.drag(find.byType(PlayerScreen), Offset(0, size.height * .6));
      await settle(t, 10);
      expect(find.byType(PlayerScreen), findsNothing);
      await end(t);
    });
  }

  testWidgets('the player goes where the finger goes', (t) async {
    await start(t);
    await visit(t);
    await t.runAsync(() => app.player.playEpisode(fresh.first));
    await settle(t);
    final mini = find.byType(MiniPlayer), card = find.byType(PlayerScreen);
    double top() => t.getTopLeft(card).dy;
    final bar = t.getTopLeft(mini).dy;

    // Pulled out of the bar, it follows at once, and the app steps back.
    var g = await t.startGesture(t.getCenter(mini));
    await g.moveBy(const Offset(0, -30));
    await g.moveBy(const Offset(0, -100));
    await t.pump();
    final first = top();
    expect(first, lessThan(bar - 90));
    await g.moveBy(const Offset(0, -150));
    await t.pump();
    expect(top(), closeTo(first - 150, .5));
    expect(StepsBack.at.value, greaterThan(.2));
    await shoot(t, 'pull-1-up');
    // Back down and let go, it is a bar again.
    await g.moveBy(const Offset(0, 180));
    await t.pump(const Duration(milliseconds: 100));
    await g.up();
    await settle(t, 10);
    expect(card, findsNothing);
    expect(StepsBack.at.value, 0);

    // Let go further up, it goes on from there.
    g = await t.startGesture(t.getCenter(mini));
    await g.moveBy(const Offset(0, -30));
    await g.moveBy(const Offset(0, -400));
    await t.pump(const Duration(milliseconds: 200));
    final before = top();
    await g.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    expect(card, findsOneWidget);
    expect(top(), inInclusiveRange(before - 60, before));
    await settle(t, 10);
    final open = top();
    expect(open, lessThan(70));
    expect(StepsBack.at.value, 1);
    await shoot(t, 'pull-2-open');

    // Down again, it moves as far as the finger, from the first pixel on.
    g = await t.startGesture(t.getCenter(card));
    await g.moveBy(const Offset(0, 30));
    await t.pump();
    final from = top();
    // Smaller steps than these begin a little late, against trembling.
    for (final far in [30, 50, 120]) {
      await g.moveBy(Offset(0, far.toDouble()));
      await t.pump();
    }
    expect(top(), closeTo(from + 200, .5));
    // Not far enough, and slowly: it goes back.
    await t.pump(const Duration(milliseconds: 200));
    await g.up();
    await settle(t, 10);
    expect(top(), closeTo(open, .5));

    // A short flick is enough.
    await t.fling(card, const Offset(0, 90), 1200);
    await settle(t, 10);
    expect(card, findsNothing);
    expect(StepsBack.at.value, 0);
    await t.fling(mini, const Offset(0, -60), 1200);
    await settle(t, 10);
    expect(top(), closeTo(open, .5));
    await end(t);
  });

  testWidgets('the player at night, and a podcast in it', (t) async {
    await start(t);
    app.settings.theme = ThemeMode.dark;
    await visit(t);
    await shoot(t, 'night-1-now');
    for (final e in fresh.reversed) {
      app.podcasts.queue(e, 'next');
    }
    final e = fresh.first;
    await t.runAsync(() => app.player.playEpisode(e));
    await settle(t);
    unawaited(openPlayer(t.element(find.byType(ReadingNow))));
    await settle(t, 10);
    app.player.skipped.value = const Skip(10, 70, 'ad', 'test');
    await settle(t);
    expect(find.text('Hear it'), findsOneWidget);
    app.player.skipped.value = null;
    await t.runAsync(app.player.pause);
    app.player.offered.value = const Skip(10, 70, 'sponsor', 'test');
    await settle(t);
    expect(find.text('Sponsor, 1:00'), findsOneWidget);
    await shoot(t, 'night-2-player');

    await t.tap(find.bySemanticsLabel('Sleep timer'));
    await settle(t);
    await shoot(t, 'night-3-sleep');
    await t.tap(find.text('After 2 Episodes'));
    await settle(t);
    expect(app.player.sleep?.episodes, 2);

    await t.tap(find.bySemanticsLabel('Speed'));
    await settle(t);
    await t.tap(find.text('Trim Silence and More…'));
    await settle(t);
    await t.tap(find.text('This Show'));
    await settle(t);
    expect(app.podcasts.prefs(e.show).ownEffects, isTrue);
    await shoot(t, 'night-4-effects');
    await t.tap(find.text('Done'));
    await settle(t);

    unawaited(openContents(t.element(find.byType(PlayerScreen)), app.player));
    await settle(t);
    expect(find.text('Bookmarks'), findsNothing);
    for (final tab in ['Chapters', 'Up Next', 'Notes']) {
      await t.tap(find.text(tab).last);
      await settle(t);
      await shoot(t, 'night-5-${tab.toLowerCase().replaceAll(' ', '')}');
    }
    expect(find.textContaining('Tonight'), findsOneWidget);
    await end(t);
  });

  testWidgets('the names lead on, and the rest lies beneath', (t) async {
    await start(t);
    await visit(t);
    for (final e in fresh.reversed) {
      app.podcasts.queue(e, 'next');
    }
    final e = fresh.first;
    await t.runAsync(() => app.player.playEpisode(e));
    await settle(t);
    unawaited(openPlayer(t.element(find.byType(ReadingNow))));
    await settle(t, 10);
    final star = find.bySemanticsLabel('Star');
    expect(star.hitTestable(), findsOneWidget);
    expect(find.bySemanticsLabel('Share').hitTestable(), findsNothing);
    // The heading at the left edge, the count at the right one.
    final page = t.getRect(find.byType(PlayerScreen));
    expect(
      t.getRect(find.text('Chapters')).left - page.left,
      moreOrLessEquals(page.right - t.getRect(find.text('1 of 3')).right),
    );
    await t.tap(find.bySemanticsLabel('More').last);
    await settle(t);
    await shoot(t, 'under-1-menu');
    for (final gone in ['Go to', 'Star', 'Download', 'Share', 'ookmark']) {
      expect(find.textContaining(gone), findsNothing, reason: gone);
    }
    await t.tapAt(const Offset(20, 60));
    await settle(t);

    await t.drag(find.byType(PlayerScreen), const Offset(0, -260));
    await settle(t);
    await shoot(t, 'under-2-chapters');
    await t.tap(star.hitTestable());
    await settle(t);
    expect(app.podcasts.state(e.id).starred, isTrue);
    expect(find.bySemanticsLabel('Remove Star'), findsOneWidget);
    expect(find.bySemanticsLabel('Download').hitTestable(), findsOneWidget);
    expect(find.bySemanticsLabel('Share').hitTestable(), findsOneWidget);
    await shoot(t, 'under-3-starred');

    // Icons alone, except where grey says too little.
    expect(find.text('Share'), findsNothing);
    app.settings.paper = true;
    await settle(t);
    await t.drag(find.byType(PlayerScreen), const Offset(0, -260));
    await settle(t);
    for (final name in ['Download', 'Share']) {
      expect(find.text(name).hitTestable(), findsOneWidget, reason: name);
    }
    await shoot(t, 'under-3-paper');
    app.settings.paper = false;
    await settle(t);
    await t.drag(find.byType(PlayerScreen), const Offset(0, -260));
    await settle(t);

    // A download on its way can be stopped where it was started.
    final key = 'episode:${e.id}', held = Completer<Kept>();
    unawaited(
      app.downloads.add(key, (progress, _) {
        progress(.4);
        return held.future;
      }),
    );
    await settle(t);
    expect(
      find.bySemanticsLabel('Stop the download').hitTestable(),
      findsOneWidget,
    );
    expect(find.text('40%'), findsNothing);
    await shoot(t, 'under-3-downloading');
    app.podcasts.steps[e.id] = 'Checking for ads';
    app.podcasts.star(e, true);
    await settle(t);
    expect(t.widget<FetchRing>(find.byType(FetchRing).last).busy, isTrue);
    await shoot(t, 'under-3-checking');
    app.podcasts.steps.remove(e.id);
    held.complete(const Kept([], 1));
    await settle(t);
    expect(find.bySemanticsLabel('Downloaded').hitTestable(), findsOneWidget);
    await shoot(t, 'under-3-downloaded');

    // Without chapters only the buttons come up. What plays next has its own list.
    final r = app.player.recording!;
    app.player.recording = Recording(
      tracks: r.tracks,
      chapters: const [],
      duration: r.duration,
    );
    app.podcasts.star(e, true);
    await t.drag(find.byType(PlayerScreen), const Offset(0, 260));
    await settle(t, 10);
    final share = find.bySemanticsLabel('Share').hitTestable();
    expect(share, findsNothing);
    await shoot(t, 'under-4-plain');
    await t.drag(find.byType(PlayerScreen), const Offset(0, -60));
    await settle(t, 10);
    expect(share, findsOneWidget);
    expect(find.text('Up Next'), findsNothing);
    expect(find.byType(NextRow), findsNothing);
    await shoot(t, 'under-5-pulled');
    await t.drag(find.byType(PlayerScreen), const Offset(0, 260));
    await settle(t, 10);

    await t.tap(find.text(app.podcasts.show(e.show)!.title).last);
    await settle(t);
    await shoot(t, 'under-6-names');
    expect(find.text('Go to Episode'), findsOneWidget);
    await t.tap(find.text('Go to Podcast'));
    await settle(t, 10);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.byType(ShowScreen), findsOneWidget);

    await t.runAsync(() => app.player.playBook(bookOf('li1')));
    await settle(t);
    unawaited(openPlayer(t.element(find.byType(ShowScreen))));
    await settle(t, 10);
    await t.drag(find.byType(PlayerScreen), const Offset(0, -260));
    await settle(t);
    await shoot(t, 'under-7-book');
    await t.tap(find.bySemanticsLabel('Add Bookmark').hitTestable());
    await settle(t);
    expect(
      app.library.marks(bookOf('li1').id).where((m) => m.isAudio),
      hasLength(2),
    );
    await t.drag(find.byType(PlayerScreen), const Offset(0, 260));
    await settle(t, 10);
    await t.tap(find.text('Jane Austen').hitTestable().last);
    await settle(t);
    await shoot(t, 'under-8-book-names');
    await t.tap(find.text('Go to Author'));
    await settle(t, 10);
    expect(find.byType(ShelfPage), findsOneWidget);
    await end(t);
  });

  /// An episode plays, and the others wait behind it.
  Future<List<Episode>> playFirst(WidgetTester t) async {
    await visit(t);
    for (final e in fresh.reversed) {
      app.podcasts.queue(e, 'next');
    }
    await t.runAsync(() => app.player.playEpisode(fresh.first));
    await settle(t);
    unawaited(openPlayer(t.element(find.byType(ReadingNow))));
    await settle(t, 10);
    return app.podcasts.upNext.skip(1).toList();
  }

  testWidgets('the star is at hand, share and download beneath', (t) async {
    await start(t);
    await playFirst(t);
    await t.drag(find.byType(PlayerScreen), const Offset(0, -260));
    await settle(t);
    await shoot(t, 'star-1-place');
    final star = t.getRect(find.bySemanticsLabel('Star').hitTestable());
    final share = t.getRect(find.bySemanticsLabel('Share').hitTestable());
    final load = t.getRect(find.bySemanticsLabel('Download').hitTestable());
    expect(star.bottom, lessThan(share.top));
    expect(share.right, lessThan(load.left));
    await t.tap(find.bySemanticsLabel('Star').hitTestable());
    await settle(t);
    expect(app.podcasts.state(app.podcasts.upNext.first.id).starred, isTrue);
    await end(t);
  });

  testWidgets('Up Next in the player is put in order and picked from', (
    t,
  ) async {
    await start(t);
    final line = await playFirst(t), pods = app.podcasts;
    List<String> ids(Iterable<Episode> list) => [for (final e in list) e.id];
    List<String> now() => ids(pods.upNext.skip(1));
    final row = find.byType(NextRow).hitTestable();
    Finder rowOf(Episode e) => find.byKey(ValueKey(e.id)).hitTestable();
    expect(row, findsNothing);
    await t.tap(find.bySemanticsLabel('Up next, notes and transcript'));
    await settle(t, 10);
    await shoot(t, 'line-1-rows');

    // By its handle, one place down.
    await t.timedDrag(
      find.descendant(of: row.at(0), matching: find.byType(Handle)),
      const Offset(0, 75),
      const Duration(milliseconds: 500),
    );
    await settle(t);
    expect(now().take(2), ids([line[1], line[0]]));

    // A swipe to the right, to the top and further to the bottom.
    await t.drag(rowOf(line[2]), const Offset(110, 0));
    await settle(t);
    expect(now().first, line[2].id);
    expect(pods.upNext.first.id, app.player.now!.id);
    await t.drag(rowOf(line[2]), const Offset(200, 0));
    await settle(t);
    expect(now().last, line[2].id);
    await t.drag(rowOf(line[1]), const Offset(-110, 0));
    await settle(t);
    expect(now(), isNot(contains(line[1].id)));

    // A tap shows what it is about, and what can be done with it.
    await t.tap(rowOf(line[3]));
    await settle(t, 10);
    await shoot(t, 'line-2-card');
    expect(app.player.isNow(line[3].id), isFalse);
    // Streams are rid of their ads as well, unless that is turned off.
    expect(find.text('Download to Skip Ads'), findsNothing);
    app.settings.lookAhead = LookAhead.never;
    app.podcasts.star(line[3], true);
    await settle(t);
    expect(find.text('Download to Skip Ads'), findsOneWidget);
    await t.tap(find.text('To Top'));
    await settle(t);
    expect(now().first, line[3].id);
    expect(find.textContaining('Number 1 of'), findsOneWidget);
    await t.tap(find.text('To Bottom'));
    await settle(t);
    expect(now().last, line[3].id);
    await t.tap(find.bySemanticsLabel('Remove from Up Next').hitTestable());
    await settle(t);
    expect(now(), isNot(contains(line[3].id)));
    await t.tap(find.text('Play Next'));
    await settle(t);
    expect(now().first, line[3].id);
    await t.tap(find.bySemanticsLabel('Mark as played').hitTestable());
    await settle(t);
    expect(pods.state(line[3].id).played, isTrue);
    expect(now(), isNot(contains(line[3].id)));
    await shoot(t, 'line-3-played');
    await t.tap(find.text('Done'));
    await settle(t);

    // Several at once.
    await t.tap(find.bySemanticsLabel('More').hitTestable().last);
    await settle(t);
    await shoot(t, 'line-4-menu');
    await t.tap(find.text('Select Episodes'));
    await settle(t);
    final some = [now()[1], now()[2]];
    for (final id in some) {
      await t.tap(find.byKey(ValueKey(id)).hitTestable());
      await settle(t);
    }
    await shoot(t, 'line-5-picked');
    await t.longPress(find.byKey(ValueKey(some.last)).hitTestable());
    await settle(t);
    await t.tap(find.text('Select All Below'));
    await settle(t);
    expect(find.text('${now().length - 1} selected'), findsOneWidget);
    for (final id in now().skip(3)) {
      await t.tap(find.byKey(ValueKey(id)).hitTestable());
      await settle(t);
    }
    await t.tap(find.bySemanticsLabel('Move to top'));
    await settle(t);
    expect(now().take(2), some);

    // Holding one plays it, or a tap with the setting of Pocket Casts.
    await t.longPress(rowOf(pods.upNext[2]));
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await settle(t);
    expect(app.player.isNow(some[1]), isTrue);
    app.settings.tapPlays = true;
    final last = pods.upNext[2];
    await t.tap(rowOf(last));
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await settle(t);
    expect(app.player.isNow(last.id), isTrue);
    await end(t);
  });
}
