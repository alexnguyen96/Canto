import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode, showLicensePage;
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/settings.dart';
import '../servers/api.dart';
import 'player.dart';
import 'theme.dart';
import 'widgets.dart';

const _source = 'https://github.com/alexnguyen96/Pocket';

Future<void> openSettings(BuildContext context) =>
    showSheet<void>(context, (_) => const SettingsSheet());

Future<void> openSignIn(BuildContext context, {Account? again}) =>
    showSheet<void>(context, (_) => SignInSheet(again: again));

class SettingsSheet extends StatelessWidget {
  const SettingsSheet({super.key});

  @override
  Widget build(BuildContext context) => Navigator(
    onGenerateRoute: (_) =>
        PageRouteBuilder<void>(pageBuilder: (_, _, _) => const _Root()),
  );
}

/// A page within the sheet.
class _Page extends StatelessWidget {
  const _Page(this.title, this.children, {this.root = false});
  final String title;
  final List<Widget> children;
  final bool root;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.colors.card,
    child: Column(
      children: [
        SheetBar(
          title,
          leading: root
              ? null
              : IconTap(
                  CupertinoIcons.chevron_back,
                  label: 'Back',
                  onTap: () => Navigator.pop(context),
                ),
          onDone: () => Navigator.of(context, rootNavigator: true).pop(),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.only(
              top: 8,
              bottom: 40 + MediaQuery.paddingOf(context).bottom,
            ),
            children: children,
          ),
        ),
      ],
    ),
  );
}

Future<void> _choose<T>(
  BuildContext context,
  Map<T, String> options,
  T now,
  ValueChanged<T> onPick,
) => showMenuAt(context, [
  for (final e in options.entries)
    MenuItem(e.value, () => onPick(e.key), checked: e.key == now),
]);

/// A row that opens a menu of values.
class _Pick<T> extends StatelessWidget {
  const _Pick(this.title, this.options, this.now, this.onPick);
  final String title;
  final Map<T, String> options;
  final T now;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) => GroupRow(
      title,
      value: options[now] ?? '$now',
      trailing: Padding(
        padding: const EdgeInsets.only(left: 6),
        child: Icon(
          CupertinoIcons.chevron_up_chevron_down,
          size: 14,
          color: context.colors.dim,
        ),
      ),
      onTap: () => _choose(context, options, now, onPick),
    ),
  );
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), s = app.settings, lib = app.library;
    return ListenableBuilder(
      listenable: Listenable.merge([s, lib, app.podcasts, app.downloads]),
      builder: (context, _) => _Page('Settings', root: true, [
        Group(
          title: 'Servers',
          children: [
            for (final a in lib.accounts)
              if (a.kind != ServerKind.device)
                GroupRow(
                  a.serverName,
                  about:
                      lib.problems[a.id] ??
                      (lib.syncing.contains(a.id)
                          ? 'Looking for books…'
                          : '${a.user}, ${Uri.tryParse(a.url)?.host ?? a.url}'),
                  onTap: () => push(context, _AccountPage(a.id)),
                ),
            GroupRow('Add a Server…', onTap: () => openSignIn(context)),
          ],
        ),
        Group(
          title: 'Player',
          children: [
            GroupRow(
              'Player Colour',
              value: s.paper ? PlayerLook.white.label : s.look.label,
              onTap: () => push(context, const _LookPage()),
            ),
            _Pick(
              'Skip Back',
              {
                for (final n in const [10, 15, 30, 45, 60]) n: '$n seconds',
              },
              s.back,
              (v) => s.back = v,
            ),
            _Pick(
              'Skip Forward',
              {
                for (final n in const [10, 15, 30, 45, 60]) n: '$n seconds',
              },
              s.forward,
              (v) => s.forward = v,
            ),
            SwitchRow(
              'Slider Covers the Whole Book',
              s.whole,
              (v) => s.whole = v,
              about: 'Instead of the chapter. The lock screen too.',
            ),
          ],
        ),
        Group(
          title: 'Podcasts',
          children: [
            GroupRow(
              'Skipping Ads',
              value: s.skipAds || s.skipSponsors ? 'On' : 'Off',
              onTap: () => push(context, const _AdsPage()),
            ),
            GroupRow(
              'Pocket Casts',
              value: kIsWeb
                  ? 'Not on the web'
                  : app.podcasts.pocketCasts.isSignedIn
                  ? app.podcasts.account ?? 'Signed in'
                  : 'Sign In',
              onTap: () => push(context, const _PocketCastsPage()),
            ),
            _Pick(
              'Keep Offline',
              {for (final k in KeepOffline.values) k: k.label},
              s.keep,
              (v) {
                s.keep = v;
                unawaited(app.podcasts.keepOffline());
              },
            ),
            if (s.keep != KeepOffline.nothing)
              _Pick(
                'How Many',
                {
                  for (final n in const [3, 5, 10, 20]) n: '$n episodes',
                },
                s.keepCount,
                (v) {
                  s.keepCount = v;
                  unawaited(app.podcasts.keepOffline());
                },
              ),
            SwitchRow(
              'Delete Played Downloads',
              s.deletePlayed,
              (v) => s.deletePlayed = v,
            ),
          ],
        ),
        Group(
          title: 'Appearance',
          footer:
              'Paper mode is for e-ink screens: plain black on white, and '
              'nothing moves.',
          children: [
            _Pick(
              'Appearance',
              const {
                ThemeMode.system: 'Automatic',
                ThemeMode.light: 'Light',
                ThemeMode.dark: 'Dark',
              },
              s.theme,
              (v) => s.theme = v,
            ),
            SwitchRow('Paper Mode', s.paper, (v) => s.paper = v),
          ],
        ),
        Group(
          title: 'Storage',
          children: [
            GroupRow(
              'Downloads',
              value: bytes(app.downloads.size),
              onTap: app.downloads.size == 0
                  ? null
                  : () => push(context, const _StoragePage()),
            ),
          ],
        ),
        Group(
          title: 'About',
          children: [
            const GroupRow('Version', value: appVersion),
            GroupRow(
              'Source Code',
              onTap: () => launchUrl(
                Uri.parse(_source),
                mode: LaunchMode.externalApplication,
              ),
            ),
            GroupRow(
              'Licences',
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'Canto',
                applicationVersion: appVersion,
                useRootNavigator: true,
              ),
            ),
          ],
        ),
      ]),
    );
  }
}

