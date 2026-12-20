import 'package:flutter/material.dart';

/// [source] broken into dashes. Canvas can't dash a stroke itself, so the path
/// is cut into [dash]-long pieces with [gap] between them.
Path dashPath(Path source, {required double dash, required double gap}) {
  final dashed = Path();
  for (final metric in source.computeMetrics()) {
    for (var at = 0.0; at < metric.length; at += dash + gap) {
      dashed.addPath(metric.extractPath(at, at + dash), Offset.zero);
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
