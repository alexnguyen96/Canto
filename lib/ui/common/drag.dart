import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Picks something up: a mouse as soon as it pulls, a finger after a short
/// hold, because a moving finger scrolls.
class PickUpRecognizer extends MultiDragGestureRecognizer {
  PickUpRecognizer({this.hold = holdTime, super.debugOwner});

  static const holdTime = Duration(milliseconds: 280);
  final Duration hold;

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      event.kind == PointerDeviceKind.mouse
      ? _Pull(event.position, event.kind, gestureSettings)
      : _Hold(event.position, hold, event.kind, gestureSettings);

  @override
  String get debugDescription => 'pick up';
}

class _Pull extends MultiDragPointerState {
  _Pull(super.initialPosition, super.kind, super.gestureSettings);

  /// A click that slips by less than this stays a click.
  static const _slip = 4.0;

  @override
  void checkForResolutionAfterMove() {
    if (pendingDelta!.distance > _slip) resolve(GestureDisposition.accepted);
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) =>
      starter(initialPosition);
}

/// The same as in [DelayedMultiDragGestureRecognizer], whose state is private.
class _Hold extends MultiDragPointerState {
  _Hold(
    super.initialPosition,
    Duration delay,
    super.kind,
    super.gestureSettings,
  ) {
    _timer = Timer(delay, _held);
  }
  Timer? _timer;
  GestureMultiDragStartCallback? _starter;

  void _held() {
    _timer = null;
    final starter = _starter;
    if (starter == null) return resolve(GestureDisposition.accepted);
    _starter = null;
    starter(initialPosition);
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    if (_timer == null) {
      starter(initialPosition);
    } else {
      _starter = starter;
    }
  }

  @override
  void checkForResolutionAfterMove() {
    if (_timer == null ||
        pendingDelta!.distance <= computeHitSlop(kind, gestureSettings)) {
      return;
    }
    _timer?.cancel();
    _timer = null;
    resolve(GestureDisposition.rejected);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

/// What can be carried to another place. Lists of these go into [MouseMoves].
class PickUp<T extends Object> extends Draggable<T> {
  const PickUp({
    super.key,
    required super.child,
    required super.feedback,
    super.data,
    super.childWhenDragging,
    super.onDragUpdate,
    super.onDragEnd,
    super.onDraggableCanceled,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => PickUpRecognizer()
    ..onStart = (position) {
      final drag = onStart(position);
      if (drag != null) unawaited(HapticFeedback.selectionClick());
      return drag;
    };
}

/// A row of a list the user can put in another order.
class PickUpRow extends ReorderableDragStartListener {
  const PickUpRow({super.key, required super.index, required super.child});

  /// Longer than for a card, since these rows are also swiped.
  @override
  MultiDragGestureRecognizer createRecognizer() =>
      PickUpRecognizer(hold: kLongPressTimeout, debugOwner: this);
}

/// Inside, a mouse moves what it pulls instead of the page. The wheel and the
/// trackpad still scroll.
class MouseMoves extends StatelessWidget {
  const MouseMoves({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: behavior.copyWith(
        dragDevices: {...behavior.dragDevices}..remove(PointerDeviceKind.mouse),
      ),
      child: child,
    );
  }
}

/// For a row of chips inside a page with [MouseMoves].
class MousePulls extends StatelessWidget {
  const MousePulls({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: behavior.copyWith(
        dragDevices: {...behavior.dragDevices, PointerDeviceKind.mouse},
      ),
      child: child,
    );
  }
}

/// All pointers except the mouse, for gestures a mouse has another way for.
const fingers = {
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.trackpad,
  PointerDeviceKind.unknown,
};
