import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:fitness_app/features/nutrition/add_food_page.dart';
import 'package:fitness_app/features/nutrition/data/api_exceptions.dart';
import 'package:fitness_app/features/nutrition/data/food_local_db.dart';
import 'package:fitness_app/features/nutrition/data/food_models.dart';
import 'package:fitness_app/features/nutrition/data/foods_api_service.dart';
import 'package:fitness_app/features/nutrition/data/nutrition_api_service.dart';
import 'package:fitness_app/features/nutrition/data/nutrition_local_store.dart';
import 'package:fitness_app/features/nutrition/data/off_client.dart';
import 'package:fitness_app/features/nutrition/data/off_rate_limiter.dart';
import 'package:fitness_app/features/nutrition/data/user_preferences.dart';
import 'package:fitness_app/features/nutrition/nutrition_today_page.dart';
import 'package:fitness_app/features/nutrition/widgets/amount_sheet.dart'
    show FoodImage, mealTypeAccent;
import 'package:fitness_app/features/nutrition/widgets/calorie_ring.dart';
import 'package:fitness_app/features/nutrition/widgets/focus_nutrient_rows.dart';
import 'package:fitness_app/features/nutrition/widgets/meal_badge.dart';
import 'package:fitness_app/features/nutrition/widgets/meal_detail_sheet.dart';
import 'package:fitness_app/features/nutrition/widgets/today_meals.dart';
import 'package:fitness_app/ui_system/lumina_health_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'in_memory_nutrition_store.dart';

/// Minimal in-memory catalog cache so the add-food page pushed from a meal
/// card doesn't reach sqflite's missing platform channel (KAN-36 tests).
class _FakeLocalDb extends FoodLocalDb {
  int _nextLocalId = 1;

  @override
  Future<List<FoodItem>> fetchRecentFoods({int limit = 20}) async => const [];

  @override
  Future<List<FoodItem>> fetchFavorites({int limit = 20}) async => const [];

  // The duplicate-meal flow submits through the add-food page, which
  // persists each food locally and touches the recents ordering.
  @override
  Future<FoodItem> upsertFood(FoodItem item) async =>
      item.localId == null ? item.copyWith(localId: _nextLocalId++) : item;

  @override
  Future<void> updateLastUsed(
    int localId,
    DateTime usedAt,
    double loggedGrams,
  ) async {}
}

class _FakeFoodsApi extends FoodsApiService {
  _FakeFoodsApi() : super(accessToken: 'test-token');

  @override
  Future<List<FoodItem>> typeahead(
    String query, {
    int limit = 10,
    CancelToken? cancelToken,
  }) async => const [];
}

/// Rejects every custom-food upsert, forcing a duplicate submit that stages
/// an unsynced custom food to fail mid-list after earlier items logged.
class _RejectingFoodsApi extends _FakeFoodsApi {
  @override
  Future<FoodItem> upsertCustomFood(FoodItem item) async =>
      throw ApiException('Rejected by server.');
}

class _FakeOffClient extends OffClient {
  _FakeOffClient() : super(dio: Dio(), rateLimiter: OffRateLimiter());

  @override
  Future<List<OffProductResponse>> searchProducts(
    String query, {
    int pageSize = 10,
    String? categoryTag,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<OffProductResponse?> fetchProduct(String barcode) async => null;
}

Map<String, dynamic> _dayPayload({required String date, required num kcal}) {
  return {
    'date': date,
    'totals': {'kcal': kcal, 'protein_g': 0, 'carbs_g': 0, 'fat_g': 0},
    // The eaten figure sums per-entry rounded kcal (KAN-99), so a non-empty
    // day carries a matching entry — like real server payloads, where totals
    // are computed from the entries.
    'meals': {
      'breakfast': [],
      'lunch': [if (kcal != 0) _entryPayload(date: date, kcal: kcal)],
      'dinner': [],
      'snacks': [],
    },
  };
}

Map<String, dynamic> _entryPayload({
  required String date,
  required num kcal,
  int id = 1,
  String mealType = 'lunch',
}) {
  return {
    'id': id,
    'client_uuid': 'seed-$mealType-$id',
    'meal_type': mealType,
    'consumed_at': '${date}T12:00:00Z',
    'quantity_g': 100,
    'kcal': kcal,
    'food_item': {'id': 7, 'name': 'Seed Food', 'kcal_100g': kcal},
  };
}

void _tallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// The first food logged in [meal]; tapping it opens the meal.
Finder _foodIn(String meal) => find
    .descendant(
      of: find.ancestor(
        of: find.text(meal),
        matching: find.byType(TodayMealSection),
      ),
      matching: find.byIcon(Icons.restaurant_menu),
    )
    .first;

/// The page with one food of the given kcal in each of [meals].
Widget _mealsPage(Map<MealType, int> meals) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        final date = options.queryParameters['date'] as String? ?? _todayKey();
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'date': date,
              'totals': {'kcal': 0, 'protein_g': 0, 'carbs_g': 0, 'fat_g': 0},
              'meals': {
                for (final meal in MealType.values)
                  meal.wireName: [
                    if (meals[meal] case final kcal?)
                      _entryPayload(
                        date: date,
                        kcal: kcal,
                        id: meal.index + 1,
                        mealType: meal.wireName,
                      ),
                  ],
              },
            },
          ),
        );
      },
    ),
  );
  return MaterialApp(
    theme: LuminaHealthTheme.dark(),
    home: NutritionTodayPage(
      accessToken: 'token',
      onLogout: () async {},
      nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
      localStore: InMemoryNutritionStore(),
      localDb: _FakeLocalDb(),
      foodsApi: _FakeFoodsApi(),
      offClient: _FakeOffClient(),
    ),
  );
}

