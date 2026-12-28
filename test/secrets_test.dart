import 'dart:async';
import 'dart:convert';

import 'package:canto/core/vault.dart';
import 'package:canto/data/storage.dart';
import 'package:canto/data/store.dart';
import 'package:canto/services/secrets.dart';
import 'package:canto/services/services.dart';
import 'package:canto/ui/closed_secrets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_google.dart' show MemorySecrets;

/// The keychain of a Mac: it asks before an app reads what another app made.
class FakeKeychain {
  static const _channel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  static const older = 'flutter_secure_storage_service';

  /// The value and the app that made it, by service and name.
  final entries = <(String, String), (String, String)>{};
  String app = '1';
  bool allows = true;
  bool full = false;
  final asked = <String>[];

  void open() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    _messenger.setMockMethodCallHandler(_channel, _answer);
  }

  void close() {
    debugDefaultTargetPlatformOverride = null;
    _messenger.setMockMethodCallHandler(_channel, null);
  }

  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<Object?> _answer(MethodCall call) async {
    final args = call.arguments as Map;
    final id = (
      (args['options'] as Map)['accountName'] as String,
      args['key'] as String,
    );
    switch (call.method) {
      case 'read':
        final entry = entries[id];
        if (entry == null) return null;
        if (entry.$2 != app) {
          asked.add(id.$2);
          if (!allows) {
            throw PlatformException(code: 'Unexpected', details: -128);
          }
        }
        return entry.$1;
      case 'write':
        if (full) throw PlatformException(code: 'Unexpected', details: -61);
        // What another app made keeps belonging to it.
        entries[id] = (args['value'] as String, entries[id]?.$2 ?? app);
      case 'delete':
        entries.remove(id);
      default:
        throw MissingPluginException(call.method);
    }
    return null;
  }
}

/// Refuses until it is allowed, or answers when told to.
class ShySecrets extends MemorySecrets {
  bool allows = false;
  int asked = 0;
  Completer<void>? question;

