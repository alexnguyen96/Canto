import 'package:canto/core/draft.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime now;
  late DraftBuffer buffer;
  void wait(int seconds) => now = now.add(Duration(seconds: seconds));

  setUp(() {
    now = DateTime(2026, 12, 28, 12);
    buffer = DraftBuffer(() => now);
  });

  test('an unsaved task is ready again for 15 seconds', () {
    buffer.keep(Draft(text: 'Buy milk', note: 'Oat'));
    wait(15);
    final draft = buffer.take();
    expect((draft?.text, draft?.note), ('Buy milk', 'Oat'));

    buffer.keep(Draft(text: 'Buy bread'));
    wait(16);
    expect(buffer.take(), isNull);
  });

  test('closing it again right away throws it away', () {
    buffer.keep(Draft(text: 'Buy milk'));
    wait(2);
    final draft = buffer.take();
    wait(1);
    buffer.keep(Draft(text: 'Buy milk '), taken: draft);
    expect(buffer.take(), isNull);
  });

  test('a draft that was written further is held again', () {
    buffer.keep(Draft(text: 'Buy milk'));
    final draft = buffer.take();
    wait(2);
    buffer.keep(Draft(text: 'Buy milk and bread'), taken: draft);
    wait(2);
    expect(buffer.take()?.text, 'Buy milk and bread');
  });

  test('looking at it for longer is not closing it right away', () {
    buffer.keep(Draft(text: 'Buy milk'));
    final draft = buffer.take();
    wait(40);
    buffer.keep(Draft(text: 'Buy milk'), taken: draft);
    expect(buffer.take()?.text, 'Buy milk');
  });

  test('a saved task leaves nothing behind', () {
    buffer.keep(Draft(text: 'Buy milk'));
    buffer.take();
    buffer.clear();
    expect(buffer.take(), isNull);
  });
}
