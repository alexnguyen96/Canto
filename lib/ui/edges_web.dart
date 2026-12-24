import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:web/web.dart' as web;

final ValueListenable<EdgeInsets?> screenEdges = _measured();

Color? _around;

/// Paints what lies around the app: the browser's bars, or the title bar of an
/// installed app, and the page beneath.
void paintAround(Color color) {
  if (color == _around) return;
  _around = color;
  final css =
      '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';
  web.document.body?.style.background = css;
  // Flutter has a tag of its own, which it takes away again.
  final tags = web.document.querySelectorAll('meta[name=theme-color][media]');
  for (var i = 0; i < tags.length; i++) {
    (tags.item(i)! as web.HTMLMetaElement).content = css;
  }
}

ValueNotifier<EdgeInsets?> _measured() {
  // An element nobody sees, as wide as each edge.
  final probe = web.document.createElement('div') as web.HTMLDivElement;
  probe.style.cssText =
      'position:fixed;visibility:hidden;pointer-events:none;'
      'padding:env(safe-area-inset-top) env(safe-area-inset-right) '
      'env(safe-area-inset-bottom) env(safe-area-inset-left)';
  web.document.body!.append(probe);
  double side(String name) =>
      double.tryParse(
        web.window
            .getComputedStyle(probe)
            .getPropertyValue('padding-$name')
            .replaceAll('px', ''),
      ) ??
      0;
  EdgeInsets now() => EdgeInsets.fromLTRB(
    side('left'),
    side('top'),
    side('right'),
    side('bottom'),
  );
  final edges = ValueNotifier<EdgeInsets?>(now());
  web.window.addEventListener(
    'resize',
    ((web.Event _) {
      edges.value = now();
    }).toJS,
  );
  return edges;
}
