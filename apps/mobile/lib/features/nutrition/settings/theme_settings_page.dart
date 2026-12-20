import 'package:flutter/material.dart';

import '../../../core/theme_controller.dart';
import '../../../ui_components/ui_components.dart';
import '../../../ui_system/app_palette.dart';
import '../../../ui_system/tokens.dart';

/// Theme picker. Unlike the other settings pages it has no Save button: the
/// whole app recolours on tap, so the tap is its own preview and easy to undo.
class ThemeSettingsPage extends StatelessWidget {
  const ThemeSettingsPage({super.key, required this.controller});

  final ThemeController controller;

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      safeArea: true,
      padding: EdgeInsets.zero,
      appBar: AppBar(title: const Text('Theme'), centerTitle: false),
      body: ValueListenableBuilder<AppPalette>(
        valueListenable: controller,
        builder: (context, current, _) => ListView.separated(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.xxl,
          ),
          itemCount: AppPalettes.all.length,
          separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.md),
          itemBuilder: (_, i) {
            final palette = AppPalettes.all[i];
            return _ThemeOption(
              key: Key('themeOption_${palette.id}'),
              palette: palette,
              selected: palette.id == current.id,
              onTap: () => controller.select(palette),
            );
          },
        ),
      ),
    );
  }
}

/// One theme, drawn in its own colours so the list doubles as a preview.
class _ThemeOption extends StatelessWidget {
  const _ThemeOption({
    super.key,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = palette.scheme;
    final isDefault = palette.id == AppPalettes.defaultPalette.id;
    return MergeSemantics(
      child: Semantics(
        button: true,
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: Material(
          color: scheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.card,
            side: BorderSide(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Row(
                children: [
                  _Swatches(palette: palette),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          palette.name,
                          style: text.titleMedium?.copyWith(
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${palette.isLight ? 'Light' : 'Dark'}'
                          '${isDefault ? ' · Default' : ''}',
                          style: text.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  // Keeps its space when hidden, so rows don't shift on tap.
                  Icon(
                    Icons.check_circle,
                    color: scheme.primary.withValues(alpha: selected ? 1 : 0),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The palette's background with its meal accents on top, the colours that
/// tell two themes apart.
class _Swatches extends StatelessWidget {
  const _Swatches({required this.palette});

  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    final meals = palette.meals;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: palette.scheme.surface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: palette.innerHighlight),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final color in [
            meals.breakfast,
            meals.lunch,
            meals.dinner,
            meals.snacks,
          ])
            Container(width: 14, height: 28, color: color),
        ],
      ),
    );
  }
}
