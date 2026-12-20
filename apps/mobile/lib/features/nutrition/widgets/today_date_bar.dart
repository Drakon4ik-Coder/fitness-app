import 'package:flutter/material.dart';

import '../../../ui_components/ui_components.dart';
import '../../../ui_system/app_palette.dart';
import '../../../ui_system/tokens.dart';

// Today page: pinned date bar and the pending-sync chip (KAN-124:
// extracted from nutrition_today_page.dart).

/// Pinned top bar: the brand, and the viewed day so it stays visible at any
/// scroll position. Reserves a fixed slot for the loading bar so its
/// appearance doesn't shift content (KAN-25).
class TodayDateBar extends StatelessWidget {
  const TodayDateBar({
    super.key,
    required this.dateLabel,
    required this.isToday,
    required this.showSpinner,
    required this.onPreviousDay,
    required this.onNextDay,
    required this.onPickDate,
    required this.onSetToday,
  });

  final String dateLabel;
  final bool isToday;
  final bool showSpinner;
  final VoidCallback onPreviousDay;
  final VoidCallback onNextDay;
  final VoidCallback onPickDate;
  final VoidCallback onSetToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SliverAppBar(
      pinned: true,
      primary: false,
      automaticallyImplyLeading: false,
      toolbarHeight: 52,
      titleSpacing: 0,
      scrolledUnderElevation: 0,
      backgroundColor: scheme.surfaceContainerLow,
      title: Padding(
        padding: const EdgeInsets.only(
          left: AppSpacing.lg,
          right: AppSpacing.xs,
        ),
        child: Row(
          children: [
            const BrandMark(size: 18),
            const SizedBox(width: 6),
            // The way back to today takes the name's place, so the date
            // controls don't move under the user's thumb between days.
            if (isToday)
              Text(
                'Symbio',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0,
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              _BackToTodayChip(onPressed: onSetToday),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: _DayStepper(
                  dateLabel: dateLabel,
                  isToday: isToday,
                  onPreviousDay: onPreviousDay,
                  onNextDay: onNextDay,
                  onPickDate: onPickDate,
                ),
              ),
            ),
          ],
        ),
      ),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(2),
        child: SizedBox(
          height: 2,
          child: showSpinner
              ? Padding(
                  key: const Key("nutritionLoadingSpinner"),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                  ),
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: scheme.primary,
                    backgroundColor: scheme.surfaceContainer,
                  ),
                )
              : null,
        ),
      ),
    );
  }
}

class _DayStepper extends StatelessWidget {
  const _DayStepper({
    required this.dateLabel,
    required this.isToday,
    required this.onPreviousDay,
    required this.onNextDay,
    required this.onPickDate,
  });

  final String dateLabel;
  final bool isToday;
  final VoidCallback onPreviousDay;
  final VoidCallback onNextDay;
  final VoidCallback onPickDate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Previous day',
          icon: const Icon(Icons.chevron_left),
          color: scheme.onSurface,
          onPressed: onPreviousDay,
        ),
        Flexible(
          child: InkWell(
            // No onDoubleTap here: a second recognizer forces every tap to
            // wait out the ~300ms disambiguation window (KAN-57). The Today
            // chip covers the jump-to-today case.
            onTap: onPickDate,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: SizedBox(
              // As wide as "Wed, Dec 30", the widest label, whatever the day: the
              // arrows must stay put so repeated taps keep stepping instead of
              // landing on the date.
              width: MediaQuery.textScalerOf(context).scale(118),
              height: 44,
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    dateLabel,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Next day',
          icon: const Icon(Icons.chevron_right),
          color: scheme.onSurface,
          onPressed: isToday ? null : onNextDay,
        ),
      ],
    );
  }
}

class _BackToTodayChip extends StatelessWidget {
  const _BackToTodayChip({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ActionChip(
      key: const Key('todayChip'),
      tooltip: 'Back to today',
      onPressed: onPressed,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      backgroundColor: scheme.primary.withValues(alpha: 0.1),
      side: BorderSide(color: scheme.primary.withValues(alpha: 0.3)),
      label: Text(
        'Today',
        style: theme.textTheme.labelSmall?.copyWith(
          color: scheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

/// Subtle "waiting to sync" indicator under the date bar (KAN-56): offline
/// writes land in the outbox and the day still says "Meal logged", so this is
/// the only signal that other devices won't see the change until this one
/// reconnects. Disappears once the outbox drains.
class PendingSyncChip extends StatelessWidget {
  const PendingSyncChip({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final label = count == 1
        ? '1 change waiting to sync'
        : '$count changes waiting to sync';
    return Center(
      child: Container(
        key: const Key('pendingSyncChip'),
        margin: const EdgeInsets.only(top: AppSpacing.xs),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppPalette.of(context).hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_upload_outlined,
              size: 14,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: AppSpacing.xs),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
