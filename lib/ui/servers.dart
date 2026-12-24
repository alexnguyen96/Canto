import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

const _green = Color(0xff2fa84f);

/// A green tick for a server that answers and a red mark for one that does
/// not. The shapes differ too, for eyes and screens that do not tell the
/// colours apart.
class ServerDot extends StatelessWidget {
  const ServerDot(this.account, {super.key, this.size = 18});
  final Account account;
  final double size;

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library, c = context.colors;
    final trouble = lib.troubleOf(account) != null;
    final known = trouble || lib.heardFrom.containsKey(account.id);
    return Icon(
      trouble
          ? CupertinoIcons.exclamationmark_circle_fill
          : known
          ? CupertinoIcons.checkmark_circle_fill
          : CupertinoIcons.circle,
      size: size,
      color: !known
          ? c.dim
          : c.eink
          ? c.ink
          : trouble
          ? red
          : _green,
      semanticLabel: lib.unreachable.contains(account.id)
          ? 'Not reachable'
          : trouble
          ? 'Needs attention'
          : known
          ? 'Connected'
          : 'Not asked yet',
    );
  }
}

/// How each server is doing, in the corner of the pages with books. Pressing
/// it says more, and tries again.
class ServerSign extends StatelessWidget {
  const ServerSign({super.key});

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        final servers = [
          for (final a in lib.accounts)
            if (a.kind != ServerKind.device) a,
        ];
        if (servers.isEmpty) return const SizedBox();
        final down = servers.where((a) => lib.troubleOf(a) != null).toList();
        return Tap(
          label: down.isEmpty
              ? 'Servers, connected'
              : 'Servers, trouble with ${down.map(lib.nameOf).join(' and ')}',
          minSize: 36,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          onTap: () => showMenuAt(context, [
            for (final a in servers)
              MenuItem(
                lib.nameOf(a),
                () => lib.troubleOf(a) == null
                    ? openServer(context, a)
                    : lib.sync(only: a.id),
                about: stateOf(context, a),
                child: ServerDot(a),
              ),
            MenuItem(
              down.isEmpty ? 'Look for New Books' : 'Try Again',
              lib.sync,
              icon: CupertinoIcons.arrow_clockwise,
              apart: true,
            ),
          ]),
          child: ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, a) in servers.indexed) ...[
                  if (i > 0) const SizedBox(width: 3),
                  ServerDot(a),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  static String stateOf(BuildContext context, Account a) {
    final lib = App.of(context).library;
    if (lib.troubleOf(a) case final trouble?) {
      return lib.syncing.contains(a.id)
          ? 'Trying again…'
          : lib.unreachable.contains(a.id)
          ? '$trouble Canto keeps trying.'
          : trouble;
    }
    if (lib.syncing.contains(a.id)) return 'Looking for books…';
    final n = lib.books.where((b) => b.account == a.id).length;
    final at = lib.heardFrom[a.id];
    return [
      if (at != null) 'Connected',
      plural(n, 'book'),
      if (at != null) ago(at),
      ?lib.missing[a.id],
    ].join(', ');
  }
}
