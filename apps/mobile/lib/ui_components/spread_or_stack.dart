import 'package:flutter/widgets.dart';

import '../ui_system/tokens.dart';

/// A label/value pair that sits on one line pushed to opposite edges while it
/// fits, and drops [trailing] onto its own line below [leading] once it
/// doesn't — instead of ellipsizing either side.
///
/// Narrow slots (focus-nutrient tiles, meal-card headings) only run out of
/// room at large system text scales (KAN-40's 2.0x), where an ellipsized
/// "PRO…" or "Brea…" loses the very word the user scaled text up to read.
/// Each side also scales down as a last resort, so a single word wider than
/// the whole slot shrinks intact rather than breaking mid-word.
class SpreadOrStack extends StatelessWidget {
  const SpreadOrStack({
    super.key,
    required this.leading,
    required this.trailing,
    this.spacing = 4,
  });

  final Widget leading;
  final Widget trailing;

  /// Minimum gap kept between the two sides while they share a line.
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final wrap = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: spacing,
      // Stacked, the value sits a small gap below the label, not flush.
      runSpacing: AppSpacing.xs,
      children: [
        FittedBox(fit: BoxFit.scaleDown, child: leading),
        FittedBox(fit: BoxFit.scaleDown, child: trailing),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Wrap shrink-wraps its run under loose constraints, leaving
        // spaceBetween no free space to push the sides apart, so take the
        // full width when there is one. Unbounded (a bare Row child, a
        // horizontal list) there is no edge to push to: forcing infinite
        // width there would throw, so just sit side by side.
        if (!constraints.hasBoundedWidth) return wrap;
        return SizedBox(width: constraints.maxWidth, child: wrap);
      },
    );
  }
}
