import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/device.dart';
import '../data/storage.dart';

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
/// backups: the Keychain on an iPhone, the Keystore on Android. Browsers have
/// none, so there they are only as safe as the browser profile, and a Mac asks
/// too much for its own; see [FileSecrets].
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

/// On a Mac the secrets are in a file of their own beside the tasks.
///
/// Nothing here may touch the keychain of a Mac, not even to look for older
/// entries. Without a paid Apple account macOS takes every version of the app
/// for another one, and asks for the user's password again and again. The folder
/// is only open to the user, but other apps of the same user could read it.
class FileSecrets implements SecretStore {
  FileSecrets(this._storage);
  final Storage _storage;

  /// Never part of a backup, which only holds what the store exports.
  static const _file = 'sign-ins';
  Future<Map<String, String>>? _all;

  Future<Map<String, String>> _open() =>
      _all ??= _read().onError((Object e, StackTrace trace) {
        // Another try reads the file again.
        _all = null;
        Error.throwWithStackTrace(e, trace);
      });

  Future<Map<String, String>> _read() async {
    final text = await _storage.read(_file);
    if (text == null) return {};
    try {
      return {...(jsonDecode(text) as Map).cast<String, String>()};
    } catch (_) {
      // Signing in again is the only way on.
      return {};
    }
  }

  @override
  Future<String?> read(Secret key) async => (await _open())[key.name];

  @override
  Future<void> write(Secret key, String? value) async {
    final all = await _open();
    if (all[key.name] == value) return;
    value == null ? all.remove(key.name) : all[key.name] = value;
    await (all.isEmpty
        ? _storage.delete(_file)
        : _storage.write(_file, jsonEncode(all)));
  }

  @override
  Future<void> clear() async {
    _all = null;
    await _storage.delete(_file);
  }
}

/// The system did not hand out what is saved.
class SecretsClosed implements Exception {
  const SecretsClosed(this.cause);
  final Object cause;

  @override
  String toString() => 'The saved sign-ins cannot be read';
}

/// The way of the whole app to its secrets. After a refusal every use fails at
/// once instead of asking again, until the user wants another try.
class SecretGate extends ChangeNotifier implements SecretStore {
  SecretGate(this._store);

  /// The one for the system the app runs on.
  SecretGate.system(Storage storage)
    : this(Device.isMac ? FileSecrets(storage) : const KeychainSecrets());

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
