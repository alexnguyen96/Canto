import 'package:http/http.dart' as http;

import '../data/files_base.dart';

/// Browsers do not let a page read what most podcast servers send, and there is
/// nobody who could hand it to the player. See ahead_io.dart.
class Ahead {
  Ahead(this.client, Uri url, this.path);

  static const works = false;
  final http.Client client;
  String path;
  final cancel = Cancel();
  int get total => 0;
  bool kept = false;
  bool get isWhole => false;
  double get part => 0;
  Future<void> get whole => start();
  Future<void> start() async => throw UnsupportedError('Not in a browser');
  Future<void> reach(int bytes) => start();
  Future<void> moveTo(String to) => start();
  void stop() {}
}
