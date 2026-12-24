import 'dart:async';

import 'package:canto/core/models.dart';
import 'package:canto/data/downloads.dart';
import 'package:canto/data/settings.dart';
import 'package:canto/podcasts/models.dart';
import 'package:canto/ui/library_page.dart';
import 'package:canto/ui/player.dart';
import 'package:canto/ui/player_sheets.dart';
import 'package:canto/ui/podcast_pages.dart';
import 'package:canto/ui/reading_now.dart';
import 'package:canto/ui/widgets.dart';
import 'package:flutter/material.dart' show ThemeMode;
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
    expect(star.hitTestable(), findsNothing);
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
    for (final name in ['Starred', 'Download', 'Share']) {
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

    // Without chapters, what plays next.
    final r = app.player.recording!;
    app.player.recording = Recording(
      tracks: r.tracks,
      chapters: const [],
      duration: r.duration,
    );
    app.podcasts.star(e, true);
    await settle(t);
    expect(find.byType(NextRow).hitTestable(), findsWidgets);
    await shoot(t, 'under-4-next');
    await t.drag(find.byType(PlayerScreen), const Offset(0, 260));
    await settle(t, 10);
    await shoot(t, 'under-5-rest');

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
}
