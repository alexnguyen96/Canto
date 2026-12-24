import 'dart:async';

import 'package:canto/data/settings.dart';
import 'package:canto/podcasts/models.dart';
import 'package:canto/ui/player.dart';
import 'package:canto/ui/player_sheets.dart';
import 'package:canto/ui/reading_now.dart';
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

    app.podcasts.mark(e, 75, 'Where the lamp speaks');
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
}
