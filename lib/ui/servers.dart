import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/library.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

const _green = Color(0xff2fa84f);
const _yellow = Color(0xffe5a50a);

/// How a server is, or all of them together.
enum Health {
  unknown(CupertinoIcons.circle, null, 'not asked yet'),
  on(CupertinoIcons.checkmark_circle_fill, _green, 'connected'),
  some(CupertinoIcons.exclamationmark_triangle_fill, _yellow, 'trouble'),
  off(CupertinoIcons.exclamationmark_circle_fill, red, 'not connected');

  const Health(this.icon, this.color, this.label);
  final IconData icon;
  final Color? color;
  final String label;

  static Health of(Library lib, Account a) => lib.problems.containsKey(a.id)
      ? off
      // It answers, but would not take a change.
      : lib.troubleOf(a) != null
      ? some
      : lib.heardFrom.containsKey(a.id)
      ? on
      : unknown;

  /// Green when all are on, yellow when one or more are not, and red when none
  /// is.
  static Health all(Iterable<Health> each) => each.every((h) => h == off)
      ? off
      : each.any((h) => h == off || h == some)
      ? some
      : each.contains(unknown)
      ? unknown
      : on;
}

/// A sign in green, yellow or red. The shapes differ too, for eyes and screens
/// that do not tell the colours apart.
class HealthDot extends StatelessWidget {
  const HealthDot(this.health, {super.key});
  final Health health;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Icon(
      health.icon,
      size: 18,
      color: health.color == null
          ? c.dim
          : c.eink
          ? c.ink
          : health.color,
      semanticLabel: health.label,
    );
  }
}

/// How the servers are doing, in the corner of the pages with books. Pressing
/// it lists them, and tries again.
class ServerSign extends StatelessWidget {
  const ServerSign({super.key});

  @override
  Widget build(BuildContext context) {
    final lib = App.of(context).library;
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        final servers = {
          for (final a in lib.accounts)
            if (a.kind != ServerKind.device) a: Health.of(lib, a),
        };
        if (servers.isEmpty) return const SizedBox();
        final all = Health.all(servers.values);
        final down = [
          for (final MapEntry(key: a, value: h) in servers.entries)
            if (h == Health.off || h == Health.some) lib.nameOf(a),
        ];
        return Tap(
          label: all == Health.some
              ? 'Servers, trouble with ${down.join(' and ')}'
              : 'Servers, ${all.label}',
          minSize: 36,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          onTap: () => showMenuAt(context, [
            for (final MapEntry(key: a, value: h) in servers.entries)
              MenuItem(
                lib.nameOf(a),
                () => lib.troubleOf(a) == null
                    ? openServer(context, a)
                    : lib.sync(only: a.id),
                about: stateOf(context, a),
                child: HealthDot(h),
              ),
            MenuItem(
              down.isEmpty ? 'Look for New Books' : 'Try Again',
              lib.sync,
              icon: CupertinoIcons.arrow_clockwise,
              apart: true,
            ),
          ]),
          child: ExcludeSemantics(child: HealthDot(all)),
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
