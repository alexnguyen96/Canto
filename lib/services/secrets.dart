import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/device.dart';
import '../core/models.dart';

enum Secret {
  /// A saved session, or a personal API token the user pasted.
  todoist,

  /// This installation's registration with Todoist's sign-in.
  todoistRegistration,

  /// The one from before the app was renamed. It returns to an address the app
  /// no longer has, so it is not used, only erased with the others.
  todoistClient,
  googleClient,
  googleRefresh,
  notion,

  /// The recovery code of the key that locks text.
  vault,

  /// The address and app password of a CalDAV account, as JSON.
  caldav,

  /// The same for the calendars of an Apple Account.
  icloud,
}

/// Tokens live in the system's key storage, never in the app's data file or
/// backups: the Keychain on Apple devices, the Keystore on Android. Browsers
/// have none, so there they are only as safe as the browser profile.
abstract interface class SecretStore {
  Future<String?> read(Secret key);

  /// A null [value] deletes the secret.
  Future<void> write(Secret key, String? value);

  /// Deletes all of them, which works even when they cannot be read.
  Future<void> clear();
}

class KeychainSecrets implements SecretStore {
  const KeychainSecrets();
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
    // The newer keychain only opens for apps signed with a paid account.
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  @override
  Future<String?> read(Secret key) => _storage.read(key: key.name);

  @override
  Future<void> write(Secret key, String? value) => value == null
      ? _storage.delete(key: key.name)
      : _storage.write(key: key.name, value: value);

  @override
  Future<void> clear() async {
    for (final key in Secret.values) {
      await write(key, null);
    }
  }
}

/// All secrets of a Mac in one entry of its keychain.
///
/// macOS asks before an app reads an entry another app made. Without a paid
/// Apple account every update counts as another app. One entry means one
/// question, and every version makes the entry anew, so that the question comes
/// once after an update, whether the answer was *Allow* or *Always Allow*.
class MacSecrets implements SecretStore {
  MacSecrets({this.build = const String.fromEnvironment('BUILD')});

  /// Tells one version of the app from the next.
  final String build;

  static const _entry = FlutterSecureStorage(
    mOptions: MacOsOptions(
      // macOS shows this name in its question.
      accountName: 'Canto sign-ins',
      usesDataProtectionKeychain: false,
    ),
  );

  /// Up to version 1.0.19 every secret had its own entry.
  static const _older = KeychainSecrets();

  Map<String, String>? _all;

  /// What the older entries held, so another try does not ask for them again.
  final _found = <Secret, String?>{};

  /// How often the entry was written. Each time it goes to the other of two
  /// places before the one before it is deleted, so it is never lost.
  int _round = 0;
  Future<void> _last = Future.value();

  static String _place(int round) => round.isEven ? 'a' : 'b';

  /// One after the other, or two changes at once could lose one of them.
  Future<T> _inTurn<T>(Future<T> Function() run) {
    final done = _last.then((_) => run());
    _last = done.then((_) {}, onError: (_) {});
    return done;
  }

  @override
  Future<String?> read(Secret key) =>
      _inTurn(() async => (await _open())[key.name]);

  @override
  Future<void> write(Secret key, String? value) => _inTurn(() async {
    final all = await _open();
    if (all[key.name] == value) return;
    final next = {...all, key.name: ?value};
    if (value == null) next.remove(key.name);
    await _save(next);
    _all = next;
  });

  @override
  Future<void> clear() => _inTurn(() async {
    for (final round in [0, 1]) {
      await _entry.delete(key: _place(round));
    }
    await _older.clear();
    _found.clear();
    _all = {};
  });

  Future<Map<String, String>> _open() async {
    if (_all case final all?) return all;
    Json? newest;
    for (final round in [0, 1]) {
      final text = await _entry.read(key: _place(round));
      final entry = text == null ? null : _decode(text);
      if (entry == null) continue;
      if (newest == null || _roundOf(entry) > _roundOf(newest)) newest = entry;
    }
    final Map<String, String> all;
    if (newest == null) {
      for (final key in Secret.values) {
        // Not used any more, so not worth a question.
        if (key == Secret.todoistClient || _found.containsKey(key)) continue;
        _found[key] = await _older.read(key);
      }
      all = {for (final e in _found.entries) e.key.name: ?e.value};
    } else {
      _round = _roundOf(newest);
      all = (newest['secrets'] as Map).cast();
    }
    if (all.isNotEmpty && newest?['build'] != build) {
      try {
        await _save(all);
      } catch (e) {
        // It was read, and that is what counts now.
        debugPrint('Keychain: $e');
      }
    }
    return _all = all;
  }

  static int _roundOf(Json entry) => entry['round'] as int;

  static Json? _decode(String text) {
    try {
      final entry = (jsonDecode(text) as Map).cast<String, dynamic>();
      return entry['round'] is int && entry['secrets'] is Map ? entry : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _save(Map<String, String> all) async {
    final place = _place(_round + 1);
    // A left-over from another version would keep belonging to that one.
    await _entry.delete(key: place);
    if (all.isNotEmpty) {
      await _entry.write(
        key: place,
        value: jsonEncode({
          'round': _round + 1,
          'build': build,
          'secrets': all,
        }),
      );
    }
    _round++;
    try {
      await _entry.delete(key: _place(_round + 1));
      if (_found.isNotEmpty) await _older.clear();
      _found.clear();
    } catch (e) {
      debugPrint('Keychain: $e');
    }
  }
}

/// The system did not hand out what is saved.
class SecretsClosed implements Exception {
  const SecretsClosed(this.cause);
  final Object cause;

  /// Whether the user said no, by the button or with a wrong password.
  bool get isDeclined => switch (cause) {
    PlatformException(:final details) => const {-128, -25293}.contains(details),
    _ => false,
  };

  @override
  String toString() => Device.isMac
      ? 'Canto has no access to your keychain'
      : 'The saved sign-ins cannot be read';
}

/// The way of the whole app to its secrets. After a refusal every use fails at
/// once instead of asking again, until the user wants another try.
class SecretGate extends ChangeNotifier implements SecretStore {
  SecretGate(this._store);

  /// The storage for the system the app runs on.
  SecretGate.system()
    : this(Device.isMac ? MacSecrets() : const KeychainSecrets());

  final SecretStore _store;
  SecretsClosed? _problem;

  /// Null while nothing was refused.
  SecretsClosed? get problem => _problem;
  bool get isClosed => _problem != null;

  /// Never mistake a failure for a secret that does not exist.
  @override
  Future<String?> read(Secret key) async {
    if (_problem case final problem?) throw problem;
    try {
      return await _store.read(key);
    } catch (e) {
      final problem = SecretsClosed(e);
      _set(problem);
      throw problem;
    }
  }

  @override
  Future<void> write(Secret key, String? value) async {
    if (_problem case final problem?) throw problem;
    try {
      await _store.write(key, value);
    } catch (e) {
      throw SecretsClosed(e);
    }
  }

  @override
  Future<void> clear() async {
    await _store.clear();
    _set(null);
  }

  /// Lets the next use ask the system again.
  void reopen() => _set(null);

  void _set(SecretsClosed? problem) {
    if (_problem == problem) return;
    _problem = problem;
    notifyListeners();
  }
}
