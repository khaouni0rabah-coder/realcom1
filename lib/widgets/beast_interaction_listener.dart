import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../core/beast/eternal/eternal.dart';

class BeastInteractionListener extends StatefulWidget {
  const BeastInteractionListener({
    required this.child,
    super.key,
  });

  final Widget child;

  @override
  State<BeastInteractionListener> createState() =>
      _BeastInteractionListenerState();
}

class _BeastInteractionListenerState
    extends State<BeastInteractionListener> {
  final Map<int, _PointerStart> _pointers = <int, _PointerStart>{};

  void _onPointerDown(PointerDownEvent event) {
    final consent = BeastConsentService.instance;
    if (!consent.allowsExperienceTracking ||
        TrackingPauseService.instance.isPaused) {
      return;
    }
    _pointers[event.pointer] = _PointerStart(
      x: event.position.dx,
      y: event.position.dy,
      startedAt: DateTime.now(),
    );
    EternalTracker.instance.userTouchedScreen();
  }

  void _onPointerUp(PointerUpEvent event) {
    final start = _pointers.remove(event.pointer);
    if (start == null) return;

    final consent = BeastConsentService.instance;
    if (!consent.allowsExperienceTracking ||
        TrackingPauseService.instance.isPaused) {
      return;
    }

    final dx = event.position.dx - start.x;
    final dy = event.position.dy - start.y;
    final distance = math.sqrt(dx * dx + dy * dy);
    final durationMs = DateTime.now().difference(start.startedAt).inMilliseconds;

    if (distance < 20) {
      EternalTracker.instance.captureGesture(
        type: EternalEventType.tapUp,
        subtype: 'tap',
        durationMs: durationMs,
      );
      return;
    }

    final isHorizontal = dx.abs() > dy.abs();
    EternalTracker.instance.captureGesture(
      type: isHorizontal
          ? EternalEventType.dragEnd
          : EternalEventType.scrollEnd,
      subtype: isHorizontal
          ? (dx < 0 ? 'swipe_left' : 'swipe_right')
          : (dy < 0 ? 'scroll_up' : 'scroll_down'),
      durationMs: durationMs,
      distanceBucket: _distanceBucket(distance),
    );
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _pointers.remove(event.pointer);
  }

  int _distanceBucket(double distance) {
    if (distance < 80) return 1;
    if (distance < 240) return 2;
    if (distance < 520) return 3;
    return 4;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: widget.child,
    );
  }
}

class _PointerStart {
  const _PointerStart({
    required this.x,
    required this.y,
    required this.startedAt,
  });

  final double x;
  final double y;
  final DateTime startedAt;
}
