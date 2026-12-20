import 'dart:async';

import 'package:fitness_app/core/auth_storage.dart';
import 'package:fitness_app/core/theme_controller.dart';
import 'package:fitness_app/core/version_check_service.dart';
import 'package:fitness_app/features/nutrition/settings/theme_settings_page.dart';
import 'package:fitness_app/main.dart';
import 'package:fitness_app/ui_system/app_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _SlowStore extends ThemeStore {
  final stored = Completer<String?>();

  @override
  Future<String?> read() => stored.future;

  @override
  Future<void> write(String id) async {}
}

/// Each write finishes only when the test says so.
class _ManualStore extends ThemeStore {
  final writes = <(String, Completer<void>)>[];

  @override
  Future<void> write(String id) {
    final done = Completer<void>();
    writes.add((id, done));
    return done.future;
  }
}

class _BrokenStore extends ThemeStore {
  @override
  Future<String?> read() async => throw StateError('keystore unavailable');

  @override
  Future<void> write(String id) async => throw StateError('disk full');
}

class _NoUpdateService implements VersionCheckService {
  @override
  Future<int> fetchMinSupportedBuild() async => 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('starts on the default when nothing is stored', () async {
    final controller = ThemeController();
    await controller.load();
    expect(controller.value, AppPalettes.sardineTin);
  });

  test('the choice survives a restart and a logout', () async {
    ThemeController().select(AppPalettes.ribbonBox);
    await pumpEventQueue();
    await AuthStorage().clear();

    final restarted = ThemeController();
    await restarted.load();
    expect(restarted.value, AppPalettes.ribbonBox);
  });

  test('a slow load never overwrites a newer pick', () async {
    final store = _SlowStore();
    final controller = ThemeController(store: store);
    final loading = controller.load();
    controller.select(AppPalettes.figsOnTile);
    store.stored.complete('neon');
    await loading;
    expect(controller.value, AppPalettes.figsOnTile);
  });

  testWidgets('storage that never answers does not block the start', (
    tester,
  ) async {
    final controller = ThemeController(store: _SlowStore());
    var loaded = false;
    unawaited(controller.load().then((_) => loaded = true));
    await tester.pump(const Duration(seconds: 2));
    expect(loaded, isTrue);
    expect(controller.value, AppPalettes.sardineTin);
  });

  test('quick picks are saved in order', () async {
    final store = _ManualStore();
    final controller = ThemeController(store: store);
    controller
      ..select(AppPalettes.neon)
      ..select(AppPalettes.figsOnTile);
    await pumpEventQueue();
    expect(store.writes.map((w) => w.$1), ['neon']);
    store.writes.first.$2.complete();
    await pumpEventQueue();
    expect(store.writes.map((w) => w.$1), ['neon', 'figs_on_tile']);
  });

  test('broken storage keeps the default and still lets you switch', () async {
    final controller = ThemeController(store: _BrokenStore());
    await controller.load();
    expect(controller.value, AppPalettes.sardineTin);
    controller.select(AppPalettes.neon);
    await pumpEventQueue();
    expect(controller.value, AppPalettes.neon);
  });

  testWidgets('picker marks the current theme and switches on tap', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final controller = ThemeController();
    await tester.pumpWidget(
      MaterialApp(home: ThemeSettingsPage(controller: controller)),
    );
    for (final palette in AppPalettes.all) {
      expect(find.text(palette.name), findsOneWidget);
    }
    expect(find.text('Dark · Default'), findsOneWidget);
    expect(find.text('Light'), findsNWidgets(2));

    SemanticsNode option(AppPalette p) =>
        tester.getSemantics(find.byKey(Key('themeOption_${p.id}')));
    expect(
      option(AppPalettes.sardineTin),
      containsSemantics(isChecked: true, isInMutuallyExclusiveGroup: true),
    );

    await tester.tap(find.text('Bouchon Menu'));
    await tester.pumpAndSettle();
    expect(controller.value, AppPalettes.bouchonMenu);
    expect(option(AppPalettes.bouchonMenu), containsSemantics(isChecked: true));
    expect(option(AppPalettes.sardineTin), containsSemantics(isChecked: false));
    semantics.dispose();
  });

  // Guards the wiring from FitnessApp down to the settings row: a missed
  // parameter along the way would silently hide the picker.
  testWidgets('choosing a theme in Settings recolors the running app', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'access_token': 'token'});
    await tester.pumpWidget(FitnessApp(versionService: _NoUpdateService()));
    await tester.pumpAndSettle();
    ThemeData theme() => Theme.of(tester.element(find.byType(Scaffold).last));
    expect(theme().colorScheme.surface, AppPalettes.sardineTin.scheme.surface);

    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Theme'));
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    final figs = find.byKey(const Key('themeOption_figs_on_tile'));
    await tester.scrollUntilVisible(
      figs,
      100,
      scrollable: find.descendant(
        of: find.byType(ThemeSettingsPage),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(figs);
    await tester.pumpAndSettle();

    expect(theme().brightness, Brightness.light);
    expect(theme().colorScheme.surface, AppPalettes.figsOnTile.scheme.surface);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Figs on Tile'), findsOneWidget);
  });
}
