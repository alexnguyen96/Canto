import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart'
    show DefaultMaterialLocalizations, ThemeMode;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'app.dart';
import 'data/files.dart';
import 'data/secrets.dart';
import 'data/storage.dart';
import 'device/device.dart';
import 'player/engine.dart';
import 'player/system.dart';
import 'player/video.dart';
import 'reader/keys.dart';
import 'ui/eink.dart';
import 'ui/home.dart';
import 'ui/podcast_pages.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _licences();
  if (!await claimStorage()) return runApp(const _OtherTab());
  final services = _services(SwitchingEngine(JustAudioEngine()));
  await services.load();
  runApp(CantoApp(services));
  // None of these keeps the shelves waiting.
  services.device.listen(
    onOpen: (what) => _open(services, what),
    onRefresh: () async {
      await services.refresh();
      await services.flush();
    },
  );
  unawaited(
    SystemControls.start(services.player, services.files, () async {
      final cover = services.player.cover;
      return cover == null ? null : services.covers.file(cover);
    }).then((_) {}, onError: (Object e) => debugPrint('Controls: $e')),
  );
  unawaited(services.refresh());
  unawaited(services.finishDownloads());
  // The Mac and the web are open for days.
  Timer.periodic(const Duration(minutes: 30), (_) => services.refresh());
}

Services _services(AudioEngine engine) => Services(
  storage: createStorage(),
  secrets: const KeychainSecrets(),
  files: createFiles(),
  client: http.Client(),
  device: Device.here(),
  engine: engine,
);

/// Runs without a screen, when an iPhone wakes a closed app to look for new
/// episodes. See AppDelegate.swift.
@pragma('vm:entry-point')
Future<void> lookForEpisodes() async {
  WidgetsFlutterBinding.ensureInitialized();
  final services = _services(NoEngine());
  try {
    await services.load();
    await services.refresh();
    // New downloads are handed to the system in a moment.
    await Future<void>.delayed(const Duration(seconds: 2));
    await services.flush();
  } finally {
    await services.device.done();
  }
}

/// Opens what a notice tells of, once there is a screen to open it on.
void _open(Services services, String what, [int tries = 40]) {
  final cut = what.indexOf(':'), id = what.substring(cut + 1);
  final pods = services.podcasts;
  final page = switch (what.substring(0, cut)) {
    'episode' => switch (pods.episode(id)) {
      final e? => EpisodePage(e),
      null => null,
    },
    _ => switch (pods.show(id)) {
      final s? => ShowScreen(s),
      null => null,
    },
  };
  if (page != null && Home.openOver(page) || tries == 0) return;
  Timer(
    const Duration(milliseconds: 250),
    () => _open(services, what, tries - 1),
  );
}

/// What the app is made of, shown under Settings, Licences.
void _licences() {
  LicenseRegistry.addLicense(() async* {
    for (final (name, file) in const [
      ('Canto', 'LICENSE'),
      ('Canto, parts by others', 'NOTICE.md'),
      ('Absorb', 'LICENSES/GPL-3.0.txt'),
      ('Source Serif, Inter', 'assets/fonts/LICENSE.txt'),
    ]) {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString(file));
    }
  });
}

class CantoApp extends StatefulWidget {
  const CantoApp(this.services, {super.key, this.home});
  final Services services;

  /// Instead of the tabs, to show one screen in a test.
  final Widget? home;

  @override
  State<CantoApp> createState() => _CantoAppState();
}

class _CantoAppState extends State<CantoApp> {
  late final AppLifecycleListener _life;
  DateTime _refreshed = DateTime.now();

  @override
  void initState() {
    super.initState();
    final s = widget.services;
    volumeTurns = () => s.settings.volumeKeys && !s.player.playing;
    HardwareKeyboard.instance.addHandler(_onKey);
    _life = AppLifecycleListener(
      onHide: () => unawaited(widget.services.flush()),
      onResume: () {
        if (DateTime.now().difference(_refreshed).inMinutes < 10) return;
        _refreshed = DateTime.now();
        unawaited(widget.services.refresh());
      },
      onExitRequested: () async {
        await widget.services.flush();
        return ui.AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _life.dispose();
    super.dispose();
  }

  bool _onKey(KeyEvent e) =>
      widget.services.settings.paper && ListPages.onKey(e);

  @override
  Widget build(BuildContext context) {
    // Android wakes the app without a screen to look for new episodes.
    if (MediaQuery.sizeOf(context).isEmpty) return const SizedBox();
    final s = widget.services.settings;
    return App(
      services: widget.services,
      child: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final brightness = switch (s.theme) {
            _ when s.paper => Brightness.light,
            ThemeMode.light => Brightness.light,
            ThemeMode.dark => Brightness.dark,
            ThemeMode.system => MediaQuery.platformBrightnessOf(context),
          };
          return CupertinoApp(
            title: 'Canto',
            debugShowCheckedModeBanner: false,
            theme: themeOf(brightness, eink: s.paper),
            // The licence page is Material's.
            localizationsDelegates: const [
              DefaultCupertinoLocalizations.delegate,
              DefaultMaterialLocalizations.delegate,
              DefaultWidgetsLocalizations.delegate,
            ],
            scrollBehavior: Scrolls(pages: s.paper),
            builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
              value:
                  (brightness == Brightness.dark
                          ? SystemUiOverlayStyle.light
                          : SystemUiOverlayStyle.dark)
                      .copyWith(
                        statusBarColor: const Color(0x00000000),
                        systemNavigationBarColor: const Color(0x00000000),
                      ),
              child: MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(disableAnimations: s.paper ? true : null),
                child: Eink(on: s.paper, child: child!),
              ),
            ),
            home: widget.home ?? Home.create(),
          );
        },
      ),
    );
  }
}

/// A second browser tab would write its older data over the first one's.
class _OtherTab extends StatelessWidget {
  const _OtherTab();

  @override
  Widget build(BuildContext context) => CupertinoApp(
    title: 'Canto',
    debugShowCheckedModeBanner: false,
    theme: themeOf(MediaQuery.platformBrightnessOf(context)),
    home: Builder(
      builder: (context) => CupertinoPageScaffold(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: Text(
              'Canto is open in another tab.\nClose that one, then load this '
              'page again.',
              textAlign: TextAlign.center,
              style: context.body.copyWith(height: 1.5),
            ),
          ),
        ),
      ),
    ),
  );
}
