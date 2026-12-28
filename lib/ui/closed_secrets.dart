import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/device.dart';
import '../services/secrets.dart';
import '../services/services.dart';
import 'common/app_scope.dart';
import 'common/format.dart';
import 'common/kit.dart';
import 'common/theme.dart';

typedef Missing = ({String name, String effect});

/// What the user has set up that does not work without the saved sign-ins.
List<Missing> missingWithoutSecrets(Services app) {
  final store = app.store;
  bool on(String key) => store.setting<bool>(key) == true;
  bool wasShown(String id) =>
      store.setting<List>('calendars_$id') != null &&
      !app.calendars.isConnected(id);
  final waiting = store.pendingCount;
  return [
    if (store.isSignedIn && store.api == null)
      (
        name: 'Todoist',
        effect: waiting == 0
            ? 'Nothing new arrives. What you change here is sent later.'
            : 'Nothing new arrives. ${plural(waiting, 'change')} '
                  '${waiting == 1 ? 'waits' : 'wait'} here to be sent.',
      ),
    if (store.vault == null &&
        ['todoist', 'notion', 'caldav', 'backup'].any((l) => on('lock_$l')))
      (
        name: 'Your privacy key',
        effect: 'Locked text cannot be opened or sent.',
      ),
    if (store.module('notion')['source'] != null && !app.notion.hasToken)
      (name: 'Notion', effect: 'Tasks, events and files do not sync.'),
    if (wasShown('icloud')) (name: 'iCloud Calendar', effect: _calendar),
    if (wasShown('google')) (name: 'Google Calendar', effect: _calendar),
    if (on('calendar_apple') && !app.calendars.isConnected('apple'))
      (name: Device.calendars, effect: _calendar),
    if (store.setting<String>('caldav_run') != null && !app.caldav.isActive)
      (name: 'Your task server', effect: 'Its lists do not sync.'),
  ];
}

const _calendar = 'Its events do not sync. Those already brought in stay.';

bool _isShown = false;

/// Says what the system refused, what that switches off, and how to allow it.
Future<void> showClosedSecrets(BuildContext context) async {
  if (_isShown) return;
  _isShown = true;
  try {
    await showSheet<void>(context, (_) => const _ClosedSecrets());
  } finally {
    _isShown = false;
  }
}

class _ClosedSecrets extends StatefulWidget {
  const _ClosedSecrets();
  @override
  State<_ClosedSecrets> createState() => _ClosedSecretsState();
}

class _ClosedSecretsState extends State<_ClosedSecrets> {
  bool _busy = false;
  bool _again = false;

  /// Stays the same while the system asks once more.
  late SecretsClosed? _problem = context.app.secrets.problem;
  late List<Missing> _missing = missingWithoutSecrets(context.app);

  Future<void> _retry() async {
    final app = context.app;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _again = false;
    });
    final open = await app.openSecrets();
    if (!mounted) return;
    if (open) {
      Navigator.of(context).pop();
      toastOn(messenger, 'Canto has access again');
      return;
    }
    setState(() {
      _busy = false;
      _again = true;
      _problem = app.secrets.problem;
      _missing = missingWithoutSecrets(app);
    });
  }

  @override
  Widget build(BuildContext context) {
    final small = context.type.bodySmall;
    final mac = Device.isMac;
    final wide = Wide.of(context);
    final declined = _problem?.isDeclined ?? true;
    final signedIn = context.store.isSignedIn;
    final cause = switch (_problem?.cause) {
      PlatformException(:final message?) => message,
      final cause => '$cause',
    };
    return SheetBody(
      title: 'No access to',
      second: mac ? 'your keychain' : 'your sign-ins',
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_again)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  'Still no access',
                  textAlign: TextAlign.center,
                  style: small?.copyWith(color: context.ink.danger),
                ),
              ),
            ),
          BlockButton('Try again', busy: _busy, onPressed: _retry),
        ],
      ),
      children: [
        Text(
          mac
              ? 'Your sign-ins and your privacy key are in the keychain of this '
                    'Mac, never in a file. ${declined ? 'macOS asked whether Canto may read them, and that was declined.' : 'macOS did not let Canto read them.'}'
              : 'Your sign-ins and your privacy key are in the key storage of '
                    'this $deviceName, which did not let Canto read them.',
          style: small,
        ),
        if (!declined) ...[const Gap(8), Text(cause, style: small)],
        if (_missing.isEmpty) ...[
          const Gap(12),
          Text(
            'Nothing you use needs them right now. Signing in to Todoist, '
            'Notion or a calendar does.',
            style: small,
          ),
        ] else ...[
          const Heading('Off', 'until then'),
          for (final m in _missing)
            Line(title: m.name, subtitle: m.effect, icon: LucideIcons.cloudOff),
        ],
        const Heading('Still', 'works'),
        if (wide) const Gap(8),
        Text(
          'Tasks, events, focus and habits on this $deviceName. Nothing was '
          'deleted${signedIn ? ', and you are not signed out' : ''}.',
          style: small,
        ),
        if (mac) ...[
          const Heading('How to', 'allow it'),
          if (wide) const Gap(8),
          Text(
            'Choose Try again, enter the password you log in to this Mac with, '
            'and click Always Allow. The first time, macOS may ask once for '
            'each sign-in.\n\n'
            'It asks again after an update, because Canto is not signed with a '
            'paid Apple account and every version looks like a new app.',
            style: small,
          ),
        ],
      ],
    );
  }
}

/// Opens the explanation once, as soon as the system refuses something in use.
mixin TellsClosedSecrets<T extends StatefulWidget> on State<T> {
  late final SecretGate _gate = context.app.secrets;
  bool _told = false;

  @override
  void initState() {
    super.initState();
    _gate.addListener(_tell);
    WidgetsBinding.instance.addPostFrameCallback((_) => _tell());
  }

  @override
  void dispose() {
    _gate.removeListener(_tell);
    super.dispose();
  }

  void _tell() {
    if (_told || !_gate.isClosed || !mounted) return;
    if (missingWithoutSecrets(context.app).isEmpty) return;
    _told = true;
    unawaited(showClosedSecrets(context));
  }
}
