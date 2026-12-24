import 'package:flutter_test/flutter_test.dart' hide Skip;

import 'screens.dart';

void main() {
  quietSystem();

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
  }
}