class _LookPage extends StatelessWidget {
  const _LookPage();

  @override
  Widget build(BuildContext context) => const _Page('Player Colour', [
    Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 14), child: LookChoice()),
    _LookNote(),
  ]);
}

class _LookNote extends StatelessWidget {
  const _LookNote();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 28),
    child: Text(
      'All but the last paint the player, the small player and their lists in '
      'two colours only: one ground, one ink.',
      style: context.note.copyWith(height: 1.4),
    ),
  );
}

class _AdsPage extends StatelessWidget {
  const _AdsPage();

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => _Page('Skipping Ads', [
        Group(
          footer:
              'Downloaded episodes are checked on this device. The player '
              'passes over what is found; the files stay whole, so times match '
              'your other apps. Streamed episodes play as they come.',
          children: [
            SwitchRow(
              'Inserted Ads',
              s.skipAds,
              (v) => s.skipAds = v,
              about: 'Spots that were cut into the recording',
            ),
            SwitchRow(
              'Sponsor Reads',
              s.skipSponsors,
              (v) => s.skipSponsors = v,
              about: 'Found with transcripts, chapters and SponsorBlock',
            ),
            SwitchRow(
              'Promotions',
              s.skipPromos,
              (v) => s.skipPromos = v,
              about: "Of the show's own memberships and other shows",
            ),
          ],
        ),
        Group(
          footer:
              'Ads differ from download to download, the show does not. A '
              'second copy finds more, and takes twice the data.',
          children: [
            SwitchRow(
              'Compare with a Second Copy',
              s.secondCopy,
              (v) => s.secondCopy = v,
            ),
          ],
        ),
      ]),
    );
  }
}

class _PocketCastsPage extends StatefulWidget {
  const _PocketCastsPage();
  @override
  State<_PocketCastsPage> createState() => _PocketCastsPageState();
}

