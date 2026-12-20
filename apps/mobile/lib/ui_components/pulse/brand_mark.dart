import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../ui_system/lumina_health_theme.dart';

/// The Symbio logo: two identical beans, one turned upside down, curled
/// together into an S.
///
/// Same shape as the launcher icon and splash (`assets/icon/mark.svg`), but
/// painted rather than a raster asset, so it stays crisp at any size and takes
/// the chosen theme's primary colour. It glows only in the neon theme.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 84});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _BrandMarkPainter(
        color: Theme.of(context).colorScheme.primary,
        glowSigma: LuminaHealthTheme.effectsOf(context).glowHigh,
      ),
    );
  }
}

class _BrandMarkPainter extends CustomPainter {
  const _BrandMarkPainter({required this.color, required this.glowSigma});

  final Color color;
  final double glowSigma;

  // In the units of mark.svg's 64x64 viewBox; keep the two in step.
  static const double _viewBox = 64;
  static const double _strokeWidth = 13;
  static const double _radius = 10.75;
  static const Offset _upperCentre = Offset(32, 21.254);
  static const double _startAngle = -0.524;
  static const double _sweepAngle = -3.3241;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / _viewBox, size.height / _viewBox);
    // Flat themes set the glow to 0, which a blur filter doesn't accept.
    if (glowSigma > 0) {
      _paintBeans(
        canvas,
        _stroke(color.withValues(alpha: 0.55))
          ..maskFilter = MaskFilter.blur(
            BlurStyle.normal,
            // The filter scales with the canvas; undo that so the glow matches
            // the theme's other glows, which are in logical pixels.
            glowSigma * _viewBox / size.width,
          ),
      );
    }
    _paintBeans(canvas, _stroke(color));
  }

  Paint _stroke(Color color) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = _strokeWidth
    ..strokeCap = StrokeCap.round
    ..color = color;

  void _paintBeans(Canvas canvas, Paint paint) {
    // A half turn about the middle of the viewBox gives the lower bean.
    final lowerCentre = const Offset(_viewBox, _viewBox) - _upperCentre;
    for (final (centre, turn) in [
      (_upperCentre, 0.0),
      (lowerCentre, math.pi),
    ]) {
      canvas.drawArc(
        Rect.fromCircle(center: centre, radius: _radius),
        _startAngle + turn,
        _sweepAngle,
        false,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BrandMarkPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.glowSigma != glowSigma;
}