  @override
  Future<String?> read(Secret key) async {
    asked++;
    await question?.future;
    if (!allows) throw PlatformException(code: 'Unexpected', details: -128);
    return super.read(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('The keychain of a Mac', () {
    late FakeKeychain keychain;
    setUp(() {
      keychain = FakeKeychain()..open();
      for (final (key, value) in [
        (Secret.todoist, 'token'),
        (Secret.todoistClient, 'old'),
        (Secret.vault, 'code'),
        (Secret.icloud, 'account'),
      ]) {
        keychain.entries[(FakeKeychain.older, key.name)] = (value, '0');
      }
    });
    tearDown(() => keychain.close());

    MacSecrets version(String build) {
      keychain
        ..app = build
        ..asked.clear();
      return MacSecrets(build: build);
    }

    test('moves everything into one entry', () async {
      final secrets = version('1');
      expect(await secrets.read(Secret.vault), 'code');
      expect(await secrets.read(Secret.todoist), 'token');
      expect(await secrets.read(Secret.notion), isNull);
      expect(keychain.asked, ['todoist', 'vault', 'icloud']);
      expect(keychain.entries, hasLength(1));
      expect(keychain.entries.keys.single.$1, 'Canto sign-ins');
    });

    test('asks once after an update, and then never again', () async {
      await version('1').read(Secret.vault);
      final next = version('2');
      expect(await next.read(Secret.todoist), 'token');
      await next.write(Secret.todoist, 'renewed');
      await next.write(Secret.icloud, null);
      expect(keychain.asked, hasLength(1));

      final again = version('2');
      expect(await again.read(Secret.todoist), 'renewed');
      expect(await again.read(Secret.icloud), isNull);
      expect(await again.read(Secret.vault), 'code');
      expect(keychain.asked, isEmpty);
      expect(keychain.entries, hasLength(1));
    });

    test('a refusal loses nothing', () async {
      final before = {...keychain.entries};
      final secrets = version('1');
      keychain.allows = false;
      await expectLater(
        secrets.read(Secret.vault),
        throwsA(isA<PlatformException>()),
      );
      expect(keychain.entries, before);
      expect(keychain.asked, hasLength(1));

      keychain.allows = true;
      expect(await secrets.read(Secret.vault), 'code');
    });

    test('keeps the old entry when a new one cannot be written', () async {
      await version('1').read(Secret.vault);
      final before = {...keychain.entries};
      final secrets = version('2');
      keychain.full = true;
      expect(await secrets.read(Secret.vault), 'code');
      await expectLater(
        secrets.write(Secret.todoist, 'renewed'),
        throwsA(isA<PlatformException>()),
      );
      expect(await secrets.read(Secret.todoist), 'token');
      expect(keychain.entries, before);
    });

    test('takes the newer of two entries', () async {
      String entry(int round, String token) => jsonEncode({
        'round': round,
        'build': '1',
        'secrets': {'todoist': token},
      });
      keychain.entries
        ..clear()
        ..[('Canto sign-ins', 'a')] = (entry(4, 'new'), '1')
        ..[('Canto sign-ins', 'b')] = (entry(3, 'old'), '1');
      final secrets = version('1');
      expect(await secrets.read(Secret.todoist), 'new');
      await secrets.write(Secret.todoist, 'newest');
      expect(keychain.entries, hasLength(1));
      expect(await version('1').read(Secret.todoist), 'newest');
    });

    test('deletes everything without asking', () async {
      keychain.allows = false;
      final secrets = version('1');
      await secrets.clear();
      expect(keychain.entries, isEmpty);
      expect(keychain.asked, isEmpty);
      expect(await secrets.read(Secret.todoist), isNull);
    });
  });

  group('Without the saved sign-ins', () {
    late ShySecrets secrets;
    late MemoryStorage storage;
    late Services app;
    final vault = Vault.create();

    setUp(() async {
      secrets = ShySecrets();
      secrets.values
        ..[Secret.vault] = vault.code
        ..[Secret.todoist] = 'token';
      storage = MemoryStorage();
      await storage.write(
        'state',
        jsonEncode({
          'mode': 'todoist',
          'user': {'id': 'u', 'inbox_project_id': 'inbox'},
          'projects': {
            'inbox': {'id': 'inbox', 'inbox_project': true},
          },
          'items': {
            '1': {'id': '1', 'content': 'Water', 'project_id': 'inbox'},
          },
          'settings': {'lock_todoist': true, 'lock_backup': true},
        }),
      );
      app = Services(storage: storage, secrets: secrets);
    });
    tearDown(() async {
      // The one that starts with the sign-in.
      await app.store.sync();
      app.store.dispose();
    });

    test('the tasks still open and nothing is lost', () async {
      final saved = {...secrets.values};
      await app.start();
      expect(app.store.isLoaded, isTrue);
      expect(app.store.tasks.single.title, 'Water');
      expect(app.secrets.problem!.isDeclined, isTrue);
      expect(app.store.isSignedIn, isTrue);
      expect(app.store.phase, SyncPhase.idle);
      expect(app.store.api, isNull);
      expect(secrets.values, saved);
      expect(missingWithoutSecrets(app).map((m) => m.name), [
        'Todoist',
        'Your privacy key',
      ]);
      // One refusal is enough.
      expect(secrets.asked, 1);
      expect(app.exportBackup, throwsA(isA<SecretsClosed>()));
    });

    test('another try brings everything back', () async {
      await app.start();
      expect(await app.openSecrets(), isFalse);
      secrets.allows = true;
      expect(await app.openSecrets(), isTrue);
      expect(app.secrets.problem, isNull);
      expect(app.store.vault!.code, vault.code);
      expect(app.store.api, isNotNull);
      expect(missingWithoutSecrets(app), isEmpty);
      expect(Vault.isSealed(app.exportBackup()), isTrue);
    });

    test('a sign-in that is gone is not a refusal', () async {
      secrets
        ..allows = true
        ..values.remove(Secret.todoist);
      await app.start();
      expect(app.secrets.problem, isNull);
      expect(app.store.phase, SyncPhase.unauthorized);
    });

    test('a new key never replaces the one that was not read', () async {
      await app.start();
      await expectLater(app.createVault(), throwsA(isA<SecretsClosed>()));
      secrets.allows = true;
      expect((await app.createVault()).code, vault.code);
      expect(secrets.values[Secret.vault], vault.code);
    });

    test('signing out waits for access, erasing does not', () async {
      await app.start();
      await expectLater(app.signOut(), throwsA(isA<SecretsClosed>()));
      expect(app.store.isSignedIn, isTrue);
      await app.eraseAll();
      expect(app.store.mode, 'signed_out');
      expect(secrets.values, isEmpty);
      expect(app.secrets.isClosed, isFalse);
    });

    test('an answer after leaving does not bring the account back', () async {
      secrets
        ..allows = true
        ..question = Completer();
      final started = app.start();
      while (!app.store.isLoaded) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(app.store.tasks, hasLength(1));
      await app.store.signOut();
      secrets.question!.complete();
      await started;
      expect(app.store.isLocal, isTrue);
      expect(app.store.api, isNull);
      expect(app.store.tasks, hasLength(1));
    });
  });
}
