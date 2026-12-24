import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';

/// Turns from light to dark and back as iOS does: a picture of how all of it
/// looked fades away over how it looks now.
class Fades extends StatefulWidget {
  const Fades(
    this.brightness, {
    super.key,
    required this.still,
    required this.child,
  });
  final Brightness brightness;

  /// Without the fading, for e-ink.
  final bool still;
  final Widget child;

  @override
  State<Fades> createState() => _FadesState();
}

class _FadesState extends State<Fades> with SingleTickerProviderStateMixin {
  final _all = GlobalKey();
  late final _gone = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  late final _left = ReverseAnimation(
    CurvedAnimation(parent: _gone, curve: Curves.easeInOut),
  );
  ui.Image? _was;

  @override
  void didUpdateWidget(Fades old) {
    super.didUpdateWidget(old);
    if (old.brightness == widget.brightness) return;
    _drop();
    if (widget.still || old.still) return;
    // An app that is put away may not draw.
    final life = WidgetsBinding.instance.lifecycleState;
    if (life == AppLifecycleState.paused || life == AppLifecycleState.hidden) {
      return;
    }
    // Nothing is painted anew yet, so this is still how it looked.
    if (_all.currentContext?.findRenderObject() case final _RenderShot shot) {
      _was = shot.take(MediaQuery.devicePixelRatioOf(context));
    }
    if (_was != null) unawaited(_gone.forward(from: 0).whenComplete(_end));
  }

  void _end() {
    if (mounted && _gone.isCompleted) setState(_drop);
  }

  void _drop() {
    _was?.dispose();
    _was = null;
  }

  @override
  void dispose() {
    _gone.dispose();
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      _Shot(key: _all, child: widget.child),
      if (_was case final was?)
        IgnorePointer(
          child: FadeTransition(
            opacity: _left,
            child: RawImage(image: was, fit: BoxFit.fill),
          ),
        ),
    ],
  );
}

class _Shot extends SingleChildRenderObjectWidget {
  const _Shot({super.key, required super.child});
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderShot();
}

/// Can be asked for a picture at any time, also in the middle of a frame.
class _RenderShot extends RenderProxyBox {
  @override
  bool get isRepaintBoundary => true;

  ui.Image? take(double ratio) => switch (layer) {
    final OffsetLayer l when hasSize && !size.isEmpty => l.toImageSync(
      Offset.zero & size,
      pixelRatio: ratio,
    ),
    _ => null,
  };
}
