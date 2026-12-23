import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'data/covers.dart';
import 'data/downloads.dart';
import 'data/files.dart';
import 'data/library.dart';
import 'data/secrets.dart';
import 'data/settings.dart';
import 'data/storage.dart';
import 'player/engine.dart';
import 'player/player.dart';
import 'podcasts/podcasts.dart';

export 'podcasts/podcasts.dart' show EpisodeSound, PocketAccount;

/// Everything the screens work with.
class Services {
  Services({
    required this.storage,
    required this.secrets,
    required this.files,
    required this.client,
    required AudioEngine engine,
  }) {
    settings = Settings(storage);
    downloads = Downloads(storage, files);
    covers = Covers(client, files);
    library = Library(
      storage: storage,
      secrets: secrets,
      client: client,
      files: files,
      settings: settings,
      downloads: downloads,
    );
    podcasts = Podcasts(
      storage: storage,
      secrets: secrets,
      client: client,
      files: files,
      settings: settings,
      downloads: downloads,
      library: library,
    );
    player = Player(
      engine: engine,
      library: library,
      podcasts: podcasts,
      settings: settings,
      files: files,
      downloads: downloads,
    );
  }

  final Storage storage;
  final SecretStore secrets;
  final LocalFiles files;
  final http.Client client;
  late final Settings settings;
  late final Downloads downloads;
  late final Covers covers;
  late final Library library;
  late final Podcasts podcasts;
  late final Player player;

  Future<void> load() async {
    await settings.load();
    await downloads.load();
    await library.load();
    await podcasts.load();
  }

  /// Everything new from everywhere.
  Future<void> refresh() async {
    await library.sync();
    await podcasts.refresh();
  }

  Future<void> flush() async {
    await player.flush();
    await library.flush();
    await podcasts.flush();
    await downloads.flush();
  }
}

class App extends InheritedWidget {
  const App({super.key, required this.services, required super.child});
  final Services services;

  static Services of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<App>()!.services;

  @override
  bool updateShouldNotify(App old) => false;
}
