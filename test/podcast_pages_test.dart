import 'package:canto/podcasts/choices.dart';
import 'package:canto/ui/episode_lists.dart';
import 'package:canto/ui/episodes.dart';
import 'package:canto/ui/playlist_pages.dart';
import 'package:canto/ui/podcast_pages.dart';
import 'package:canto/ui/podcasts_page.dart';
import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

void main() {
  quietSystem();

  for (final (label, size) in [('phone', phone), ('mac', mac)]) {
    testWidgets('podcast pages, $label', (t) async {
      await start(t, size: size);
      final pods = app.podcasts, night = pods.shows[1];
      pods
        ..saveFolder(
          const Folder(id: 'f1', name: 'Evenings'),
          pods.shows.take(2).map((s) => s.id),
        )
        ..queueAll(fresh, 'last')
        ..star(fresh[1], true)
        ..setPlayed(fresh[2], true)
        ..mark(fresh[3], 754, 'A letter worth hearing twice');
      await visit(t, const PodcastsPage());
      expect(find.text('New Releases'), findsOneWidget);
      await shoot(t, 'pod-$label-1-home');
      app.settings.showList = true;
      await visit(t, const FolderPage('f1'));
      expect(find.text('Evenings'), findsWidgets);
      await shoot(t, 'pod-$label-2-folder');
      await visit(t, PlaylistPage(pods.playlists.first.id));
      await shoot(t, 'pod-$label-3-playlist');
      await t.tap(find.text('Edit'));
      await settle(t);
      expect(find.textContaining('right now'), findsNothing);
      await shoot(t, 'pod-$label-4-edit');
      await t.tap(find.text('Save'));
      await settle(t);
      await visit(t, const UpNextPage());
      await shoot(t, 'pod-$label-5-upnext');
      await visit(t, const YourEpisodes());
      await shoot(t, 'pod-$label-6-yours');
      await visit(t, const BookmarksPage());
      expect(find.text('12:34'), findsOneWidget);
      await shoot(t, 'pod-$label-7-bookmarks');
      await visit(t, const DownloadsPage());
      expect(find.text('Nothing here'), findsOneWidget);
      await visit(t, const HistoryPage());
      await visit(t, const StarredPage());
      expect(find.byType(EpisodeTile), findsOneWidget);

      pods.choose(night.id, Pref.group, Grouping.unplayed.index);
      await visit(t, ShowScreen(night));
      await shoot(t, 'pod-$label-9-show');
      await t.tap(find.bySemanticsLabel('Settings for this show'));
      await settle(t);
      await t.tap(find.text('Own Speed and Effects'));
      await settle(t);
      await shoot(t, 'pod-$label-10-settings');
      await end(t);
    });
  }

  testWidgets('swiping and picking episodes', (t) async {
    await start(t);
    final pods = app.podcasts, list = [...fresh];
    await visit(t, PlaylistPage(pods.playlists.first.id));
    final tile = find.byType(EpisodeTile);
    // A short way to the right puts it next, further puts it last.
    await t.drag(tile.at(0), const Offset(100, 0));
    await settle(t);
    expect(pods.upNext.single.id, list[0].id);
    await t.drag(tile.at(1), const Offset(190, 0));
    await settle(t);
    expect(pods.upNext.last.id, list[1].id);
    await t.drag(tile.at(2), const Offset(-100, 0));
    await settle(t);
    expect(pods.state(list[2].id).archived, isTrue);
    expect(pods.episodesOf(pods.playlists.first), hasLength(list.length - 1));

    await t.tap(find.bySemanticsLabel('More'));
    await settle(t);
    await t.tap(find.text('Select Episodes'));
    await settle(t);
    await t.tap(find.text('Select All'));
    await settle(t);
    await shoot(t, 'page-select');
    await t.tap(find.bySemanticsLabel('Mark as played'));
    await settle(t);
    expect(pods.state(list[0].id).played, isTrue);
    expect(find.text('Nothing here'), findsOneWidget);
    await end(t);
  });
}
