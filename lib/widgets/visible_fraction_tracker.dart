// lib/widgets/visible_fraction_tracker.dart
//
// Phase 4 — VisibilityDetector-style measurement WITHOUT a new
// dependency.
//
// Measures, from real render geometry, how much of [child] is inside
// the screen bounds after layout, and reports when the visible
// fraction crosses the 50% / 100% thresholds the architecture
// document asks for (visibility50 / visibility100).
//
// How it works:
// * After every build (and on every post-frame callback that build
//   schedules), it reads the child's RenderBox, converts its local
//   origin to global coordinates, and intersects its rect with the
//   screen rect from MediaQuery.
// * Only threshold crossings are reported (0% / 50% / 100% buckets),
//   so a card being dragged does not spam the callback on every
//   frame — only when it crosses 50% or reaches (near-)full visibility.
// * It never logs, stores, or sends anything itself; the parent
//   decides what to do with the fraction (the feed gates its
//   impression log on >= 50% and records the fraction with dwell).
// * All measurements are best-effort and guarded: if there is no
//   RenderBox yet, the size is empty, or the widget is unmounted,
//   nothing is reported. No exception may ever escape into the build.
//
// Why not the visibility_detector package? It would add a new
// dependency for one small measurement that Flutter's own RenderBox
// + MediaQuery already provide, and this file is ~60 lines.

import 'package:flutter/material.dart';

class VisibleFractionTracker extends StatefulWidget {
  const VisibleFractionTracker({
    super.key,
    required this.child,
    required this.onVisibilityChanged,
  });

  final Widget child;

  /// Called only when the visible fraction crosses a threshold
  /// (0.0, 0.5, or 1.0 bucket). The value is the measured fraction
  /// 0.0..1.0 at the moment of the crossing.
  final void Function(double visibleFraction) onVisibilityChanged;

  @override
  State<VisibleFractionTracker> createState() =>
      _VisibleFractionTrackerState();
}

class _VisibleFractionTrackerState extends State<VisibleFractionTracker> {
  // Last reported bucket: 0 = <50%, 50 = >=50%, 100 = (near-)fully
  // visible. -1 means "nothing reported yet".
  int _lastBucket = -1;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(VisibleFractionTracker oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleMeasure();
  }

  void _scheduleMeasure() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _measure();
    });
  }

  void _measure() {
    if (!mounted) return;
    try {
      final renderObject = context.findRenderObject();
      if (renderObject is! RenderBox) return;
      if (!renderObject.hasSize) return;
      final size = renderObject.size;
      if (size.isEmpty) return;
      final topLeft = renderObject.localToGlobal(Offset.zero);
      final screenSize = MediaQuery.of(context).size;
      final cardRect = Rect.fromLTWH(
        topLeft.dx,
        topLeft.dy,
        size.width,
        size.height,
      );
      final screenRect = Rect.fromLTWH(
        0,
        0,
        screenSize.width,
        screenSize.height,
      );
      final visible = cardRect.intersect(screenRect);
      final visibleArea =
          visible.isEmpty ? 0.0 : visible.width * visible.height;
      final totalArea = size.width * size.height;
      if (totalArea <= 0) return;
      final fraction = (visibleArea / totalArea).clamp(0.0, 1.0);
      final bucket = fraction >= 0.999
          ? 100
          : fraction >= 0.5
              ? 50
              : 0;
      if (bucket == _lastBucket) return;
      _lastBucket = bucket;
      widget.onVisibilityChanged(fraction);
    } catch (_) {
      // Measurement must never break the UI. A failed measurement
      // simply means "no visibility update this frame".
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Re-measure after this build (covers drags, which rebuild via
    // setState in the parent, and layout changes).
    _scheduleMeasure();
    return widget.child;
  }
}
