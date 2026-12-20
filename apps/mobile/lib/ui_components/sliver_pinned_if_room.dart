import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Keeps [child] fixed while the slivers after it scroll underneath, like
/// [PinnedHeaderSliver], but only when that leaves them at least [minRoom].
/// Otherwise it scrolls away as usual: on a short screen, or with enlarged
/// text, a fixed header would leave nothing to scroll in.
///
/// The decision needs the child's real height, which is only known during
/// layout, hence a render object and not a check in `build`.
class SliverPinnedIfRoom extends SingleChildRenderObjectWidget {
  const SliverPinnedIfRoom({
    super.key,
    required this.minRoom,
    required super.child,
  });

  final double minRoom;

  @override
  RenderSliverPinnedIfRoom createRenderObject(BuildContext context) =>
      RenderSliverPinnedIfRoom(minRoom: minRoom);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderSliverPinnedIfRoom renderObject,
  ) {
    renderObject.minRoom = minRoom;
  }
}

class RenderSliverPinnedIfRoom extends RenderSliverToBoxAdapter {
  RenderSliverPinnedIfRoom({required double minRoom}) : _minRoom = minRoom;

  double _minRoom;
  set minRoom(double value) {
    if (value == _minRoom) return;
    _minRoom = value;
    markNeedsLayout();
  }

  bool _pinned = false;

  @override
  void performLayout() {
    super.performLayout();
    final child = this.child;
    if (child == null) return;
    final extent = child.size.height;
    // Assumes anything before this sliver is pinned too (the date bar).
    final room =
        constraints.viewportMainAxisExtent -
        constraints.precedingScrollExtent -
        extent;
    _pinned = room >= _minRoom;
    if (!_pinned) return;

    final remaining = constraints.remainingPaintExtent;
    geometry = SliverGeometry(
      scrollExtent: extent,
      paintOrigin: constraints.overlap,
      paintExtent: math.max(
        0,
        math.min(extent, remaining - constraints.overlap),
      ),
      layoutExtent: (extent - constraints.scrollOffset).clamp(0, remaining),
      maxPaintExtent: extent,
      maxScrollObstructionExtent: extent,
      cacheExtent: calculateCacheOffset(constraints, from: 0, to: extent),
      hasVisualOverflow: true,
    );
    setChildParentData(child, constraints.copyWith(scrollOffset: 0), geometry!);
  }

  @override
  double childMainAxisPosition(RenderBox child) =>
      _pinned ? 0 : super.childMainAxisPosition(child);
}
