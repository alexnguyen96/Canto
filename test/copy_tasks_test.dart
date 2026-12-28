import 'package:canto/data/storage_base.dart';
import 'package:canto/data/store.dart';
import 'package:canto/ui/tasks/task_actions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppStore store;
  late String milk;
  late String bread;
  late String call;

  setUp(() async {
    store = AppStore(
      storage: MemoryStorage(),
      autoSync: false,
      saveDelay: Duration.zero,
    );
    await store.load();
    store.startLocal();
    milk = store.addTask(content: 'Buy milk');
    bread = store.addTask(content: 'Buy bread', parentId: milk);
    call = store.addTask(content: 'Call Sam');
  });

  test('one line for each task, in the order of the list', () {
    expect(
      TaskActions.asText(store, [call, milk, bread], [milk, bread, call]),
      'Buy milk\nBuy bread\nCall Sam',
    );
  });

  test('only the selected tasks, not their sub-tasks', () {
    expect(TaskActions.asText(store, [milk], [milk, bread, call]), 'Buy milk');
  });

  test('a task listed twice is copied once', () {
    expect(
      TaskActions.asText(store, [call, milk], [call, milk, call]),
      'Call Sam\nBuy milk',
    );
  });

  test('a selected task the list no longer shows comes last', () {
    expect(
      TaskActions.asText(store, [bread, call], [milk, call]),
      'Call Sam\nBuy bread',
    );
  });

  test('a deleted task is left out', () {
    store.deleteTask(call);
    expect(TaskActions.asText(store, [call, milk], [milk]), 'Buy milk');
  });

  test('titles are copied as the list shows them, on a single line', () {
    final id = store.addTask(
      content: '* **Read** [the guide](https://example.com/a)\n  tonight ',
    );
    expect(TaskActions.asText(store, [id], [id]), 'Read the guide tonight');
  });
}
