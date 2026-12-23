import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'device.dart';

Device createDevice() => _NativeDevice();

class _NativeDevice extends Device {
  static const _channel = MethodChannel('canto/system');

  final _volume = ValueNotifier<double>(0);

  /// Null where the system has nothing on the other end.
  Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('$method: ${e.message}');
      return null;
    }
  }

  @override
  bool get canNotify =>
      Platform.isIOS || Platform.isAndroid || Platform.isMacOS;

  @override
  Future<bool> askToNotify() async => await _call<bool>('ask') ?? false;

  @override
  Future<void> notify(List<Notice> notices) => _call('notify', [
    for (final n in notices)
      {'id': n.id, 'title': n.title, 'text': n.text, 'open': n.open},
  ]);

  @override
  void listen({
    required void Function(String) onOpen,
    required Future<void> Function() onRefresh,
  }) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'open':
          onOpen(call.arguments as String);
        case 'refresh':
          await onRefresh();
        case 'volume':
          _volume.value = call.arguments as double;
      }
    });
    if (Platform.isIOS || Platform.isAndroid) unawaited(_call('watch'));
    if (Platform.isAndroid) {
      unawaited(
        _call<double>('volume').then((v) => _volume.value = v ?? _volume.value),
      );
    }
  }

  @override
  Future<bool> isMetered() async {
    if (!Platform.isIOS && !Platform.isAndroid) return false;
    final on = await Connectivity().checkConnectivity();
    return on.contains(ConnectivityResult.mobile) &&
        !on.contains(ConnectivityResult.wifi) &&
        !on.contains(ConnectivityResult.ethernet);
  }

  @override
  ValueListenable<double>? get volume => Platform.isAndroid ? _volume : null;

  @override
  void setVolume(double v) {
    _volume.value = v;
    unawaited(_call('setVolume', v));
  }

  @override
  bool get listsOutputs => Platform.isAndroid;

  @override
  Future<void> chooseOutput() => _call('outputs');

  @override
  Future<void> done() => _call('done');
}
