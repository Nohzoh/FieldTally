import 'package:fieldtally/domain/csv_import.dart';
import 'package:fieldtally/domain/models/stat_snapshot.dart';
import 'package:fieldtally/domain/models/time_span.dart';
import 'package:flutter_test/flutter_test.dart';

StatSnapshot at(
  DateTime date,
  Map<String, int> counters, {
  TimeSpan timeSpan = TimeSpan.unknown,
}) => StatSnapshot(
  timeSpan: timeSpan,
  agentName: '',
  faction: '',
  recordedAt: date,
  counters: counters,
);

void main() {
  const planner = CsvImportPlanner();

  test('an empty file plans nothing', () {
    final plan = planner.plan(const []);

    expect(plan.isEmpty, isTrue);
    expect(plan.isBlocked, isFalse);
    expect(plan.from, isNull);
  });

  test('summarises the span and the counters involved', () {
    final plan = planner.plan([
      at(DateTime(2024, 1, 1), const {'Hacks': 10, 'Links Created': 1}),
      at(DateTime(2026, 6, 1), const {'Hacks': 90}),
    ]);

    expect(plan.snapshots, hasLength(2));
    expect(plan.from, DateTime(2024, 1, 1));
    expect(plan.to, DateTime(2026, 6, 1));
    expect(plan.counterCount, 2);
    expect(plan.isBlocked, isFalse);
  });

  test('finds a bad row in the middle of a long history', () {
    // The whole point of checking every pair: a file carrying years of data
    // can hold a bad row anywhere, and importing it silently would poison the
    // diffs from that date onwards.
    final plan = planner.plan([
      at(DateTime(2024, 1, 1), const {'Hacks': 10}),
      at(DateTime(2024, 6, 1), const {'Hacks': 500}),
      at(DateTime(2025, 1, 1), const {'Hacks': 90}),
      at(DateTime(2025, 6, 1), const {'Hacks': 900}),
    ]);

    expect(plan.hasRegressions, isTrue);
    expect(plan.regressions, hasLength(1));
    expect(plan.regressions.single.at, DateTime(2025, 1, 1));
    expect(plan.regressions.single.regression.drop, 410);
  });

  test('compares the file against what is already stored', () {
    final plan = planner.plan([
      at(DateTime(2026, 6, 1), const {'Hacks': 40}),
    ], existingLatest: at(DateTime(2026, 1, 1), const {'Hacks': 100}));

    expect(plan.isBlocked, isTrue);
  });

  test(
    'a file predating the stored history is a backfill, not a regression',
    () {
      // Importing years of older data is exactly what this feature is for; its
      // values are legitimately lower than today's.
      final plan = planner.plan([
        at(DateTime(2020, 1, 1), const {'Hacks': 5}),
      ], existingLatest: at(DateTime(2026, 1, 1), const {'Hacks': 100}));

      expect(plan.isBlocked, isFalse);
    },
  );

  test('a counter appearing partway through is not a regression', () {
    final plan = planner.plan([
      at(DateTime(2024, 1, 1), const {'Hacks': 10}),
      at(DateTime(2025, 1, 1), const {'Hacks': 20, 'Drone Hacks': 5}),
    ]);

    expect(plan.hasRegressions, isFalse);
  });

  test('several bad rows are all reported', () {
    final plan = planner.plan([
      at(DateTime(2024, 1, 1), const {'Hacks': 100}),
      at(DateTime(2024, 2, 1), const {'Hacks': 40}),
      at(DateTime(2024, 3, 1), const {'Hacks': 200}),
      at(DateTime(2024, 4, 1), const {'Hacks': 80}),
    ]);

    expect(plan.regressions, hasLength(2));
    expect(plan.regressions.map((r) => r.at), [
      DateTime(2024, 2, 1),
      DateTime(2024, 4, 1),
    ]);
  });

  group('the period each row declares (#191)', () {
    // A migration file has none, so this guard slept until an import could
    // read a format that carries one. A FieldTally export does.
    test('a partial period blocks the import on its own', () {
      final plan = planner.plan([
        at(DateTime(2026, 1, 1), const {'Hacks': 10}, timeSpan: TimeSpan.week),
      ]);

      expect(plan.hasRegressions, isFalse);
      expect(plan.partialPeriods, [DateTime(2026, 1, 1)]);
      expect(plan.isBlocked, isTrue);
    });

    test('the first row is checked although nothing precedes it', () {
      // It is compared against no earlier snapshot, so the behavioural guard
      // says nothing about it — which is exactly when this one has to.
      final plan = planner.plan([
        at(DateTime(2024, 1, 1), const {'Hacks': 10}, timeSpan: TimeSpan.month),
        at(DateTime(2025, 1, 1), const {'Hacks': 20}),
      ]);

      expect(plan.partialPeriods, [DateTime(2024, 1, 1)]);
    });

    test('an all-time row passes, and so does one declaring nothing', () {
      final plan = planner.plan([
        at(DateTime(2024, 1, 1), const {
          'Hacks': 10,
        }, timeSpan: TimeSpan.allTime),
        at(DateTime(2025, 1, 1), const {'Hacks': 20}),
      ]);

      expect(plan.partialPeriods, isEmpty);
      expect(plan.isBlocked, isFalse);
    });
  });

  group('snapshots already in the history', () {
    test('are left out and counted', () {
      final plan = planner.plan(
        [
          at(DateTime(2026, 1, 1), const {'Hacks': 10}),
          at(DateTime(2026, 2, 1), const {'Hacks': 20}),
          at(DateTime(2026, 3, 1), const {'Hacks': 30}),
        ],
        alreadyRecordedAt: [DateTime(2026, 1, 1), DateTime(2026, 2, 1)],
      );

      expect(plan.snapshots.map((s) => s.recordedAt), [DateTime(2026, 3, 1)]);
      expect(plan.alreadyRecorded, 2);
      expect(plan.isBlocked, isFalse);
    });

    test('match on the instant, not on how the time is expressed', () {
      final local = DateTime(2026, 1, 1, 12);

      final plan = planner.plan(
        [
          at(local, const {'Hacks': 10}),
        ],
        alreadyRecordedAt: [local.toUtc()],
      );

      expect(plan.isEmpty, isTrue);
      expect(plan.alreadyRecorded, 1);
    });

    test('a file holding only known snapshots plans nothing', () {
      final plan = planner.plan(
        [
          at(DateTime(2026, 1, 1), const {'Hacks': 10}),
        ],
        alreadyRecordedAt: [DateTime(2026, 1, 1)],
      );

      expect(plan.isEmpty, isTrue);
      expect(plan.alreadyRecorded, 1);
      expect(plan.isBlocked, isFalse);
    });

    test('a row repeated within the file is kept once', () {
      final plan = planner.plan([
        at(DateTime(2026, 1, 1), const {'Hacks': 10}),
        at(DateTime(2026, 1, 1), const {'Hacks': 10}),
        at(DateTime(2026, 2, 1), const {'Hacks': 20}),
      ]);

      expect(plan.snapshots, hasLength(2));
      expect(plan.alreadyRecorded, 1);
    });
  });
}
