import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/device.dart';
import 'data/storage.dart';
import 'services/services.dart';
import 'ui/common/app_scope.dart';
import 'ui/common/kit.dart';
import 'ui/lock_gate.dart';
import 'ui/onboarding.dart';
import 'ui/shell.dart';
import 'ui/common/theme.dart';
import 'ui/common/paper.dart';

Future<void> main() async {
  CantoBinding.ensureInitialized();
  // Its own menu would cover the app's.
  if (kIsWeb) await BrowserContextMenu.disableContextMenu();
  if (!await claimStorage()) return runApp(const _OtherTab());
  final services = Services(storage: createStorage());
  runApp(CantoApp(services));
  await services.start();
}

class CantoApp extends StatefulWidget {
  const CantoApp(this.services, {super.key});
  final Services services;
  @override
  State<CantoApp> createState() => _CantoAppState();
}

class _CantoAppState extends State<CantoApp> {
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onResume: widget.services.resumed,
      onHide: widget.services.saveNow,
    );
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppScope(
    services: widget.services,
    child: Builder(
      builder: (context) {
        final store = context.store;
        final accent = store.setting<String>('accent') ?? 'brick';
        Paper.read(store, widget.services.focus);
        return MaterialApp(
          title: 'Canto',
          debugShowCheckedModeBanner: false,
          scrollBehavior: Paper.isOn
              ? const PaperScroll()
              : const PointerScroll(),
          themeMode: switch (store.setting<String>('theme')) {
            _ when Paper.isOn => ThemeMode.light,
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          theme: cantoTheme(Brightness.light, accent: accent),
          darkTheme: cantoTheme(Brightness.dark, accent: accent),
          highContrastTheme: cantoTheme(
            Brightness.light,
            accent: accent,
            highContrast: true,
          ),
          highContrastDarkTheme: cantoTheme(
            Brightness.dark,
            accent: accent,
            highContrast: true,
          ),
          themeAnimationDuration: Paper.isOn ? Duration.zero : Motion.state,
          builder: (context, child) => Paper.wrap(
            context,
            // For pages without an app bar.
            AnnotatedRegion(
              value: context.isDark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark,
              child: _BelowTitleBar(
                child: LockGate(
                  child: DismissKeyboard(
                    onEmptyTap: Device.isMac ? _BelowTitleBar.clicked : null,
                    child: child!,
                  ),
                ),
              ),
            ),
          ),
          home: !store.isLoaded
              ? const Scaffold()
              : store.mode == 'signed_out'
              ? const Onboarding()
              : const Shell(),
        );
      },
    ),
  );
}

/// On a Mac the content also fills the title bar, so its color goes up to the
/// edge. Flutter does not know about the window's buttons there, so the pages
/// are told like about the status bar of a phone.
class _BelowTitleBar extends StatelessWidget {
  const _BelowTitleBar({required this.child});
  final Widget child;

  static const _height = EdgeInsets.only(top: 28);
  static const _window = MethodChannel('canto/window');

  /// Between its buttons, the bar of a page belongs to the title bar too. The
  /// window knows whether this was the second click of a double click, at the
  /// speed set in System Settings.
  static void clicked(TapUpDetails tap) {
    if (tap.globalPosition.dy > _height.top + 52) return;
    unawaited(_window.invokeMethod<void>('barClicked'));
  }

  @override
  Widget build(BuildContext context) {
    if (!Device.isMac) return child;
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding + _height,
        viewPadding: media.viewPadding + _height,
      ),
      child: child,
    );
  }
}

/// The app is already open elsewhere in this browser.
class _OtherTab extends StatelessWidget {
  const _OtherTab();

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Canto',
    debugShowCheckedModeBanner: false,
    theme: cantoTheme(Brightness.light),
    darkTheme: cantoTheme(Brightness.dark),
    home: const Scaffold(
      body: Center(
        child: EmptyState(
          first: 'Open in',
          second: 'another tab',
          body: 'Close the other tab, then reload this one.',
          art: 'desk',
        ),
      ),
    ),
  );
}
