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

  group('On a Mac', () {
    late List<String> keychain;
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      keychain = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
            (call) async {
              keychain.add(call.method);
              return null;
            },
          );
    });
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('the app never touches the keychain', () async {
      final storage = MemoryStorage();
      final app = Services(storage: storage);
      await app.start();
      expect(app.secrets.isClosed, isFalse);
      final vault = await app.createVault();
      app.startLocal();
      await app.secrets.write(Secret.notion, 'token');

      final again = Services(storage: storage);
      await again.start();
      expect(again.store.vault!.code, vault.code);
      expect(await again.secrets.read(Secret.notion), 'token');
      await again.forgetVault();
      expect(await again.secrets.read(Secret.vault), isNull);
      await again.eraseAll();
      expect(storage.files.keys, isNot(contains('sign-ins')));
      expect(await again.secrets.read(Secret.notion), isNull);
      expect(keychain, isEmpty);
    });

    test('a backup never holds the sign-ins', () async {
      final storage = MemoryStorage();
      final app = Services(storage: storage);
      await app.start();
      app.startLocal();
      await app.secrets.write(Secret.notion, 'very secret');
      expect(app.exportBackup(), isNot(contains('very secret')));
      await app.saveNow();
      expect(storage.files['state'], isNot(contains('very secret')));
      expect(storage.files['sign-ins'], contains('very secret'));
    });

    test('two changes at once are both kept', () async {
      final storage = MemoryStorage();
      final secrets = FileSecrets(storage);
      await Future.wait([
        secrets.write(Secret.googleClient, 'client'),
        secrets.write(Secret.googleRefresh, 'refresh'),
      ]);
      final again = FileSecrets(storage);
      expect(await again.read(Secret.googleClient), 'client');
      expect(await again.read(Secret.googleRefresh), 'refresh');
    });

    test('a damaged file means signing in again', () async {
      final storage = MemoryStorage();
      await storage.write('sign-ins', '{"todoist": 4');
      final secrets = FileSecrets(storage);
      expect(await secrets.read(Secret.todoist), isNull);
      await secrets.write(Secret.todoist, 'token');
      expect(await FileSecrets(storage).read(Secret.todoist), 'token');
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
      expect(app.secrets.isClosed, isTrue);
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

    test('a key from before the ID changed is taken over', () async {
      const code = '0M81-P9HH-7H3N-4QB8-EDZ8-K54Z-NATW-1JYP-R62F';
      secrets
        ..allows = true
        ..values[Secret.vault] = code;
      await app.start();
      expect(app.store.vault!.code, code);
      expect(app.store.api, isNotNull);
      expect((await app.createVault()).code, code);
    });

    test('a damaged key does not keep the app from starting', () async {
      secrets
        ..allows = true
        ..values[Secret.vault] = 'no key';
      await app.start();
      expect(app.store.api, isNotNull);
      expect(app.store.vault, isNull);
      expect(app.store.lacksKey(), isTrue);
      final made = await app.createVault();
      expect(secrets.values[Secret.vault], made.code);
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
