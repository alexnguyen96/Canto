/// What a phone's rounded corners, notch and home bar cover.
///
/// Flutter knows it from the system, except on the web, where only the style
/// sheet does. Null means that Flutter is right.
library;

export 'edges_none.dart' if (dart.library.js_interop) 'edges_web.dart';