class _PocketCastsPageState extends State<_PocketCastsPage> {
  final _email = TextEditingController(), _password = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await App.of(context).podcasts.signIn(_email.text, _password.text);
    } on ServerException catch (e) {
      _problem = e.status == 401 || e.status == 400
          ? 'The email or the password is wrong.'
          : e.message;
    } catch (e) {
      _problem = 'Pocket Casts cannot be reached.';
    }
    _password.clear();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts, s = app.settings;
    if (kIsWeb) {
      return const _Page('Pocket Casts', [
        Empty(
          'Not in a browser',
          'Pocket Casts does not let web pages sign in. The Canto apps for '
              'iPhone, Android and Mac can. Here you can follow shows by '
              'searching, or bring an OPML file along.',
        ),
      ]);
    }
    return ListenableBuilder(
      listenable: Listenable.merge([pods, s]),
      builder: (context, _) => _Page('Pocket Casts', [
        if (pods.pocketCasts.isSignedIn) ...[
          Group(
            footer:
                'Your shows, Up Next and stars go both ways. With this off, '
                'places and played marks only come from Pocket Casts.',
            children: [
              GroupRow('Account', value: pods.account),
              SwitchRow(
                'Send Places Too',
                s.twoWay,
                (v) => s.twoWay = v,
                about: 'Tells Pocket Casts what you hear in Canto',
              ),
            ],
          ),
          Group(
            children: [
              GroupRow(
                'Sign Out',
                destructive: true,
                onTap: () => pods.signOut(),
              ),
            ],
          ),
        ] else ...[
          Group(
            footer:
                'The password goes to Pocket Casts and is not kept. Canto is '
                'not made by Pocket Casts.',
            children: [
              AutofillGroup(
                child: Column(
                  children: [
                    Field(
                      _email,
                      'Email',
                      type: TextInputType.emailAddress,
                      fills: const [AutofillHints.username],
                    ),
                    Container(
                      height: .5,
                      margin: const EdgeInsets.only(left: 16),
                      color: context.colors.hair,
                    ),
                    Field(
                      _password,
                      'Password',
                      obscure: true,
                      last: true,
                      fills: const [AutofillHints.password],
                      onSubmitted: (_) => _signIn(),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_problem != null) _Problem(_problem!),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: PillButton(
              'Sign In',
              wide: true,
              busy: _busy,
              onTap: _signIn,
            ),
          ),
        ],
      ]),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 0, 32, 18),
    child: Text(text, style: context.small.copyWith(color: red, height: 1.35)),
  );
}

class _AccountPage extends StatefulWidget {
  const _AccountPage(this.id);
  final String id;
  @override
  State<_AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<_AccountPage> {
  Future<List<ServerLibrary>>? _libraries;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _libraries ??=
        App.of(context).library.servers[widget.id]?.libraries() ??
        Future.value(const []);
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library;
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        final a = lib.accounts.where((a) => a.id == widget.id).firstOrNull;
        if (a == null) return const _Page('', []);
        final count = lib.books.where((b) => b.account == a.id).length;
        return _Page(a.serverName, [
          if (lib.problems[a.id] case final p?) _Problem(p),
          Group(
            children: [
              GroupRow('Address', value: a.url),
              GroupRow('Signed in as', value: a.user),
              GroupRow('Books', value: '$count'),
            ],
          ),
          FutureBuilder(
            future: _libraries,
            builder: (context, snap) {
              final all = snap.data ?? const <ServerLibrary>[];
              return all.isEmpty
                  ? const SizedBox()
                  : Group(
                      title: 'Libraries',
                      children: [
                        for (final l in all)
                          SwitchRow(
                            l.name,
                            !a.hidden.contains(l.id),
                            (v) => lib.hide(a, l.id, !v),
                            about: l.podcasts ? 'Podcasts' : null,
                          ),
                      ],
                    );
            },
          ),
          Group(
            children: [
              GroupRow(
                'Look for New Books',
                chevron: false,
                trailing: lib.syncing.contains(a.id)
                    ? const CupertinoActivityIndicator()
                    : null,
                onTap: () => lib.sync(only: a.id),
              ),
              if (lib.problems.containsKey(a.id))
                GroupRow(
                  'Sign In Again…',
                  onTap: () => openSignIn(context, again: a),
                ),
            ],
          ),
          Group(
            children: [
              GroupRow(
                'Sign Out…',
                destructive: true,
                onTap: () async {
                  if (!await confirm(
                    context,
                    'Sign out of ${a.serverName}?',
                    'Its books and downloads leave this device. What the '
                        'server knows stays there.',
                    'Sign Out',
                  )) {
                    return;
                  }
                  if (app.player.now case final now?
                      when now.id.startsWith('${a.id}:')) {
                    await app.player.close();
                  }
                  if (context.mounted) Navigator.pop(context);
                  await lib.signOut(a);
                },
              ),
            ],
          ),
        ]);
      },
    );
  }
}

