import 'package:flutter/widgets.dart';

import '../../data/store.dart';
import '../../services/services.dart';

// The store's queries and commands are extensions, so screens need them too.
export '../../data/store.dart'
    show StoreCommands, StoreKept, StoreQueries, StoreVault, SyncPhase;

/// Gives the widget tree access to the services and rebuilds with the store,
/// and when the system refuses the saved sign-ins or hands them out.
class AppScope extends InheritedNotifier<Listenable> {
  AppScope({super.key, required this.services, required super.child})
    : super(notifier: services.changes);

  final Services services;
}

extension AppContext on BuildContext {
  /// All services, without rebuilding when tasks change.
  Services get app => getInheritedWidgetOfExactType<AppScope>()!.services;

  /// The store. Widgets that read it rebuild whenever it changes.
  AppStore get store =>
      dependOnInheritedWidgetOfExactType<AppScope>()!.services.store;
}
