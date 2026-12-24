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
  quiet();

  for (final (label, size) in [
    ('phone', phone),
    ('small', small),
    ('mac', mac),
  ]) {
    testWidgets('the tabs, $label', (t) async {
      await start(t, size: size);
      await visit(t);
      expect(find.text('Reading Now'), findsWidgets);
      await shoot(t, '$label-1-now');
      final wide = size == mac;
      for (final tab in ['Books', 'Audiobooks', 'Podcasts', 'Search']) {
        final f = find.text(tab);
        await t.tap(wide ? f.first : f.last, warnIfMissed: false);
        await settle(t);
        await shoot(t, '$label-2-${tab.toLowerCase()}');
      }
      await end(t);
    });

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
      await t.tap(find.text('Chapter 8').last);
      await settle(t, 10);
      expect(find.text('Bookmarks'), findsOneWidget);
      await shoot(t, '$label-5-chapters');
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
    for (final tab in ['Chapters', 'Up Next', 'Bookmarks', 'Notes']) {
      await t.tap(find.text(tab).last);
      await settle(t);
      await shoot(t, 'night-5-${tab.toLowerCase().replaceAll(' ', '')}');
    }
    expect(find.textContaining('Tonight'), findsOneWidget);
    await end(t);
  });
}