class _StoragePage extends StatelessWidget {
  const _StoragePage();

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), d = app.downloads;
    return ListenableBuilder(
      listenable: d,
      builder: (context, _) {
        final rows = <(String, String, int)>[];
        for (final k in d.keys) {
          final cut = k.indexOf(':');
          final kind = k.substring(0, cut), id = k.substring(cut + 1);
          final title = kind == 'episode'
              ? app.podcasts.episode(id)?.title
              : app.library.book(id)?.title;
          // Files opened from the device are the only copy.
          if (id.startsWith('${Account.device.id}:')) continue;
          rows.add((
            k,
            title ?? 'Something no longer in the library',
            d[k]!.size,
          ));
        }
        rows.sort((a, b) => b.$3.compareTo(a.$3));
        return _Page('Downloads', [
          Group(
            title: bytes(d.size),
            footer: rows.isEmpty
                ? 'What is left are the files you opened from this device.'
                : null,
            children: [
              for (final (key, title, size) in rows)
                GroupRow(
                  title,
                  about: bytes(size),
                  trailing: IconTap(
                    CupertinoIcons.trash,
                    label: 'Remove $title',
                    size: 18,
                    room: 36,
                    color: context.colors.dim,
                    onTap: () => d.remove(key),
                  ),
                ),
              if (rows.isNotEmpty)
                GroupRow(
                  'Remove All…',
                  destructive: true,
                  onTap: () async {
                    if (!await confirm(
                      context,
                      'Remove all downloads?',
                      'Everything can be downloaded again.',
                      'Remove',
                    )) {
                      return;
                    }
                    for (final (key, _, _) in rows) {
                      await d.remove(key);
                    }
                  },
                ),
            ],
          ),
        ]);
      },
    );
  }
}

/// Connects a server.
class SignInSheet extends StatefulWidget {
  const SignInSheet({super.key, this.again});
  final Account? again;
  @override
  State<SignInSheet> createState() => _SignInSheetState();
}

class _SignInSheetState extends State<SignInSheet> {
  late ServerKind _kind = widget.again?.kind ?? ServerKind.audiobookshelf;
  late final _url = TextEditingController(text: widget.again?.url),
      _user = TextEditingController(text: widget.again?.user),
      _password = TextEditingController();
  bool _busy = false, _key = false;
  String? _problem;

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await App.of(context).library
          .signIn(_kind, _url.text, _key ? '' : _user.text, _password.text);
      if (mounted) Navigator.pop(context);
      return;
    } on ServerException catch (e) {
      _problem = e.isOffline && kIsWeb
          ? '${e.message} In a browser, the server must also allow this page '
                'to talk to it.'
          : e.message;
    } on FormatException catch (e) {
      _problem = e.message;
    } catch (e) {
      debugPrint('$e');
      _problem =
          'The server answered in a way Canto does not know. Is the '
          'address right?';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final abs = _kind == ServerKind.audiobookshelf;
    Widget line() => Container(
      height: .5,
      margin: const EdgeInsets.only(left: 16),
      color: context.colors.hair,
    );
    return Column(
      children: [
        const SheetBar('Connect a Server', done: 'Cancel'),
        Expanded(
          child: ListView(
            padding: EdgeInsets.only(
              top: 8,
              bottom: 24 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                child: Choice<ServerKind>(
                  value: _kind,
                  options: const {
                    ServerKind.audiobookshelf: 'Audiobookshelf',
                    ServerKind.bookorbit: 'BookOrbit',
                  },
                  onChanged: (k) => setState(() {
                    _kind = k;
                    if (k == ServerKind.bookorbit) _key = false;
                  }),
                ),
              ),
              Group(
                footer: abs
                    ? 'The address you open Audiobookshelf at, such as '
                          'books.example.com or 192.168.1.20:13378.'
                    : 'The address you open BookOrbit at, such as '
                          'books.example.com or 192.168.1.20:3000.',
                children: [
                  AutofillGroup(
                    child: Column(
                      children: [
                        Field(
                          _url,
                          'Address',
                          type: TextInputType.url,
                          autofocus: widget.again == null,
                        ),
                        line(),
                        if (!_key) ...[
                          Field(
                            _user,
                            'Username',
                            fills: const [AutofillHints.username],
                          ),
                          line(),
                        ],
                        Field(
                          _password,
                          _key ? 'API key' : 'Password',
                          obscure: true,
                          last: true,
                          fills: _key ? null : const [AutofillHints.password],
                          onSubmitted: (_) => _signIn(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_problem != null) _Problem(_problem!),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: PillButton(
                  'Connect',
                  wide: true,
                  busy: _busy,
                  onTap: _signIn,
                ),
              ),
              if (abs)
                Tap(
                  padding: const EdgeInsets.only(top: 14),
                  minSize: 44,
                  onTap: () => setState(() => _key = !_key),
                  child: Text(
                    _key
                        ? 'Use a username and password'
                        : 'Use an API key instead',
                    style: context.small,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
