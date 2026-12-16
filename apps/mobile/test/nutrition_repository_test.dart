import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitness_app/core/app_log.dart';
import 'package:fitness_app/features/nutrition/data/api_exceptions.dart';
import 'package:fitness_app/features/nutrition/data/nutrition_api_service.dart';
import 'package:fitness_app/features/nutrition/data/nutrition_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'in_memory_nutrition_store.dart';

/// Scripted fake of the nutrition API: an in-memory "server" with a
/// connectivity switch. Emulates the KAN-28 server semantics the repository
/// relies on — uuid dedupe on create, LWW on update/delete, delta pages.
class _FakeNutritionApi implements NutritionApiService {
  // Only used for parseDayLog (pure parsing), never performs I/O.
  final NutritionApiService _parser = NutritionApiService(
    accessToken: 'token',
    dio: Dio(),
  );

  bool offline = false;

  /// Fails updates as network errors while reads still work, so a queued
  /// edit stays in the outbox through a refresh's delta pull.
  bool updatesUnreachable = false;

  /// Scripted server responses keyed like [_checkOnline]'s `what` ('create',
  /// 'update', 'delete', ...): the call throws the mapped [ApiException] until
  /// the key is removed.
  final Map<String, ApiException> failures = {};
  int _nextServerId = 100;

  /// Server-side entries by uuid; value null means tombstone.
  final Map<String, NutritionEntry?> serverEntries = {};
  final List<String> createUuids = [];

  /// Uuids resurrected by an undo re-create (KAN-39): the create arrived for a
  /// tombstoned uuid with a mutation time newer than the delete.
  final List<String> resurrectedUuids = [];
  int updateCalls = 0;
  int deleteCalls = 0;
  int syncCalls = 0;
  int dayFetches = 0;

  /// The `since` of every sync page request; null is a cursor bootstrap.
  final List<String?> syncSinces = [];

  /// Scripted delta pages, consumed one per [fetchSyncPage] with a `since`.
  final List<SyncPage> deltaPages = [];

  Map<String, dynamic> dayPayload = {
    'date': '2024-01-01',
    'totals': {'kcal': 0, 'protein_g': 0, 'carbs_g': 0, 'fat_g': 0},
    'meals': {'breakfast': [], 'lunch': [], 'dinner': [], 'snacks': []},
  };

  void _checkOnline(String what) {
    if (offline) {
      throw ApiException('offline: $what', isNetworkError: true);
    }
    final failure = failures[what];
    if (failure != null) {
      throw failure;
    }
  }

  @override
  Future<NutritionEntry> createEntry({
    required int foodItemId,
    required String mealType,
    required double quantityG,
    DateTime? consumedAt,
    String? clientUuid,
    DateTime? clientUpdatedAt,
  }) async {
    _checkOnline('create');
    if (clientUuid != null && serverEntries.containsKey(clientUuid)) {
      final existing = serverEntries[clientUuid];
      if (existing != null) {
        return existing; // idempotent replay
      }
      // Tombstoned uuid: only a re-create carrying a newer mutation time may
      // resurrect it (KAN-39 undo); this fake treats any mutation time as
      // newer than the tombstone.
      if (clientUpdatedAt != null) {
        resurrectedUuids.add(clientUuid);
      }
    }
    createUuids.add(clientUuid ?? '');
    final entry = NutritionEntry(
      id: _nextServerId++,
      uuid: clientUuid,
      mealType: mealType,
      consumedAt: consumedAt ?? DateTime.now().toUtc(),
      quantityG: quantityG,
      kcal: quantityG * 1.5,
      foodItem: makeTestFood(backendId: foodItemId),
      // Like the real server, a create is stamped with the client's mutation
      // time (clamped there, taken as-is here) — not the replay's arrival
      // time — so edits queued behind it keep their LWW order.
      updatedAt: clientUpdatedAt ?? DateTime.now().toUtc(),
    );
    if (clientUuid != null) {
      serverEntries[clientUuid] = entry;
    }
    return entry;
  }

  @override
  Future<NutritionEntry> updateEntry({
    int? entryId,
    String? entryUuid,
    double? quantityG,
    String? mealType,
    DateTime? clientUpdatedAt,
  }) async {
    _checkOnline('update');
    if (updatesUnreachable) {
      throw ApiException('unreachable: update', isNetworkError: true);
    }
    updateCalls++;
    final existing = serverEntries[entryUuid];
    if (existing == null) {
      throw ApiException('Entry not found.', statusCode: 404);
    }
    if (clientUpdatedAt != null &&
        existing.updatedAt != null &&
        existing.updatedAt!.isAfter(clientUpdatedAt)) {
      return existing; // LWW: newer change stands, respond with it
    }
    final updated = NutritionEntry(
      id: existing.id,
      uuid: existing.uuid,
      mealType: mealType ?? existing.mealType,
      consumedAt: existing.consumedAt,
      quantityG: quantityG ?? existing.quantityG,
      kcal: (quantityG ?? existing.quantityG) * 1.5,
      foodItem: existing.foodItem,
      updatedAt: clientUpdatedAt ?? DateTime.now().toUtc(),
    );
    serverEntries[entryUuid!] = updated;
    return updated;
  }

  @override
  Future<void> deleteEntry({
    int? entryId,
    String? entryUuid,
    DateTime? clientUpdatedAt,
  }) async {
    _checkOnline('delete');
    deleteCalls++;
    if (entryUuid != null) {
      serverEntries[entryUuid] = null;
    }
  }

  @override
  Future<SyncPage> fetchSyncPage({String? since, int? limit}) async {
    _checkOnline('sync');
    syncCalls++;
    syncSinces.add(since);
    if (since == null) {
      return const SyncPage(
        entries: [],
        nextCursor: 'cursor-0',
        hasMore: false,
      );
    }
    if (deltaPages.isEmpty) {
      return SyncPage(entries: const [], nextCursor: since, hasMore: false);
    }
    return deltaPages.removeAt(0);
  }

  @override
  Future<Map<String, dynamic>> fetchDayRaw(DateTime date) async {
    _checkOnline('day');
    dayFetches++;
    return dayPayload;
  }