String _todayKey() =>
    NutritionApiService.formatDate(DateUtils.dateOnly(DateTime.now()));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Nutrition Today page shows key sections', (
    WidgetTester tester,
  ) async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'date': '2024-01-01',
                'totals': {'kcal': 0, 'protein_g': 0, 'carbs_g': 0, 'fat_g': 0},
                'meals': {
                  'breakfast': [],
                  'lunch': [],
                  'dinner': [],
                  'snacks': [],
                },
              },
            ),
          );
        },
      ),
    );
    final nutritionApi = NutritionApiService(accessToken: 'token', dio: dio);
    await tester.pumpWidget(
      MaterialApp(
        theme: LuminaHealthTheme.dark(),
        home: NutritionTodayPage(
          accessToken: 'token',
          onLogout: () async {},
          nutritionApi: nutritionApi,
          localStore: InMemoryNutritionStore(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('kcal left'), findsOneWidget);
    expect(find.text('Goal 2200 kcal'), findsOneWidget);
    expect(find.byKey(const Key('addFood')), findsOneWidget);
    expect(find.text('Breakfast', skipOffstage: false), findsOneWidget);
  });

  testWidgets(
    'Nutrition Today page shows over-limit state when goals are exceeded',
    (WidgetTester tester) async {
      // Goals are hardcoded in the page: 2200 kcal, 150g protein, 260g carbs,
      // 70g fat. These totals push every one of them over the limit.
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'date': '2024-01-01',
                  'totals': {
                    'kcal': 2520, // over by 320
                    'protein_g': 170, // a target reached  -> check
                    'carbs_g': 275, // neutral, the figures say it
                    'fat_g': 82, // neutral too: no warning opt-in (KAN-38)
                  },
                  'meals': {
                    'breakfast': [],
                    'lunch': [_entryPayload(date: '2024-01-01', kcal: 2520)],
                    'dinner': [],
                    'snacks': [],
                  },
                },
              ),
            );
          },
        ),
      );
      final nutritionApi = NutritionApiService(accessToken: 'token', dio: dio);
      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: nutritionApi,
            localStore: InMemoryNutritionStore(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // The ring's centre flips from "left" to "over", with a signed overage.
      expect(find.text('kcal over goal'), findsOneWidget);
      expect(find.text('kcal left'), findsNothing);
      expect(find.text('+320'), findsOneWidget);

      // Nutrient-aware macro over states.
      expect(find.text('170 / 150 g'), findsOneWidget);
      expect(find.text('275 / 260 g'), findsOneWidget);
      expect(find.text('82 / 70 g'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    },
  );

  testWidgets(
    'over-goal warning is opt-in: fat only goes amber once enabled (KAN-38)',
    (WidgetTester tester) async {
      Dio overFatDio() {
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'date': '2024-01-01',
                    'totals': {
                      'kcal': 1500,
                      'protein_g': 50,
                      'carbs_g': 100,
                      'fat_g': 82, // over the 70 g default by 12
                    },
                    'meals': {
                      'breakfast': [],
                      'lunch': [],
                      'dinner': [],
                      'snacks': [],
                    },
                  },
                ),
              );
            },
          ),
        );
        return dio;
      }

      Color? fatOverColor() =>
          tester.widget<Text>(find.text('82 / 70 g')).textSpan?.style?.color;

      // Fresh account: no warn opt-ins -> neutral over treatment.
      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: NutritionApiService(
              accessToken: 'token',
              dio: overFatDio(),
            ),
            localStore: InMemoryNutritionStore(),
            preferences: const UserPreferences(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(fatOverColor(), LuminaHealthColors.onSurface);
      expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);

      // Same day with "warn on fat" enabled -> amber.
      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: NutritionApiService(
              accessToken: 'token',
              dio: overFatDio(),
            ),
            localStore: InMemoryNutritionStore(),
            preferences: const UserPreferences(warnNutrients: ['fat']),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(fatOverColor(), LuminaHealthColors.warning);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    },
  );

  testWidgets(
    'renders the user\'s focus nutrients with their units and over states',
    (WidgetTester tester) async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'date': '2024-01-01',
                  'totals': {
                    'kcal': 1200,
                    'protein_g': 80,
                    'carbs_g': 120,
                    'fat_g': 40,
                  },
                  'nutrients': {
                    'fiber': {'amount': 12, 'unit': 'g'},
                    'sugars': {'amount': 95, 'unit': 'g'},
                    'vitamin_c': {'amount': 30, 'unit': 'mg'},
                  },
                  'meals': {
                    'breakfast': [],
                    'lunch': [],
                    'dinner': [],
                    'snacks': [],
                  },
                },
              ),
            );
          },
        ),
      );
      final nutritionApi = NutritionApiService(accessToken: 'token', dio: dio);
      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: nutritionApi,
            localStore: InMemoryNutritionStore(),
            preferences: const UserPreferences(
              focusNutrients: ['fiber', 'sugars', 'sodium', 'vitamin_c'],
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // The picked four replace the classic macro trio, in the picked order.
      expect(find.text('Fiber'), findsOneWidget);
      expect(find.text('Sugars'), findsOneWidget);
      expect(find.text('Sodium'), findsOneWidget);
      expect(find.text('Vitamin C'), findsOneWidget);
      expect(find.text('Protein'), findsNothing);

      expect(find.text('12 / 30 g'), findsOneWidget);
      // Over its target, without a warning: those are opt-in (KAN-38).
      expect(find.text('95 / 90 g'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
      // Sodium has no server data on an empty day -> plain zero, mg unit.
      expect(find.text('0 / 2300 mg'), findsOneWidget);
      expect(find.text('30 / 80 mg'), findsOneWidget);
    },
  );

  testWidgets(
    'shows cached day offline when the network fails (no error banner)',
    (WidgetTester tester) async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
              ),
            );
          },
        ),
      );
      final nutritionApi = NutritionApiService(accessToken: 'token', dio: dio);
      // A day synced in an earlier session: seeded marker + entry-level rows.
      final store = InMemoryNutritionStore(
        seedPayloads: {_todayKey(): _dayPayload(date: _todayKey(), kcal: 1500)},
      );
      store.entries['cached-uuid'] = makeStoredEntry(
        uuid: 'cached-uuid',
        quantityG: 1000,
        kcal: 1500,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: nutritionApi,
            localStore: store,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The locally known day is rendered (1500 kcal eaten) and the failed
      // sync is swallowed rather than shown as an error.
      expect(find.text('700'), findsOneWidget);
      expect(find.text('Unable to load nutrition data.'), findsNothing);
    },
  );

  testWidgets(
    'shows the waiting-to-sync chip while offline writes are queued (KAN-56)',
    (WidgetTester tester) async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
              ),
            );
          },
        ),
      );
      final nutritionApi = NutritionApiService(accessToken: 'token', dio: dio);
      // A previously seeded day plus an entry logged offline: its create op
      // is still queued in the outbox.
      final store = InMemoryNutritionStore(
        seedPayloads: {_todayKey(): _dayPayload(date: _todayKey(), kcal: 150)},
      );
      store.entries['offline-uuid'] = makeStoredEntry(
        uuid: 'offline-uuid',
        serverId: null,
        pending: true,
      );
      await store.enqueueOp(
        kind: OutboxOp.create,
        entryUuid: 'offline-uuid',
        payload: const {'food_item_id': 7},
        queuedAt: DateTime.now().toUtc(),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: nutritionApi,
            localStore: store,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pendingSyncChip')), findsOneWidget);
      expect(find.text('1 change waiting to sync'), findsOneWidget);
    },
  );

  testWidgets('the sync chip is absent when the outbox is empty', (
    WidgetTester tester,
  ) async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: _dayPayload(date: _todayKey(), kcal: 500),
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: LuminaHealthTheme.dark(),
        home: NutritionTodayPage(
          accessToken: 'token',
          onLogout: () async {},
          nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
          localStore: InMemoryNutritionStore(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pendingSyncChip')), findsNothing);
  });

  testWidgets(
    'failed first load shows Retry on the error banner and it recovers',
    (WidgetTester tester) async {
      var failRequests = true;
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (failRequests) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                ),
              );
              return;
            }
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: _dayPayload(date: _todayKey(), kcal: 1200),
              ),
            );
          },
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
            localStore: InMemoryNutritionStore(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Nothing cached for the day, so the failure surfaces with a way out.
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('1000'), findsNothing);

      failRequests = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('Retry'), findsNothing);
      expect(find.text('1000'), findsOneWidget);
    },
  );

  testWidgets('pull-to-refresh re-syncs the day', (WidgetTester tester) async {
    var requestCount = 0;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requestCount++;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: _dayPayload(date: _todayKey(), kcal: 900),
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: LuminaHealthTheme.dark(),
        home: NutritionTodayPage(
          accessToken: 'token',
          onLogout: () async {},
          nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
          localStore: InMemoryNutritionStore(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final before = requestCount;
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();

    expect(requestCount, greaterThan(before));
  });

  testWidgets(
    'hero labels the add-food CTA and merges the kcal stat for a11y',
    (WidgetTester tester) async {
      final handle = tester.ensureSemantics();
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: _dayPayload(date: _todayKey(), kcal: 700),
              ),
            );
          },
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
            localStore: InMemoryNutritionStore(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The primary CTA announces itself instead of a bare "button".
      expect(
        tester.getSemantics(find.byKey(const Key('addFood'))),
        containsSemantics(label: 'Add food', isButton: true),
      );
      // The ring center reads as one stat, not "1500" / "kcal left" fragments.
      expect(
        find.bySemanticsLabel(RegExp(r'^\d+ kilocalories left$')),
        findsOneWidget,
      );
      handle.dispose();
    },
  );

  testWidgets('first open full-fetches the day and seeds the local store', (
    WidgetTester tester,
  ) async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: _dayPayload(date: _todayKey(), kcal: 2000),
            ),
          );
        },
      ),
    );
    final nutritionApi = NutritionApiService(accessToken: 'token', dio: dio);
    final store = InMemoryNutritionStore();

    await tester.pumpWidget(
      MaterialApp(
        theme: LuminaHealthTheme.dark(),
        home: NutritionTodayPage(
          accessToken: 'token',
          onLogout: () async {},
          nutritionApi: nutritionApi,
          localStore: store,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The first open of a day full-fetches the server view and seeds the
    // local store so later refreshes can be cheap delta pulls.
    expect(find.text('200'), findsOneWidget);
    expect(store.payloadWrites, contains(_todayKey()));
  });

  testWidgets(
    'eaten kcal equals the sum of the meal cards for fractional entries '
    '(KAN-99)',
    (WidgetTester tester) async {
      // Three 100.4-kcal entries: the raw sum (301.2) rounds to 301, but each
      // visible row rounds to 100 — every surface must agree on 300 (round
      // per entry, then sum), or the ring disagrees with the meal cards.
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'date': _todayKey(),
                  'totals': {
                    'kcal': 301.2,
                    'protein_g': 0,
                    'carbs_g': 0,
                    'fat_g': 0,
                  },
                  'meals': {
                    'breakfast': [
                      _entryPayload(
                        date: _todayKey(),
                        kcal: 100.4,
                        id: 1,
                        mealType: 'breakfast',
                      ),
                      _entryPayload(
                        date: _todayKey(),
                        kcal: 100.4,
                        id: 2,
                        mealType: 'breakfast',
                      ),
                    ],
                    'lunch': [
                      _entryPayload(
                        date: _todayKey(),
                        kcal: 100.4,
                        id: 3,
                        mealType: 'lunch',
                      ),
                    ],
                    'dinner': [],
                    'snacks': [],
                  },
                },
              ),
            );
          },
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
            localStore: InMemoryNutritionStore(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Ring: 200 (breakfast) + 100 (lunch), not totals.kcal rounded to 301.
      expect(find.text('1900'), findsOneWidget);
      expect(find.text('1899'), findsNothing);
      expect(find.text('200 kcal', skipOffstage: false), findsWidgets);
      expect(find.text('100 kcal', skipOffstage: false), findsWidgets);
    },
  );

  testWidgets(
    'pinned date bar stays visible on scroll and Today chip returns to today',
    (WidgetTester tester) async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: _dayPayload(date: _todayKey(), kcal: 0),
              ),
            );
          },
        ),
      );
      final nutritionApi = NutritionApiService(accessToken: 'token', dio: dio);
      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: nutritionApi,
            localStore: InMemoryNutritionStore(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // On today: no Today chip, and the next-day chevron is disabled.
      expect(find.byKey(const Key('todayChip')), findsNothing);
      final nextButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip('Next day'),
          matching: find.byType(IconButton),
        ),
      );
      expect(nextButton.onPressed, isNull);

      // Step back a day: label flips and the Today chip appears.
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pumpAndSettle();
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.byKey(const Key('todayChip')), findsOneWidget);

      // Scroll the content away: the date bar stays pinned near the top.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.text('Yesterday'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Yesterday')).dy, lessThan(60));

      // The chip returns to today and disappears once there.
      await tester.tap(find.byKey(const Key('todayChip')));
      await tester.pumpAndSettle();
      expect(find.text('Today'), findsOneWidget);
      expect(find.byKey(const Key('todayChip')), findsNothing);
    },
  );

  testWidgets('empty meal offers "Add food" and opens it with that meal '
      'preselected (KAN-36)', (WidgetTester tester) async {
    // Tall viewport so all four meal cards are onstage and tappable.
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: _dayPayload(date: _todayKey(), kcal: 0),
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: LuminaHealthTheme.dark(),
        home: NutritionTodayPage(
          accessToken: 'token',
          onLogout: () async {},
          nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
          localStore: InMemoryNutritionStore(),
          localDb: _FakeLocalDb(),
          foodsApi: _FakeFoodsApi(),
          offClient: _FakeOffClient(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No food logged'), findsNWidgets(4));

    await tester.tap(find.byKey(const Key('addFood-lunch')));
    await tester.pumpAndSettle();

    // Landed on add-food with Lunch already selected (the meal selector
    // tile is the only 'Lunch' text on that page).
    expect(find.byType(AddFoodPage), findsOneWidget);
    expect(find.text('Lunch'), findsOneWidget);
  });

  testWidgets('every logged meal has its own accent (KAN-3)', (
    WidgetTester tester,
  ) async {
    _tallView(tester);
    await tester.pumpWidget(
      _mealsPage({for (final meal in MealType.values) meal: 100}),
    );
    await tester.pumpAndSettle();

    final context = tester.element(find.byType(NutritionTodayPage));
    final badges = tester.widgetList<MealBadge>(find.byType(MealBadge));
    expect(
      {for (final badge in badges) badge.name: badge.color},
      {
        for (final meal in MealType.values)
          meal.label: mealTypeAccent(context, meal),
      },
    );
    expect(
      badges.map((badge) => badge.color).toSet(),
      hasLength(MealType.values.length),
    );
  });

  testWidgets('the day arrows stay put, so days can be stepped quickly', (
    tester,
  ) async {
    _tallView(tester);
    await tester.pumpWidget(_mealsPage({}));
    await tester.pumpAndSettle();
    final previous = tester.getRect(find.byTooltip('Previous day'));
    final next = tester.getRect(find.byTooltip('Next day'));

    // Back to a full week, so every label width is covered.
    for (var day = 0; day < 8; day++) {
      await tester.tapAt(previous.center);
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(tester.getRect(find.byTooltip('Previous day')), previous);
      expect(tester.getRect(find.byTooltip('Next day')), next);
    }
  });

  group('the summary', () {
    Future<void> pumpAt(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _mealsPage({for (final meal in MealType.values) meal: 400}),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('stays put while the meals scroll under it', (tester) async {
      await pumpAt(tester, const Size(390, 760));
      final ring = tester.getRect(find.byType(CalorieRing));
      final link = tester.getRect(find.byType(FocusNutrientsPanel));
      final breakfast = tester.getTopLeft(find.text('Breakfast')).dy;

      // Dragging on the summary itself scrolls the meals too.
      for (final from in [
        ring.center.translate(0, -60),
        const Offset(200, 700),
      ]) {
        await tester.dragFrom(from, const Offset(0, -80));
        await tester.pumpAndSettle();
      }
      expect(tester.getRect(find.byType(CalorieRing)), ring);
      expect(tester.getRect(find.byType(FocusNutrientsPanel)), link);
      expect(
        tester.getTopLeft(find.text('Breakfast', skipOffstage: false)).dy,
        lessThan(breakfast - 80),
      );

      // Still live, and the last meal can be reached.
      await tester.tap(find.byKey(const Key('addFood')));
      await tester.pumpAndSettle();
      expect(find.byType(AddFoodPage), findsOneWidget);
      Navigator.of(tester.element(find.byType(AddFoodPage))).pop();
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(
        find.byTooltip('Add food to Dinner').hitTestable(),
        findsOneWidget,
      );
    });

    testWidgets('a ring tap brings its meal into view', (tester) async {
      await pumpAt(tester, const Size(390, 760));
      final ring = tester.getRect(find.byType(CalorieRing));
      double offset() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .pixels;
      // Four equal meals over 2200: each has a bit under a fifth of the ring.
      Future<void> tapMeal(int index) async {
        await tester.tapAt(
          ring.center +
              Offset.fromDirection(
                ((index + 0.5) * 0.18 - 0.25) * 2 * math.pi,
                115,
              ),
        );
        await tester.pumpAndSettle();
      }

      void expectInView(String meal) {
        final section = tester.getRect(
          find.ancestor(
            of: find.text(meal),
            matching: find.byType(TodayMealSection),
          ),
        );
        final summaryEnd = tester
            .getRect(find.byType(FocusNutrientsPanel))
            .bottom;
        expect(section.top, greaterThanOrEqualTo(summaryEnd));
        expect(section.bottom, lessThanOrEqualTo(760));
      }

      await tapMeal(3);
      expectInView('Dinner');
      final atDinner = offset();
      expect(atDinner, greaterThan(0));

      // Clearing the highlight leaves the list alone.
      await tapMeal(3);
      expect(offset(), atDinner);

      await tapMeal(0);
      expectInView('Breakfast');
      // Already in view: nothing moves.
      final atBreakfast = offset();
      await tapMeal(0);
      await tapMeal(0);
      expect(offset(), atBreakfast);
      expect(tester.getRect(find.byType(CalorieRing)), ring);
    });

    testWidgets('at 2x text it stays only when meals keep enough room', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await pumpAt(tester, const Size(390, 1200));
      final summaryEnd = tester
          .getRect(find.byType(FocusNutrientsPanel))
          .bottom;

      for (final (room, pinned) in [(220.0, true), (100.0, false)]) {
        await pumpAt(tester, Size(390, summaryEnd + room));
        final ring = tester.getRect(find.byType(CalorieRing)).top;
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byType(CalorieRing, skipOffstage: false)).top,
          pinned ? ring : lessThan(ring - 100),
          reason: '$room left',
        );
        // Either way the meals did scroll.
        final list = find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        );
        expect(
          tester.state<ScrollableState>(list.first).position.pixels,
          greaterThan(100),
        );
      }
    });

    testWidgets('scrolls away when it would leave no room for meals', (
      tester,
    ) async {
      await pumpAt(tester, const Size(360, 560));
      final ring = tester.getRect(find.byType(CalorieRing));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byType(CalorieRing)).top,
        lessThan(ring.top - 100),
      );
    });
  });

  group('highlighting a meal', () {
    // Breakfast 550, lunch 1100: a quarter and half of the 2200 goal.
    const day = {MealType.breakfast: 550, MealType.lunch: 1100};

    /// Taps the ring's band at [turn], a fraction of the circle from the top.
    Future<void> tapRing(WidgetTester tester, double turn) async {
      final ring = tester.getRect(find.byType(CalorieRing));
      await tester.tapAt(
        ring.center + Offset.fromDirection((turn - 0.25) * 2 * math.pi, 115),
      );
      await tester.pumpAndSettle();
    }

    MealType? selected(WidgetTester tester) =>
        tester.widget<CalorieRing>(find.byType(CalorieRing)).selectedMeal;

    Iterable<String> highlighted(WidgetTester tester) => tester
        .widgetList<TodayMealSection>(find.byType(TodayMealSection))
        .where((section) => section.selected)
        .map((section) => section.meal.name);

    testWidgets('tapping a ring section shows which meal it is', (
      tester,
    ) async {
      _tallView(tester);
      await tester.pumpWidget(_mealsPage(day));
      await tester.pumpAndSettle();
      final button = tester.getRect(find.byKey(const Key('addFood')));
      expect(find.text('550'), findsOneWidget); // left of 2200

      await tapRing(tester, 0.5);
      expect(selected(tester), MealType.lunch);
      expect(highlighted(tester), ['Lunch']);
      expect(find.text('kcal · Lunch'), findsOneWidget);
      expect(find.text('1100'), findsOneWidget);
      // The button must not move from under the thumb.
      expect(tester.getRect(find.byKey(const Key('addFood'))), button);

      await tapRing(tester, 0.1);
      expect(highlighted(tester), ['Breakfast']);

      // The same section again clears it.
      await tapRing(tester, 0.1);
      expect(highlighted(tester), isEmpty);
      expect(find.text('kcal left'), findsOneWidget);

      // The dashed remainder belongs to no meal.
      await tapRing(tester, 0.9);
      expect(highlighted(tester), isEmpty);
    });

    testWidgets('the badge does the same and Add food targets the meal', (
      tester,
    ) async {
      _tallView(tester);
      await tester.pumpWidget(_mealsPage(day));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Lunch'));
      await tester.pumpAndSettle();
      expect(selected(tester), MealType.lunch);

      await tester.tap(find.byKey(const Key('addFood')));
      await tester.pumpAndSettle();
      final page = tester.widget<AddFoodPage>(find.byType(AddFoodPage));
      expect(page.initialMeal, MealType.lunch);
    });

    testWidgets('a meal has its own add button, whatever is highlighted', (
      tester,
    ) async {
      _tallView(tester);
      await tester.pumpWidget(_mealsPage(day));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Breakfast'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Add food to Lunch'));
      await tester.pumpAndSettle();
      final page = tester.widget<AddFoodPage>(find.byType(AddFoodPage));
      expect(page.initialMeal, MealType.lunch);
    });

    testWidgets('changing the day clears it', (tester) async {
      _tallView(tester);
      await tester.pumpWidget(_mealsPage(day));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lunch'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Previous day'));
      await tester.pumpAndSettle();
      expect(selected(tester), isNull);
    });

    testWidgets('applies at once when animations are off', (tester) async {
      _tallView(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(_mealsPage(day));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(MealBadge).first);
      await tester.pump();
      expect(highlighted(tester), ['Breakfast']);
      expect(find.text('kcal · Breakfast'), findsOneWidget);
    });
  });

  testWidgets('tapping a food opens its meal in the detail sheet', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'date': _todayKey(),
                'totals': {
                  'kcal': 150,
                  'protein_g': 5,
                  'carbs_g': 27,
                  'fat_g': 3,
                },
                'meals': {
                  'breakfast': [],
                  'lunch': [
                    {
                      'id': 1,
                      'client_uuid': 'uuid-1',
                      'meal_type': 'lunch',
                      'consumed_at': '${_todayKey()}T12:00:00Z',
                      'quantity_g': 100,
                      'kcal': 150,
                      'updated_at': '${_todayKey()}T12:00:00Z',
                      'food_item': {
                        'id': 7,
                        'name': 'Oatmeal',
                        'kcal_100g': 150,
                      },
                    },
                  ],
                  'dinner': [],
                  'snacks': [],
                },
              },
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: LuminaHealthTheme.dark(),
        home: NutritionTodayPage(
          accessToken: 'token',
          onLogout: () async {},
          nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
          localStore: InMemoryNutritionStore(),
          localDb: _FakeLocalDb(),
          foodsApi: _FakeFoodsApi(),
          offClient: _FakeOffClient(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No food logged'), findsNWidgets(3));

    await tester.tap(find.text('Oatmeal'));
    await tester.pumpAndSettle();
    expect(find.byType(MealDetailSheet), findsOneWidget);
    expect(find.byType(AddFoodPage), findsNothing);
  });

  testWidgets('food thumbnail goes through FoodImage (placeholder + retry + '
      'downscaled decode, KAN-60)', (WidgetTester tester) async {
    // Tall viewport so the meal cards are on screen (they sit below the
    // summary sections at the default 600px height).
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'date': _todayKey(),
                'totals': {
                  'kcal': 150,
                  'protein_g': 5,
                  'carbs_g': 27,
                  'fat_g': 3,
                },
                'meals': {
                  'breakfast': [],
                  'lunch': [
                    {
                      'id': 1,
                      'client_uuid': 'uuid-1',
                      'meal_type': 'lunch',
                      'consumed_at': '${_todayKey()}T12:00:00Z',
                      'quantity_g': 100,
                      'kcal': 150,
                      'updated_at': '${_todayKey()}T12:00:00Z',
                      'food_item': {
                        'id': 7,
                        'name': 'Oatmeal',
                        'kcal_100g': 150,
                        'image_url': 'https://example.com/oatmeal.jpg',
                      },
                    },
                  ],
                  'dinner': [],
                  'snacks': [],
                },
              },
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: LuminaHealthTheme.dark(),
        home: NutritionTodayPage(
          accessToken: 'token',
          onLogout: () async {},
          nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
          localStore: InMemoryNutritionStore(),
          localDb: _FakeLocalDb(),
          foodsApi: _FakeFoodsApi(),
          offClient: _FakeOffClient(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The lunch food's 44px thumbnail renders via FoodImage — the raw
    // Image.network (no loadingBuilder, full-size decode) is gone. The
    // test HTTP client fails the fetch, which FoodImage absorbs into its
    // retry state instead of an uncaught exception. Only the lunch food
    // carries an image URL, so exactly one FoodImage is on the page.
    expect(find.byType(FoodImage), findsOneWidget);
  });

  testWidgets('informational text is 11px or more (KAN-40)', (
    WidgetTester tester,
  ) async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'date': _todayKey(),
                'totals': {
                  'kcal': 1200,
                  'protein_g': 100,
                  'carbs_g': 130,
                  'fat_g': 35,
                },
                'meals': {
                  'breakfast': [],
                  'lunch': [],
                  'dinner': [],
                  'snacks': [],
                },
              },
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: LuminaHealthTheme.dark(),
        home: NutritionTodayPage(
          accessToken: 'token',
          onLogout: () async {},
          nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
          localStore: InMemoryNutritionStore(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    TextStyle styleOf(Finder finder) => tester.widget<Text>(finder).style!;

    expect(styleOf(find.text('kcal left')).fontSize, greaterThanOrEqualTo(11));
    expect(
      styleOf(find.text('No food logged').first).fontSize,
      greaterThanOrEqualTo(11),
    );
  });

  /// Routes the three calls the copy/duplicate flows make: entry creates echo
  /// the request as a server entry, deletes ack with 204, everything else gets
  /// an empty day/sync payload. [createDelay] holds the create response
  /// open so a test can act while a copy is still in flight.
  Dio copyDio(
    List<Map<String, dynamic>> createBodies, {
    Duration? createDelay,
  }) {
    var nextId = 100;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'POST' &&
              options.path.endsWith('/nutrition/entries')) {
            final body = (options.data as Map).cast<String, dynamic>();
            createBodies.add(body);
            void respond() => handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 201,
                data: {
                  'id': nextId++,
                  'client_uuid': body['client_uuid'],
                  'meal_type': body['meal_type'],
                  'consumed_at': body['consumed_at'],
                  'quantity_g': body['quantity_g'],
                  'kcal': 180,
                  'updated_at': body['consumed_at'],
                  'food_item': {'id': 7, 'name': 'Test Food', 'kcal_100g': 150},
                },
              ),
            );
            if (createDelay != null) {
              Future<void>.delayed(createDelay, respond);
            } else {
              respond();
            }
            return;
          }
          if (options.method == 'DELETE') {
            handler.resolve(Response(requestOptions: options, statusCode: 204));
            return;
          }
          if (options.path.contains('/entries/sync')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {'entries': [], 'next_cursor': '', 'has_more': false},
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: _dayPayload(date: _todayKey(), kcal: 0),
            ),
          );
        },
      ),
    );
    return dio;
  }

  /// A store that already knows yesterday: seeded, with one breakfast entry.
  InMemoryNutritionStore storeWithYesterdayBreakfast() {
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final yesterdayKey = NutritionApiService.formatDate(yesterday);
    final store = InMemoryNutritionStore(
      seedPayloads: {yesterdayKey: _dayPayload(date: yesterdayKey, kcal: 180)},
    );
    store.entries['y-1'] = makeStoredEntry(
      uuid: 'y-1',
      serverId: 11,
      mealType: 'breakfast',
      consumedAt: DateTime(yesterday.year, yesterday.month, yesterday.day, 8),
      quantityG: 120,
      kcal: 180,
    );
    return store;
  }

  group('copy previous day (KAN-51)', () {
    Widget app(Dio dio, InMemoryNutritionStore store) {
      return MaterialApp(
        theme: LuminaHealthTheme.dark(),
        home: NutritionTodayPage(
          accessToken: 'token',
          onLogout: () async {},
          nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
          localStore: store,
        ),
      );
    }

    testWidgets('empty meal offers the shortcut only when yesterday has it', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(app(copyDio([]), storeWithYesterdayBreakfast()));
      await tester.pumpAndSettle();

      // Only breakfast — the meal yesterday actually had — gets the shortcut.
      expect(find.byKey(const Key('copyPrevious-breakfast')), findsOneWidget);
      expect(find.text('Copy from yesterday'), findsOneWidget);
      expect(find.byKey(const Key('copyPrevious-lunch')), findsNothing);
    });

    testWidgets('shortcut is absent when nothing is known about yesterday', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(app(copyDio([]), InMemoryNutritionStore()));
      await tester.pumpAndSettle();

      expect(find.text('Copy from yesterday'), findsNothing);
    });

    testWidgets('one tap re-logs the meal as new entries, Undo removes them', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final createBodies = <Map<String, dynamic>>[];
      final store = storeWithYesterdayBreakfast();
      await tester.pumpWidget(app(copyDio(createBodies), store));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('copyPrevious-breakfast')));
      await tester.pumpAndSettle();

      // Same food and amount, but a brand-new client identity (KAN-28: the
      // uuid is the entry's identity for life — a copy must never reuse it).
      expect(createBodies, hasLength(1));
      expect(createBodies.single['food_item_id'], 7);
      expect(createBodies.single['meal_type'], 'breakfast');
      expect(createBodies.single['quantity_g'], 120);
      expect(createBodies.single['client_uuid'], isNot('y-1'));

      // The copy is on today's breakfast card and the shortcut is gone.
      expect(find.text('Test Food'), findsOneWidget);
      expect(find.byKey(const Key('copyPrevious-breakfast')), findsNothing);
      expect(find.text('Copied 1 food'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(find.text('Test Food'), findsNothing);
      expect(find.byKey(const Key('copyPrevious-breakfast')), findsOneWidget);
    });

    testWidgets('rapid double tap copies the meal only once', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final createBodies = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        app(
          // Hold the create open so the second tap lands mid-copy — the
          // real-world double-tap window.
          copyDio(createBodies, createDelay: const Duration(milliseconds: 300)),
          storeWithYesterdayBreakfast(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('copyPrevious-breakfast')));
      // No pump between taps: the stale frame still shows the button, so
      // this exercises the in-flight guard rather than the rebuild.
      await tester.tap(find.byKey(const Key('copyPrevious-breakfast')));

      // Once the rebuild lands the shortcut is hidden for the whole copy.
      await tester.pump();
      expect(find.byKey(const Key('copyPrevious-breakfast')), findsNothing);

      // Release the held create (pumpAndSettle alone never advances the
      // clock while no frame is scheduled) and let the copy finish.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      // A copy mints fresh uuids, so a duplicate request would double the
      // meal — only the first tap may reach the repository.
      expect(createBodies, hasLength(1));
      expect(find.text('Copied 1 food'), findsOneWidget);
    });
  });

  group('duplicate meal', () {
    testWidgets(
      'duplicating a past meal stages it into add-food, logs to today, and '
      'jumps back to today',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(800, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final createBodies = <Map<String, dynamic>>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: LuminaHealthTheme.dark(),
            home: NutritionTodayPage(
              accessToken: 'token',
              onLogout: () async {},
              nutritionApi: NutritionApiService(
                accessToken: 'token',
                dio: copyDio(createBodies),
              ),
              localStore: storeWithYesterdayBreakfast(),
              localDb: _FakeLocalDb(),
              foodsApi: _FakeFoodsApi(),
              offClient: _FakeOffClient(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Browse to yesterday and open its logged breakfast.
        await tester.tap(find.byTooltip('Previous day'));
        await tester.pumpAndSettle();
        expect(find.text('Yesterday'), findsOneWidget);
        await tester.tap(_foodIn('Breakfast'));
        await tester.pumpAndSettle();

        // Duplicate closes the sheet and lands on add-food with the meal's
        // foods pre-staged at their logged amounts — nothing written yet.
        await tester.tap(find.byKey(const Key('duplicateMeal')));
        await tester.pumpAndSettle();
        expect(find.byType(AddFoodPage), findsOneWidget);
        expect(find.text('ADDED ITEMS'), findsOneWidget);
        expect(find.text('1 item'), findsOneWidget);
        expect(createBodies, isEmpty);

        await tester.tap(find.text('Log to Breakfast'));
        await tester.pumpAndSettle();

        // Same food and amount, fresh entry, consumed *today* (the duplicate
        // targets today no matter which day was being browsed).
        expect(createBodies, hasLength(1));
        expect(createBodies.single['food_item_id'], 7);
        expect(createBodies.single['meal_type'], 'breakfast');
        expect(createBodies.single['quantity_g'], 120);
        expect(createBodies.single['client_uuid'], isNot('y-1'));
        final consumedAt = DateTime.parse(
          createBodies.single['consumed_at'] as String,
        ).toLocal();
        expect(DateUtils.isSameDay(consumedAt, DateTime.now()), isTrue);

        // The page jumped from yesterday back to today to show the result.
        expect(find.text('Today'), findsOneWidget);
        expect(find.text('Meal logged'), findsOneWidget);
        expect(find.text('Test Food'), findsOneWidget);
      },
    );

    testWidgets('backing out of a duplicate logs nothing and stays put', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final createBodies = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: NutritionApiService(
              accessToken: 'token',
              dio: copyDio(createBodies),
            ),
            localStore: storeWithYesterdayBreakfast(),
            localDb: _FakeLocalDb(),
            foodsApi: _FakeFoodsApi(),
            offClient: _FakeOffClient(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Previous day'));
      await tester.pumpAndSettle();
      await tester.tap(_foodIn('Breakfast'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('duplicateMeal')));
      await tester.pumpAndSettle();
      expect(find.byType(AddFoodPage), findsOneWidget);

      // Abandoning the staged copy must not log anything or yank the user
      // off the day they were browsing.
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      expect(createBodies, isEmpty);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Meal logged'), findsNothing);
    });

    testWidgets(
      'backing out after a partially failed duplicate still jumps to today',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(800, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Yesterday's breakfast has a second food: an unsynced custom food
        // whose upsert the server rejects, so the duplicate submit logs the
        // first entry to today and then fails mid-list.
        final store = storeWithYesterdayBreakfast();
        final now = DateTime.now();
        final yesterday = DateTime(now.year, now.month, now.day - 1);
        store.entries['y-2'] = makeStoredEntry(
          uuid: 'y-2',
          serverId: 12,
          mealType: 'breakfast',
          consumedAt: DateTime(
            yesterday.year,
            yesterday.month,
            yesterday.day,
            9,
          ),
          quantityG: 50,
          kcal: 90,
          food: FoodItem(
            source: customSource,
            externalId: 'custom-broken',
            name: 'Broken Custom',
            brands: '',
            kcal100g: 180,
            proteinG100g: 5,
            carbsG100g: 10,
            fatG100g: 2,
            rawSourceJson: '{}',
          ),
        );

        final createBodies = <Map<String, dynamic>>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: LuminaHealthTheme.dark(),
            home: NutritionTodayPage(
              accessToken: 'token',
              onLogout: () async {},
              nutritionApi: NutritionApiService(
                accessToken: 'token',
                dio: copyDio(createBodies),
              ),
              localStore: store,
              localDb: _FakeLocalDb(),
              foodsApi: _RejectingFoodsApi(),
              offClient: _FakeOffClient(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Previous day'));
        await tester.pumpAndSettle();
        await tester.tap(_foodIn('Breakfast'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('duplicateMeal')));
        await tester.pumpAndSettle();
        expect(find.byType(AddFoodPage), findsOneWidget);

        await tester.tap(find.text('Log to Breakfast'));
        await tester.pumpAndSettle();

        // First food logged, then the custom upsert failed: the page stays
        // open reporting the failure, with the first entry already created.
        expect(createBodies, hasLength(1));
        expect(find.byType(AddFoodPage), findsOneWidget);
        expect(find.textContaining('Could not log'), findsOneWidget);

        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();

        // No clean submit, but an entry landed on today — the page must
        // jump there so the logged copy isn't off-screen. No success snack.
        expect(find.text('Today'), findsOneWidget);
        expect(find.text('Test Food'), findsOneWidget);
        expect(find.text('Meal logged'), findsNothing);
      },
    );
  });

  testWidgets(
    'today page survives max system text scale without overflow (KAN-40)',
    (WidgetTester tester) async {
      // Phone-sized viewport at the largest Android text scale; any RenderFlex
      // overflow fails the test via the reported FlutterError.
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'date': _todayKey(),
                  // Over-goal totals produce the longest status strings
                  // ("+320 kcal over" beats "50g left").
                  'totals': {
                    'kcal': 2520,
                    'protein_g': 170,
                    'carbs_g': 275,
                    'fat_g': 82,
                  },
                  'meals': {
                    'breakfast': [],
                    'lunch': [
                      {
                        'id': 1,
                        'client_uuid': 'uuid-1',
                        'meal_type': 'lunch',
                        'consumed_at': '${_todayKey()}T12:00:00Z',
                        'quantity_g': 100,
                        'kcal': 150,
                        'updated_at': '${_todayKey()}T12:00:00Z',
                        'food_item': {
                          'id': 7,
                          'name': 'Oatmeal',
                          'kcal_100g': 150,
                        },
                      },
                    ],
                    'dinner': [],
                    'snacks': [],
                  },
                },
              ),
            );
          },
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
            localStore: InMemoryNutritionStore(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll to the bottom so the meal cards lay out too.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1600));
      await tester.pumpAndSettle();
    },
  );

  group('today page at 2x text on a 390x844 phone', () {
    Future<void> pumpTwoEntryDay(WidgetTester tester) async {
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);

      final date = _todayKey();
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'date': date,
                  // 895 eaten against the 2200 default goal leaves a
                  // four-digit "1305" in the ring, the golden's overflow case.
                  'totals': {
                    'kcal': 895,
                    'protein_g': 57,
                    'carbs_g': 102,
                    'fat_g': 31,
                  },
                  'meals': {
                    'breakfast': [
                      _entryPayload(
                        date: date,
                        kcal: 410,
                        mealType: 'breakfast',
                      ),
                    ],
                    'lunch': [_entryPayload(date: date, kcal: 485, id: 2)],
                    'dinner': [],
                    'snacks': [],
                  },
                },
              ),
            );
          },
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: LuminaHealthTheme.dark(),
          home: NutritionTodayPage(
            accessToken: 'token',
            onLogout: () async {},
            nutritionApi: NutritionApiService(accessToken: 'token', dio: dio),
            localStore: InMemoryNutritionStore(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder pageScrollable() => find
        .descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        )
        .first;

    testWidgets('the ring center value stays inside the ring', (tester) async {
      await pumpTwoEntryDay(tester);

      final ring = tester.getRect(find.byType(CalorieRing));
      final value = tester.getRect(find.text('1305'));
      final button = tester.getRect(find.byKey(const Key('addFood')));
      // Every corner must clear the ring, not just the width.
      for (final corner in [
        value.topLeft,
        value.topRight,
        value.bottomLeft,
        value.bottomRight,
        button.bottomLeft,
        button.bottomRight,
      ]) {
        expect(
          (corner - ring.center).distance,
          lessThanOrEqualTo(CalorieRing.innerRadius),
          reason: 'centre corner $corner paints over the ring $ring',
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('focus nutrient labels reflow instead of truncating', (
      tester,
    ) async {
      await pumpTwoEntryDay(tester);

      final card = tester.getRect(find.byType(FocusNutrientRows));
      for (final label in ['Protein', 'Carbs', 'Fat']) {
        final finder = find.text(label);
        expect(finder, findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(finder).didExceedMaxLines,
          isFalse,
          reason: '$label is truncated',
        );
        final rect = tester.getRect(finder);
        expect(rect.left, greaterThanOrEqualTo(card.left));
        expect(rect.right, lessThanOrEqualTo(card.right));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('meal titles are not truncated', (tester) async {
      await pumpTwoEntryDay(tester);

      for (final title in ['Breakfast', 'Lunch', 'Dinner', 'Snacks']) {
        final finder = find.text(title);
        await tester.scrollUntilVisible(
          finder,
          200,
          scrollable: pageScrollable(),
        );
        await tester.pumpAndSettle();
        expect(
          tester.renderObject<RenderParagraph>(finder).didExceedMaxLines,
          isFalse,
          reason: '$title is truncated',
        );
        final card = tester.getRect(
          find.ancestor(of: finder, matching: find.byType(TodayMealSection)),
        );
        final rect = tester.getRect(finder);
        expect(rect.left, greaterThanOrEqualTo(card.left));
        expect(rect.right, lessThanOrEqualTo(card.right));
      }
      expect(tester.takeException(), isNull);
    });
  });
}
