import 'dart:math' as math;

import 'package:flutter/material.dart';

/// [source] broken into dashes. Canvas can't dash a stroke itself, so the path
/// is cut into [dash]-long pieces with [gap] between them. On a closed outline
/// both are stretched slightly to fit a whole number of times: otherwise a cut
/// dash meets the first one and the two read as one long dash.
Path dashPath(Path source, {required double dash, required double gap}) {
  assert(dash > 0 && gap >= 0, 'a zero step would never reach the end');
  final dashed = Path();
  for (final metric in source.computeMetrics()) {
    final count = metric.isClosed
        ? math.max(1, (metric.length / (dash + gap)).round())
        : (metric.length / (dash + gap)).ceil();
    final fit = metric.isClosed ? metric.length / (count * (dash + gap)) : 1.0;
    for (var i = 0; i < count; i++) {
      final at = i * (dash + gap) * fit;
      dashed.addPath(metric.extractPath(at, at + dash * fit), Offset.zero);
    }
  }
  return dashed;
}

/// A dashed rounded outline around [child]: the "nothing here yet" look.
class DashedOutline extends StatelessWidget {
  const DashedOutline({
    super.key,
    required this.color,
    required this.radius,
    this.fill,
    required this.child,
  });

  final Color color;
  final double radius;
  final Color? fill;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _DashedOutlinePainter(color: color, radius: radius, fill: fill),
    child: child,
  );
}

class _DashedOutlinePainter extends CustomPainter {
  const _DashedOutlinePainter({
    required this.color,
    required this.radius,
    required this.fill,
  });

  static const double _stroke = 1.5;

  final Color color;
  final double radius;
  final Color? fill;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(_stroke / 2),
      Radius.circular(radius),
    );
    if (fill != null) canvas.drawRRect(outline, Paint()..color = fill!);
    canvas.drawPath(
      dashPath(Path()..addRRect(outline), dash: 4.5, gap: 3.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _DashedOutlinePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.fill != fill;
}