  @override
  Future<NutritionDayLog> fetchDay(DateTime date) async =>
      parseDayLog(await fetchDayRaw(date));

  @override
  NutritionDayLog parseDayLog(Map<String, dynamic> data) =>
      _parser.parseDayLog(data);

  @override
  Future<Map<String, MealTimeStat>> fetchMealTimes() async => {};

  @override
  void updateToken(String accessToken) {}
}

NutritionEntry _serverEntry({
  required String uuid,
  int id = 500,
  String mealType = 'lunch',
  double quantityG = 100,
  DateTime? consumedAt,
  DateTime? updatedAt,
}) {
  final now = DateTime.now();
  return NutritionEntry(
    id: id,
    uuid: uuid,
    mealType: mealType,
    consumedAt: (consumedAt ?? DateTime(now.year, now.month, now.day, 13))
        .toUtc(),
    quantityG: quantityG,
    kcal: quantityG * 1.5,
    foodItem: makeTestFood(),
    updatedAt: (updatedAt ?? now).toUtc(),
  );
}

void main() {
  late _FakeNutritionApi api;
  late InMemoryNutritionStore store;
  late NutritionRepository repo;
  final today = DateTime.now();

  setUp(() {
    api = _FakeNutritionApi();
    store = InMemoryNutritionStore();
    repo = NutritionRepository(api: api, store: store);
  });

  Future<void> seedToday() async {
    store.dayPayloads[NutritionApiService.formatDate(today)] = api.dayPayload;
    store.cursor = 'cursor-0';
  }

  group('offline create', () {
    test('appears in the local day immediately and queues an op', () async {
      api.offline = true;

      final entry = await repo.createEntry(
        food: makeTestFood(backendId: 7),
        mealType: 'lunch',
        quantityG: 200,
        consumedAt: DateTime(today.year, today.month, today.day, 13),
      );

      expect(entry.uuid, isNotNull);
      expect(entry.id, 0); // no server id yet
      final day = await repo.readCachedDay(today);
      expect(day, isNotNull);
      expect(day!.meals['lunch'], hasLength(1));
      expect(day.totals.kcal, closeTo(300, 0.01)); // 150 kcal/100g × 200 g
      expect(store.outbox, hasLength(1));
      expect(api.createUuids, isEmpty); // never reached the server
    });

    test('replays on reconnect without duplicating', () async {
      api.offline = true;
      final entry = await repo.createEntry(
        food: makeTestFood(backendId: 7),
        mealType: 'lunch',
        quantityG: 200,
        consumedAt: DateTime(today.year, today.month, today.day, 13),
      );

      api.offline = false;
      await seedToday();
      await repo.refreshDay(today);
      // A second refresh must not replay the create again (outbox drained).
      await repo.refreshDay(today);

      expect(api.createUuids, [entry.uuid]);
      expect(store.outbox, isEmpty);
      final stored = store.entries[entry.uuid]!;
      expect(stored.serverId, isNotNull);
      expect(stored.pending, isFalse);
    });

    test(
      'pendingSyncCount tracks queued entries and drains on replay (KAN-56)',
      () async {
        expect(await repo.pendingSyncCount(), 0);

        api.offline = true;
        final first = await repo.createEntry(
          food: makeTestFood(backendId: 7),
          mealType: 'lunch',
          quantityG: 200,
          consumedAt: DateTime(today.year, today.month, today.day, 13),
        );
        await repo.createEntry(
          food: makeTestFood(backendId: 8, name: 'Second'),
          mealType: 'dinner',
          quantityG: 100,
          consumedAt: DateTime(today.year, today.month, today.day, 19),
        );
        // A second queued op for the same entry doesn't inflate the count —
        // it counts entries waiting, not raw ops.
        final entry = await repo.readCachedDay(today);
        await repo.updateEntry(entry!.meals['lunch']!.single, quantityG: 250);
        expect(store.outbox, hasLength(3));
        expect(await repo.pendingSyncCount(), 2);

        api.offline = false;
        await seedToday();
        await repo.refreshDay(today);

        expect(await repo.pendingSyncCount(), 0);
        expect(api.createUuids, contains(first.uuid));
      },
    );

    test('edit queued behind an offline create survives the replay', () async {
      // The create op must carry its own mutation time: were the server to
      // stamp the replay's arrival time instead, the edit queued behind it
      // (older than the replay, newer than the create) would lose LWW and
      // silently revert.
      api.offline = true;
      final entry = await repo.createEntry(
        food: makeTestFood(backendId: 7),
        mealType: 'lunch',
        quantityG: 200,
        consumedAt: DateTime(today.year, today.month, today.day, 13),
      );
      final day = await repo.readCachedDay(today);
      await repo.updateEntry(day!.meals['lunch']!.single, quantityG: 250);

      api.offline = false;
      await seedToday();
      await repo.refreshDay(today);

      expect(store.outbox, isEmpty);
      expect(api.serverEntries[entry.uuid]!.quantityG, 250);
    });

    test('requires a backend-resolved food', () async {
      expect(
        () => repo.createEntry(
          food: makeTestFood(backendId: null),
          mealType: 'lunch',
          quantityG: 100,
          consumedAt: today,
        ),
        throwsA(isA<ApiException>()),
      );
    });
  });

  group('offline edit and delete', () {
    test('edit applies locally and replays with its mutation time', () async {
      await seedToday();
      final uuid = 'synced-1';
      store.entries[uuid] = makeStoredEntry(uuid: uuid, serverId: 500);
      api.serverEntries[uuid] = _serverEntry(
        uuid: uuid,
        updatedAt: DateTime.now().subtract(const Duration(hours: 1)),
      );

      api.offline = true;
      final edited = await repo.updateEntry(
        NutritionEntry(
          id: 500,
          uuid: uuid,
          mealType: 'breakfast',
          consumedAt: store.entries[uuid]!.consumedAt,
          quantityG: 100,
          kcal: 150,
          foodItem: makeTestFood(),
        ),
        quantityG: 250,
      );

      expect(edited!.quantityG, 250);
      expect(store.entries[uuid]!.pending, isTrue);

      api.offline = false;
      await repo.refreshDay(today);

      expect(api.updateCalls, 1);
      expect(api.serverEntries[uuid]!.quantityG, 250);
      expect(store.outbox, isEmpty);
      expect(store.entries[uuid]!.pending, isFalse);
    });

    test('delete tombstones locally, hides the entry, and replays', () async {
      await seedToday();
      final uuid = 'synced-2';
      store.entries[uuid] = makeStoredEntry(uuid: uuid, serverId: 501);
      api.serverEntries[uuid] = _serverEntry(uuid: uuid, id: 501);

      api.offline = true;
      await repo.deleteEntry(
        NutritionEntry(
          id: 501,
          uuid: uuid,
          mealType: 'breakfast',
          consumedAt: store.entries[uuid]!.consumedAt,
          quantityG: 100,
          kcal: 150,
          foodItem: makeTestFood(),
        ),
      );

      final day = await repo.readCachedDay(today);
      expect(day!.meals.values.expand((e) => e), isEmpty);

      api.offline = false;
      await repo.refreshDay(today);

      expect(api.deleteCalls, 1);
      expect(api.serverEntries[uuid], isNull); // tombstoned server-side
      expect(store.entries.containsKey(uuid), isFalse); // purged after ack
    });

    test('deleting a never-synced entry cancels its queued create', () async {
      api.offline = true;
      final entry = await repo.createEntry(
        food: makeTestFood(backendId: 7),
        mealType: 'snacks',
        quantityG: 50,
        consumedAt: DateTime(today.year, today.month, today.day, 16),
      );

      await repo.deleteEntry(entry);

      expect(store.outbox, isEmpty);
      expect(store.entries, isEmpty);

      api.offline = false;
      await seedToday();
      await repo.refreshDay(today);
      expect(api.createUuids, isEmpty); // the create never replayed
    });

    test(
      'restore after an offline delete keeps the uuid and converges',
      () async {
        // Undo of a swipe-delete (KAN-39) while offline: the delete op is still
        // queued when the restore is enqueued behind it; replay must end with
        // the entry alive server-side under its original uuid.
        await seedToday();
        final uuid = 'synced-3';
        store.entries[uuid] = makeStoredEntry(uuid: uuid, serverId: 502);
        api.serverEntries[uuid] = _serverEntry(uuid: uuid, id: 502);
        final entry = NutritionEntry(
          id: 502,
          uuid: uuid,
          mealType: 'breakfast',
          consumedAt: store.entries[uuid]!.consumedAt,
          quantityG: 100,
          kcal: 150,
          foodItem: makeTestFood(backendId: 7),
        );

        api.offline = true;
        await repo.deleteEntry(entry);
        final restored = await repo.restoreEntry(entry);

        // Locally alive again right away, same identity, before any network.
        expect(restored, isNotNull);
        expect(restored!.uuid, uuid);
        final day = await repo.readCachedDay(today);
        expect(day!.meals['breakfast'], hasLength(1));

        api.offline = false;
        await repo.refreshDay(today);

        expect(api.deleteCalls, 1);
        expect(api.resurrectedUuids, [uuid]); // re-create beat the tombstone
        expect(api.serverEntries[uuid], isNotNull);
        expect(store.outbox, isEmpty);
      },
    );

    test('restore of a purged never-synced entry re-creates it', () async {
      api.offline = true;
      final entry = await repo.createEntry(
        food: makeTestFood(backendId: 7),
        mealType: 'snacks',
        quantityG: 50,
        consumedAt: DateTime(today.year, today.month, today.day, 16),
      );
      await repo.deleteEntry(entry); // cancels the queued create entirely

      final restored = await repo.restoreEntry(entry);

      expect(restored, isNotNull);
      expect(restored!.uuid, entry.uuid);
      expect(store.outbox, hasLength(1));

      api.offline = false;
      await seedToday();
      await repo.refreshDay(today);
      expect(api.createUuids, [entry.uuid]);
      expect(api.serverEntries[entry.uuid], isNotNull);
    });
  });

  group('delta sync', () {
    test('merges created, updated and tombstoned entries', () async {
      await seedToday();
      store.entries['gone'] = makeStoredEntry(uuid: 'gone', serverId: 1);
      api.deltaPages.add(
        SyncPage(
          entries: [
            SyncEntry(entry: _serverEntry(uuid: 'new-1'), deleted: false),
            SyncEntry(entry: _serverEntry(uuid: 'gone'), deleted: true),
          ],
          nextCursor: 'cursor-1',
          hasMore: false,
        ),
      );

      final day = await repo.refreshDay(today);

      expect(api.dayFetches, 0); // seeded day: delta pull, no full re-fetch
      expect(store.entries.containsKey('new-1'), isTrue);
      expect(store.entries.containsKey('gone'), isFalse);
      expect(day.meals['lunch'], hasLength(1));
      expect(store.cursor, 'cursor-1');
    });

    test('follows has_more pagination', () async {
      await seedToday();
      api.deltaPages.addAll([
        SyncPage(
          entries: [SyncEntry(entry: _serverEntry(uuid: 'p1'), deleted: false)],
          nextCursor: 'cursor-1',
          hasMore: true,
        ),
        SyncPage(
          entries: [SyncEntry(entry: _serverEntry(uuid: 'p2'), deleted: false)],
          nextCursor: 'cursor-2',
          hasMore: false,
        ),
      ]);

      await repo.refreshDay(today);

      expect(store.entries.keys, containsAll(['p1', 'p2']));
      expect(store.cursor, 'cursor-2');
    });

    test('a page that fails mid-merge commits nothing, keeps the cursor, and '
        'lands in full on the next pull (KAN-120)', () async {
      await seedToday();
      store.failUpsertFor.add('p2');
      SyncPage page() => SyncPage(
        entries: [
          SyncEntry(entry: _serverEntry(uuid: 'p1'), deleted: false),
          SyncEntry(entry: _serverEntry(uuid: 'p2'), deleted: false),
        ],
        nextCursor: 'cursor-1',
        hasMore: false,
      );
      api.deltaPages.add(page());

      await expectLater(repo.refreshDay(today), throwsStateError);

      // The cursor must never move past a change that didn't land locally,
      // and the page's earlier merges roll back with it.
      expect(store.cursor, 'cursor-0');
      expect(store.entries.containsKey('p1'), isFalse);

      // The pinned cursor is what makes this recoverable: the server re-sends
      // the same page from cursor-0, and this time it lands whole.
      store.failUpsertFor.clear();
      api.deltaPages.add(page());
      await repo.refreshDay(today);
      expect(store.entries.keys, containsAll(['p1', 'p2']));
      expect(store.cursor, 'cursor-1');
    });

    test('a create whose queued op fails leaves no row behind', () async {
      // Row and op commit together: a pending row with no op would show the
      // entry yet never sync it, and nothing would ever clear its flag.
      api.offline = true;
      store.failEnqueue = true;

      await expectLater(
        repo.createEntry(
          food: makeTestFood(backendId: 7),
          mealType: 'lunch',
          quantityG: 200,
          consumedAt: DateTime(today.year, today.month, today.day, 13),
        ),
        throwsStateError,
      );

      expect(store.entries, isEmpty);
      expect(store.outbox, isEmpty);
    });

    test('an edit whose queued op fails leaves the row as it was', () async {
      await seedToday();
      api.offline = true;
      store.entries['e'] = makeStoredEntry(uuid: 'e', serverId: 9);
      final entry = (await repo.readCachedDay(today))!.meals['breakfast']!;
      store.failEnqueue = true;

      await expectLater(
        repo.updateEntry(entry.single, quantityG: 80),
        throwsStateError,
      );

      expect(store.entries['e']!.quantityG, 100);
      expect(store.entries['e']!.pending, isFalse);
      expect(store.outbox, isEmpty);
    });

    test('a delete whose queued op fails keeps the entry alive', () async {
      await seedToday();
      api.offline = true;
      store.entries['d'] = makeStoredEntry(uuid: 'd', serverId: 4);
      final entry = (await repo.readCachedDay(today))!.meals['breakfast']!;
      store.failEnqueue = true;

      await expectLater(repo.deleteEntry(entry.single), throwsStateError);

      expect(store.entries['d']!.deleted, isFalse);
      expect(store.entries['d']!.pending, isFalse);
    });

    test('the in-memory fake makes outside calls wait for an open '
        'transaction, so its rollback never erases them', () async {
      final gate = Completer<void>();
      final txn = store.inTransaction((inner) async {
        await inner.writeSyncCursor('inside');
        await gate.future;
        throw StateError('roll back');
      });
      // Issued while the transaction is open: like sqflite, it must wait.
      final outside = store.writeSyncCursor('outside');
      await Future<void>.delayed(Duration.zero);
      expect(store.cursor, 'inside');

      gate.complete();
      await expectLater(txn, throwsStateError);
      await outside;
      expect(store.cursor, 'outside');
    });

    test('the in-memory fake fails where the real store would deadlock '
        '(KAN-120)', () async {
      // Guards the guard: a repository change that touches the outer store
      // inside a transaction must fail here rather than hang on device.
      await expectLater(
        store.inTransaction((_) => store.readSyncCursor()),
        throwsStateError,
      );
      await expectLater(
        store.inTransaction((_) => store.inTransaction((_) async {})),
        throwsStateError,
      );
      // The handed store works, and nested transactions on it join.
      final value = await store.inTransaction(
        (txn) => txn.inTransaction((inner) async {
          await inner.writeSyncCursor('joined');
          return inner.readSyncCursor();
        }),
      );
      expect(value, 'joined');
      // Calls outside any transaction are unaffected.
      expect(await store.readSyncCursor(), 'joined');
    });

    test('a first-day seed that fails mid-merge leaves the day unseeded '
        '(KAN-120)', () async {
      store.cursor = 'cursor-0';
      final dateKey = NutritionApiService.formatDate(today);
      Map<String, dynamic> entryJson(String uuid, int id) => {
        'id': id,
        'client_uuid': uuid,
        'meal_type': 'lunch',
        'consumed_at': '${dateKey}T12:00:00Z',
        'quantity_g': 100,
        'kcal': 150,
        'food_item': {'id': 7, 'name': 'Seed Food', 'kcal_100g': 150},
      };
      api.dayPayload = {
        'date': dateKey,
        'totals': {'kcal': 300, 'protein_g': 0, 'carbs_g': 0, 'fat_g': 0},
        'meals': {
          'breakfast': [],
          'lunch': [entryJson('seed-1', 1), entryJson('seed-2', 2)],
          'dinner': [],
          'snacks': [],
        },
      };
      // The second entry fails after the first already merged.
      store.failUpsertFor.add('seed-2');

      await expectLater(repo.refreshDay(today), throwsStateError);

      expect(await store.isDaySeeded(dateKey), isFalse);
      expect(store.entries, isEmpty);
    });

    test('keeps a pending local change over an older server delta', () async {
      await seedToday();
      final uuid = 'contested';
      final localTime = DateTime.now().toUtc();
      store.entries[uuid] = makeStoredEntry(
        uuid: uuid,
        serverId: 600,
        quantityG: 250,
        updatedAt: localTime,
        pending: true,
      );
      api.deltaPages.add(
        SyncPage(
          entries: [
            SyncEntry(
              entry: _serverEntry(
                uuid: uuid,
                quantityG: 999,
                updatedAt: localTime.subtract(const Duration(minutes: 30)),
              ),
              deleted: false,
            ),
          ],
          nextCursor: 'cursor-1',
          hasMore: false,
        ),
      );

      await repo.refreshDay(today);

      expect(store.entries[uuid]!.quantityG, 250); // local pending change wins
    });

    test('adopts a newer server delta over a pending local change', () async {
      await seedToday();
      final uuid = 'contested-2';
      final localTime = DateTime.now().toUtc().subtract(
        const Duration(hours: 1),
      );
      store.entries[uuid] = makeStoredEntry(
        uuid: uuid,
        serverId: 601,
        quantityG: 250,
        updatedAt: localTime,
        pending: true,
      );
      api.deltaPages.add(
        SyncPage(
          entries: [
            SyncEntry(
              entry: _serverEntry(
                uuid: uuid,
                quantityG: 999,
                updatedAt: localTime.add(const Duration(minutes: 30)),
              ),
              deleted: false,
            ),
          ],
          nextCursor: 'cursor-1',
          hasMore: false,
        ),
      );

      await repo.refreshDay(today);

      expect(store.entries[uuid]!.quantityG, 999); // newer edit elsewhere wins
    });
  });

  group('refresh paths', () {
    test('first open bootstraps the cursor before the full fetch', () async {
      await repo.refreshDay(today);

      expect(api.syncCalls, greaterThanOrEqualTo(1));
      expect(store.cursor, 'cursor-0');
      expect(api.dayFetches, 1);
      expect(
        store.dayPayloads.containsKey(NutritionApiService.formatDate(today)),
        isTrue,
      );
    });

    test('server-rejected ops are dropped, not retried forever', () async {
      await seedToday();
      final uuid = 'rejected';
      store.entries[uuid] = makeStoredEntry(
        uuid: uuid,
        serverId: 700,
        pending: true,
      );
      // No matching server entry → the fake responds 404 to the update.
      await store.enqueueOp(
        kind: 'update',
        entryUuid: uuid,
        payload: {'quantity_g': 50},
        queuedAt: DateTime.now().toUtc(),
      );

      await repo.refreshDay(today);

      expect(store.outbox, isEmpty); // dropped after the 404
      expect(store.entries[uuid]!.pending, isFalse);
    });

    test('clear wipes entries, outbox and cursor', () async {
      await seedToday();
      store.entries['x'] = makeStoredEntry(uuid: 'x');
      await store.enqueueOp(
        kind: 'update',
        entryUuid: 'x',
        payload: const {},
        queuedAt: DateTime.now().toUtc(),
      );

      await repo.clear();

      expect(store.entries, isEmpty);
      expect(store.outbox, isEmpty);
      expect(store.cursor, isNull);
      expect(store.dayPayloads, isEmpty);
    });
  });

  group('transient server errors keep the queue (KAN-148)', () {
    late List<String> logged;

    setUp(() {
      logged = [];
      appErrorLogger = (context, error, stackTrace) => logged.add(context);
    });
    tearDown(() => appErrorLogger = null);

    Future<NutritionEntry> logLunch({int backendId = 7}) => repo.createEntry(
      food: makeTestFood(backendId: backendId),
      mealType: 'lunch',
      quantityG: 200,
      consumedAt: DateTime(today.year, today.month, today.day, 13),
    );

    for (final status in [500, 502, 503, 504, 408, 429, 403]) {
      test('a create that gets $status stays queued, then replays', () async {
        await seedToday();
        api.failures['create'] = ApiException(
          'Server said $status.',
          statusCode: status,
        );
        final entry = await logLunch();
        final uuid = entry.uuid!;

        logged.clear();
        await repo.pushOutbox();
        expect(logged, ['Outbox replay deferred']);
        // The refresh still converges; the kept op just rides along.
        await repo.refreshDay(today);

        expect(store.outbox.single.kind, 'create');
        expect(store.outbox.single.entryUuid, uuid);
        expect(store.entries[uuid]!.pending, isTrue);
        expect(store.entries[uuid]!.serverId, isNull);
        expect(api.createUuids, isEmpty);

        // Server recovers: the next replay lands the kept create.
        api.failures.remove('create');
        await repo.pushOutbox();

        expect(store.outbox, isEmpty);
        expect(api.createUuids, [uuid]);
        expect(store.entries[uuid]!.pending, isFalse);
        expect(store.entries[uuid]!.serverId, isNotNull);
        expect(store.entries[uuid]!.serverId, isNot(0));
      });
    }

    test('an update that gets 429 stays queued too', () async {
      await seedToday();
      final entry = await logLunch(); // synced online
      final uuid = entry.uuid!;
      api.failures['update'] = ApiException(
        'Too many requests.',
        statusCode: 429,
      );

      await repo.updateEntry(entry, quantityG: 250);
      await repo.refreshDay(today);

      expect(store.outbox.single.kind, 'update');
      expect(store.entries[uuid]!.pending, isTrue);
      expect(store.entries[uuid]!.quantityG, 250);
      expect(api.serverEntries[uuid]!.quantityG, 200);

      api.failures.remove('update');
      await repo.pushOutbox();

      expect(store.outbox, isEmpty);
      expect(store.entries[uuid]!.pending, isFalse);
      expect(api.serverEntries[uuid]!.quantityG, 250);
    });

    test('a blocked op holds back every op behind it, in order', () async {
      await seedToday();
      final synced = await logLunch();
      api.failures['create'] = ApiException(
        'Service unavailable.',
        statusCode: 503,
      );
      final blocked = await logLunch(backendId: 8);
      await repo.updateEntry(synced, quantityG: 250);

      await repo.pushOutbox();

      expect(store.outbox.map((op) => (op.kind, op.entryUuid)), [
        ('create', blocked.uuid),
        ('update', synced.uuid),
      ]);
      expect(api.updateCalls, 0); // never skipped past the blocked create
      expect(store.entries[blocked.uuid]!.pending, isTrue);
      expect(store.entries[synced.uuid]!.pending, isTrue);

      api.failures.remove('create');
      await repo.pushOutbox();

      expect(store.outbox, isEmpty);
      expect(api.createUuids, [synced.uuid, blocked.uuid]);
      expect(api.updateCalls, 1);
      expect(api.serverEntries[synced.uuid]!.quantityG, 250);
    });

    test('a status-less, non-network error keeps the op', () async {
      await seedToday();
      // E.g. the response failed to parse after the server took the write.
      api.failures['create'] = ApiException('Unable to log food.');
      final entry = await logLunch();

      logged.clear();
      await repo.pushOutbox();

      expect(logged, ['Outbox replay deferred']);
      expect(store.outbox.single.entryUuid, entry.uuid);
      expect(store.entries[entry.uuid]!.pending, isTrue);
    });

    test('401 still rethrows from pushOutbox and keeps the op', () async {
      api.failures['create'] = ApiException(
        'Session expired.',
        statusCode: 401,
      );
      final entry = await logLunch(); // the optimistic write swallows it

      await expectLater(
        repo.pushOutbox(),
        throwsA(
          isA<ApiException>().having(
            (e) => e.isUnauthorized,
            'isUnauthorized',
            isTrue,
          ),
        ),
      );
      expect(store.outbox.single.entryUuid, entry.uuid);
      expect(store.entries[entry.uuid]!.pending, isTrue);
      expect(logged, isEmpty);
    });

    for (final status in [400, 409, 422]) {
      test('a definitive $status is still dropped', () async {
        await seedToday();
        final entry = await logLunch();
        api.failures['update'] = ApiException('Rejected.', statusCode: status);

        await repo.updateEntry(entry, quantityG: 250);

        expect(store.outbox, isEmpty);
        expect(store.entries[entry.uuid]!.pending, isFalse);
        expect(logged, isEmpty);
      });
    }
  });

  group('a definitively rejected create is purged (KAN-148)', () {
    late List<String> logged;

    setUp(() {
      logged = [];
      appErrorLogger = (context, error, stackTrace) => logged.add(context);
    });
    tearDown(() => appErrorLogger = null);

    Future<NutritionEntry> logLunch({int backendId = 7}) => repo.createEntry(
      food: makeTestFood(backendId: backendId),
      mealType: 'lunch',
      quantityG: 200,
      consumedAt: DateTime(today.year, today.month, today.day, 13),
    );

    void rejectCreates() =>
        api.failures['create'] = ApiException('Rejected.', statusCode: 400);

    test('the row, its ops and the meal in the day are gone', () async {
      await seedToday();
      api.offline = true;
      final entry = await logLunch();
      final uuid = entry.uuid!;

      api.offline = false;
      rejectCreates();
      await repo.pushOutbox();

      expect(store.entries.containsKey(uuid), isFalse);
      expect(store.outbox.where((op) => op.entryUuid == uuid), isEmpty);
      final day = await repo.readCachedDay(today);
      expect(day!.meals.values.expand((meals) => meals), isEmpty);
      expect(api.createUuids, isEmpty);
      expect(logged, ['Outbox create rejected']);
    });

    test('an edit queued behind the rejected create is never sent', () async {
      await seedToday();
      api.offline = true;
      final entry = await logLunch();
      final uuid = entry.uuid!;
      final day = await repo.readCachedDay(today);
      await repo.updateEntry(day!.meals['lunch']!.single, quantityG: 250);
      expect(store.outbox.map((op) => op.kind), ['create', 'update']);

      api.offline = false;
      rejectCreates();
      await repo.pushOutbox();

      expect(store.outbox, isEmpty);
      expect(store.entries.containsKey(uuid), isFalse);
      expect(api.updateCalls, 0);
      expect(logged, ['Outbox create rejected']);
    });

    test(
      'ops for other entries are untouched and replay in the same pass',
      () async {
        await seedToday();
        final before = await logLunch(); // synced online
        final after = await logLunch(backendId: 8); // synced online
        api.offline = true;
        await repo.updateEntry(before, quantityG: 250);
        final rejected = await logLunch(backendId: 9);
        final day = await repo.readCachedDay(today);
        final rejectedEntry = day!.meals['lunch']!.firstWhere(
          (e) => e.uuid == rejected.uuid,
        );
        await repo.updateEntry(rejectedEntry, quantityG: 50);
        await repo.updateEntry(after, quantityG: 300);
        expect(store.outbox.map((op) => (op.kind, op.entryUuid)), [
          ('update', before.uuid),
          ('create', rejected.uuid),
          ('update', rejected.uuid),
          ('update', after.uuid),
        ]);

        api.offline = false;
        rejectCreates();
        await repo.pushOutbox();

        expect(store.outbox, isEmpty);
        expect(store.entries.containsKey(rejected.uuid), isFalse);
        expect(api.updateCalls, 2); // the rejected entry's edit was skipped
        expect(api.serverEntries[before.uuid]!.quantityG, 250);
        expect(api.serverEntries[after.uuid]!.quantityG, 300);
        expect(store.entries[before.uuid]!.pending, isFalse);
        expect(store.entries[after.uuid]!.pending, isFalse);
        expect(store.entries[after.uuid]!.quantityG, 300);
      },
    );

    test('a rejected undo re-create (KAN-39) purges the row too', () async {
      // The row carries a server id, but the server holds a tombstone for
      // the uuid and refused to resurrect it: purging matches that truth.
      await seedToday();
      final uuid = 'restored-1';
      store.entries[uuid] = makeStoredEntry(uuid: uuid, serverId: 502);
      api.serverEntries[uuid] = _serverEntry(uuid: uuid, id: 502);
      final entry = NutritionEntry(
        id: 502,
        uuid: uuid,
        mealType: 'breakfast',
        consumedAt: store.entries[uuid]!.consumedAt,
        quantityG: 100,
        kcal: 150,
        foodItem: makeTestFood(backendId: 7),
      );
      api.offline = true;
      await repo.deleteEntry(entry);
      await repo.restoreEntry(entry);
      expect(store.entries[uuid]!.serverId, 502);
      expect(store.outbox.map((op) => op.kind), ['delete', 'create']);

      api.offline = false;
      rejectCreates();
      await repo.refreshDay(today);

      expect(api.deleteCalls, 1);
      expect(api.serverEntries[uuid], isNull); // tombstone stands
      expect(store.entries.containsKey(uuid), isFalse);
      expect(store.outbox, isEmpty);
      final day = await repo.readCachedDay(today);
      expect(day!.meals['breakfast'], isEmpty);
      expect(logged, ['Outbox create rejected']);
    });

    test('a rejected update still keeps the row, no longer pending', () async {
      await seedToday();
      final uuid = 'rejected-edit';
      store.entries[uuid] = makeStoredEntry(
        uuid: uuid,
        serverId: 700,
        pending: true,
      );
      // No matching server entry → the fake responds 404 to the update.
      await store.enqueueOp(
        kind: 'update',
        entryUuid: uuid,
        payload: {'quantity_g': 50},
        queuedAt: DateTime.now().toUtc(),
      );

      await repo.pushOutbox();

      expect(store.outbox, isEmpty);
      expect(store.entries[uuid], isNotNull);
      expect(store.entries[uuid]!.pending, isFalse);
      expect(logged, isEmpty);
    });

    test('a rejected delete still keeps the tombstoned row', () async {
      await seedToday();
      final synced = await logLunch(); // synced online
      api.failures['delete'] = ApiException('Rejected.', statusCode: 400);

      await repo.deleteEntry(synced);

      expect(store.outbox, isEmpty);
      expect(store.entries[synced.uuid]!.deleted, isTrue);
      expect(store.entries[synced.uuid]!.pending, isFalse);
      expect(logged, isEmpty);
    });

    test(
      'deleting the entry a rejected create returned leaves nothing',
      () async {
        // The today page's copy undo deletes every entry the copy returned,
        // including one whose create was rejected (and purged) in createEntry's
        // own push: it must not leave an orphan tombstone or a doomed delete.
        await seedToday();
        rejectCreates();
        final returned = await logLunch();
        expect(returned.id, 0);
        final uuid = returned.uuid!;

        expect(await repo.deleteEntry(returned), isTrue);

        expect(store.entries.containsKey(uuid), isFalse);
        expect(store.outbox, isEmpty);
        expect(api.deleteCalls, 0);
        expect(await repo.pendingSyncCount(), 0);
      },
    );

    test('an entry with a server id but no row is still deleted', () async {
      // Only a server-less entry counts as already gone: one the server holds
      // is tombstoned and its delete replayed even with no local row (KAN-28).
      await seedToday();
      final uuid = 'server-only';
      api.serverEntries[uuid] = _serverEntry(uuid: uuid, id: 502);
      final entry = NutritionEntry(
        id: 502,
        uuid: uuid,
        mealType: 'lunch',
        consumedAt: DateTime(today.year, today.month, today.day, 13).toUtc(),
        quantityG: 100,
        kcal: 150,
        foodItem: makeTestFood(backendId: 7),
      );
      expect(store.entries.containsKey(uuid), isFalse);

      api.offline = true;
      expect(await repo.deleteEntry(entry), isTrue);
      expect(store.entries[uuid]!.deleted, isTrue);
      expect(store.outbox.map((op) => (op.kind, op.entryUuid)), [
        ('delete', uuid),
      ]);

      api.offline = false;
      await repo.pushOutbox();

      expect(api.deleteCalls, 1);
      expect(api.serverEntries[uuid], isNull); // tombstoned server-side
      expect(store.outbox, isEmpty);
    });

    test('pendingSyncCount drops to 0 once the create is purged', () async {
      await seedToday();
      api.offline = true;
      await logLunch();
      expect(await repo.pendingSyncCount(), 1);

      api.offline = false;
      rejectCreates();
      await repo.pushOutbox();

      expect(await repo.pendingSyncCount(), 0);
    });

    test('device-computed grams are stored at the server precision', () async {
      // 115.3 g typed in raw mode → 86.475 g cooked-equivalent: the row, the
      // queued op and the server must all hold the same 2-decimal value.
      api.offline = true;
      final entry = await repo.createEntry(
        food: makeTestFood(backendId: 7),
        mealType: 'lunch',
        quantityG: 115.3 * 0.75,
        consumedAt: DateTime(today.year, today.month, today.day, 13),
      );
      final stored = store.entries[entry.uuid]!.quantityG;
      expect(stored, closeTo(86.475, 0.006));
      expect(stored, double.parse(stored.toStringAsFixed(2)));
      expect(store.outbox.single.payload['quantity_g'], stored);

      await repo.updateEntry(entry, quantityG: 3 * 33.333);
      final edited = store.entries[entry.uuid]!.quantityG;
      expect(edited, double.parse(edited.toStringAsFixed(2)));
      expect(store.outbox.last.payload['quantity_g'], edited);

      api.offline = false;
      await repo.pushOutbox();
      expect(api.serverEntries[entry.uuid]!.quantityG, edited);
      expect(store.entries[entry.uuid]!.quantityG, edited);
    });

    test(
      'an undo of a legacy over-precise entry restores it rounded',
      () async {
        // A row logged before rounding existed (KAN-39 undo of its delete):
        // the restored row and its queued re-create carry the server precision.
        api.offline = true;
        final legacy = NutritionEntry(
          id: 0,
          uuid: 'legacy-1',
          mealType: 'lunch',
          consumedAt: DateTime(today.year, today.month, today.day, 13).toUtc(),
          quantityG: 86.4751,
          kcal: 129.71,
          foodItem: makeTestFood(backendId: 7),
        );

        await repo.restoreEntry(legacy);

        final stored = store.entries['legacy-1']!;
        expect(stored.quantityG, 86.48);
        expect(stored.kcal, closeTo(86.48 * 150 / 100, 1e-9));
        expect(store.outbox.single.kind, 'create');
        expect(store.outbox.single.payload['quantity_g'], 86.48);
      },
    );

    // Online, the create replays inside createEntry's own push. 404 pins the
    // groomed rule (AC4): every 4xx but 401/403/408/429 is definitive.
    for (final status in [400, 404]) {
      test('an online create rejected with $status leaves no row', () async {
        await seedToday();
        api.failures['create'] = ApiException('Nope.', statusCode: status);

        await logLunch();

        expect(store.entries, isEmpty);
        expect(store.outbox, isEmpty);
        final day = await repo.readCachedDay(today);
        expect(day!.meals.values.expand((meals) => meals), isEmpty);
        expect(logged, ['Outbox create rejected']);
      });
    }
  });

  // Each test pins behavior a surviving mutant showed no test asserted
  // (KAN-130 mutation run on nutrition_repository.dart).
  group('mutation-found gaps (KAN-130)', () {
    test(
      'a stored cursor is reused; an empty one is re-bootstrapped',
      () async {
        await seedToday();
        store.cursor = 'cursor-7';
        await repo.refreshDay(today);
        expect(api.syncSinces, isNot(contains(null)));
        expect(api.syncSinces.first, 'cursor-7');

        api.syncSinces.clear();
        store.cursor = '';
        await repo.refreshDay(today);
        expect(api.syncSinces.first, isNull);
        expect(store.cursor, 'cursor-0');
      },
    );

    test('first open also pulls deltas past the bootstrap cursor', () async {
      // An entry created between the cursor bootstrap and the full-day fetch
      // only arrives through the delta pull that follows the seed.
      api.deltaPages.add(
        SyncPage(
          entries: [
            SyncEntry(entry: _serverEntry(uuid: 'late'), deleted: false),
          ],
          nextCursor: 'cursor-1',
          hasMore: false,
        ),
      );

      await repo.refreshDay(today);

      expect(store.entries.containsKey('late'), isTrue);
      expect(store.cursor, 'cursor-1');
    });

    test('a queued edit carries only the fields that changed', () async {
      await seedToday();
      api.offline = true;
      store.entries['e'] = makeStoredEntry(uuid: 'e', serverId: 9);
      final entry = (await repo.readCachedDay(today))!.meals['breakfast']!;

      await repo.updateEntry(entry.single, quantityG: 80);
      await repo.updateEntry(entry.single, mealType: 'dinner');

      expect(store.outbox.map((op) => op.payload).toList(), [
        {'quantity_g': 80.0},
        {'meal_type': 'dinner'},
      ]);
    });

    test('deleting a synced entry with a queued edit tombstones it', () async {
      await seedToday();
      api.offline = true;
      store.entries['s'] = makeStoredEntry(uuid: 's', serverId: 5);
      final entry = (await repo.readCachedDay(today))!.meals['breakfast']!;
      await repo.updateEntry(entry.single, quantityG: 50);

      await repo.deleteEntry(entry.single);

      // The server knows this entry, so it needs a queued delete. Purging it
      // locally would leave it alive on every other device.
      expect(store.entries['s']!.deleted, isTrue);
      expect(store.outbox.map((op) => op.kind), contains('delete'));
    });

    test('stops paging when the cursor does not advance', () async {
      await seedToday();
      api.deltaPages.add(
        const SyncPage(entries: [], nextCursor: 'cursor-0', hasMore: true),
      );

      await repo.refreshDay(today);

      expect(api.syncCalls, 1);
    });

    test('a newer remote delete cancels the stale queued edit', () async {
      await seedToday();
      final localTime = DateTime.now().toUtc().subtract(
        const Duration(hours: 1),
      );
      store.entries['d'] = makeStoredEntry(
        uuid: 'd',
        serverId: 8,
        updatedAt: localTime,
        pending: true,
      );
      await store.enqueueOp(
        kind: 'update',
        entryUuid: 'd',
        payload: {'quantity_g': 10},
        queuedAt: localTime,
      );
      api.updatesUnreachable = true; // the edit is still queued at pull time
      api.deltaPages.add(
        SyncPage(
          entries: [
            SyncEntry(
              entry: _serverEntry(
                uuid: 'd',
                updatedAt: localTime.add(const Duration(minutes: 30)),
              ),
              deleted: true,
            ),
          ],
          nextCursor: 'cursor-1',
          hasMore: false,
        ),
      );

      await repo.refreshDay(today);

      expect(store.entries.containsKey('d'), isFalse);
      expect(store.outbox, isEmpty);
    });

    test('groups by the local calendar day for any date', () async {
      // Month != day, so swapped DateTime arguments would pick another day;
      // neighbours on both sides catch a range that starts or ends wrong.
      store.entries['prev'] = makeStoredEntry(
        uuid: 'prev',
        consumedAt: DateTime(2026, 3, 13, 9),
      );
      store.entries['m'] = makeStoredEntry(
        uuid: 'm',
        consumedAt: DateTime(2026, 3, 14, 9),
      );
      store.entries['next'] = makeStoredEntry(
        uuid: 'next',
        consumedAt: DateTime(2026, 3, 15, 9),
      );

      final log = await repo.readCachedDay(DateTime(2026, 3, 14));

      expect(log!.meals['breakfast']!.map((e) => e.uuid), ['m']);
    });

    test('locally composed totals sum every entry by quantity', () async {
      await seedToday();
      store.entries['a'] = makeStoredEntry(uuid: 'a', quantityG: 50, kcal: 75);
      // 50 g and 300 g: factors 0.5 and 3, so dividing instead of
      // multiplying gives different totals (50/200 would coincide).
      store.entries['b'] = makeStoredEntry(
        uuid: 'b',
        quantityG: 300,
        kcal: 450,
      );

      final totals = (await repo.refreshDay(today)).totals;

      // makeTestFood: 10 g protein, 20 g carbs, 5 g fat per 100 g.
      expect(totals.kcal, 525);
      expect(totals.proteinG, closeTo(35, 1e-9));
      expect(totals.carbsG, closeTo(70, 1e-9));
      expect(totals.fatG, closeTo(17.5, 1e-9));
    });

    test('server ids survive conversion; 0 means "no server id"', () async {
      await seedToday();
      api.offline = true;
      // Not in the local store yet, so the edit converts it from scratch.
      final known = NutritionEntry(
        id: 7,
        uuid: 'not-stored',
        mealType: 'lunch',
        consumedAt: DateTime.now().toUtc(),
        quantityG: 100,
        kcal: 150,
        foodItem: makeTestFood(),
      );
      await repo.updateEntry(known, quantityG: 120);
      expect(store.entries['not-stored']!.serverId, 7);

      api.offline = false;
      api.deltaPages.add(
        SyncPage(
          entries: [
            SyncEntry(
              entry: _serverEntry(uuid: 'from-server', id: 42),
              deleted: false,
            ),
            SyncEntry(
              entry: _serverEntry(uuid: 'no-id', id: 0),
              deleted: false,
            ),
          ],
          nextCursor: 'cursor-1',
          hasMore: false,
        ),
      );
      await repo.refreshDay(today);
      expect(store.entries['from-server']!.serverId, 42);
      expect(store.entries['no-id']!.serverId, isNull);
    });
  });
}
