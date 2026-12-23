import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart'
    show DefaultMaterialLocalizations, ThemeMode;
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:http/http.dart' as http;

import 'app.dart';
import 'data/files.dart';
import 'data/secrets.dart';
import 'data/storage.dart';
import 'player/engine.dart';
import 'player/system.dart';
import 'ui/home.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _licences();
  if (!await claimStorage()) return runApp(const _OtherTab());
  final services = Services(
    storage: createStorage(),
    secrets: const KeychainSecrets(),
    files: createFiles(),
    client: http.Client(),
    engine: JustAudioEngine(),
  );
  await services.load();
  runApp(CantoApp(services));
  // Neither of these keeps the shelves waiting.
  unawaited(
    SystemControls.start(services.player, services.files, () async {
      final cover = services.player.cover;
      return cover == null ? null : services.covers.file(cover);
    }).then((_) {}, onError: (Object e) => debugPrint('Controls: $e')),
  );
  unawaited(services.refresh());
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
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
            theme: themeOf(brightness),
            // The licence page is Material's.
            localizationsDelegates: const [
              DefaultCupertinoLocalizations.delegate,
              DefaultMaterialLocalizations.delegate,
              DefaultWidgetsLocalizations.delegate,
            ],
            scrollBehavior: const _Scrolls(),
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
                child: child!,
              ),
            ),
            home: widget.home ?? Home.create(),
          );
        },
      ),
    );
  }
}

/// Lists follow the mouse and the pen as they follow a finger.
class _Scrolls extends CupertinoScrollBehavior {
  const _Scrolls();
  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();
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
