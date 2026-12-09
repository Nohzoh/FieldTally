import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../domain/models/stat_snapshot.dart';
import '../../domain/models/time_span.dart';
import '../../domain/repositories/snapshot_repository.dart';
import '../db/database.dart';

/// Drift implementation of [SnapshotRepository].
///
/// All knowledge of the SQL schema stops here: above this layer, only
/// [StoredSnapshot] is passed around.
class DriftSnapshotRepository implements SnapshotRepository {
  DriftSnapshotRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final FieldTallyDatabase _db;
  final Uuid _uuid;

  @override
  Future<List<StoredSnapshot>> all() async {
    final rows = await (_db.select(
      _db.snapshots,
    )..orderBy([(s) => OrderingTerm.desc(s.recordedAt)])).get();
    return _hydrate(rows);
  }

  @override
  Future<StoredSnapshot?> latest() async {
    final row =
        await (_db.select(_db.snapshots)
              ..orderBy([(s) => OrderingTerm.desc(s.recordedAt)])
              ..limit(1))
            .getSingleOrNull();
    if (row == null) return null;
    return (await _hydrate([row])).first;
  }

  @override
  Future<List<DateTime>> recordedTimes() async {
    final query = _db.selectOnly(_db.snapshots)
      ..addColumns([_db.snapshots.recordedAt]);
    return [
      for (final row in await query.get()) row.read(_db.snapshots.recordedAt)!,
    ];
  }

  @override
  Future<StoredSnapshot> save(StatSnapshot snapshot) async {
    final importedAt = DateTime.now();
    late final String id;

    // The snapshot and its counters land together or not at all: a snapshot
    // without its values would skew every computation derived from it.
    await _db.transaction(() async {
      id = await _insert(snapshot, importedAt);
    });

    return StoredSnapshot(id: id, importedAt: importedAt, snapshot: snapshot);
  }

  @override
  Future<void> saveAll(List<StatSnapshot> snapshots) async {
    if (snapshots.isEmpty) return;

    final importedAt = DateTime.now();
    await _db.transaction(() async {
      for (final snapshot in snapshots) {
        await _insert(snapshot, importedAt);
      }
    });
  }

  /// Writes one snapshot and its counters. Callers run it in a transaction.
  Future<String> _insert(StatSnapshot snapshot, DateTime importedAt) async {
    final id = _uuid.v4();

    await _db
        .into(_db.snapshots)
        .insert(
          SnapshotsCompanion.insert(
            id: id,
            agentName: snapshot.agentName,
            faction: snapshot.faction,
            timeSpan: snapshot.timeSpan.name,
            recordedAt: snapshot.recordedAt,
            level: Value(snapshot.level),
            importedAt: importedAt,
          ),
        );

    await _db.batch((batch) {
      batch.insertAll(_db.counterValues, [
        for (final entry in snapshot.counters.entries)
          CounterValuesCompanion.insert(
            snapshotId: id,
            exportHeader: entry.key,
            value: entry.value,
          ),
      ]);
    });

    return id;
  }

  @override
  Future<StoredSnapshot> update(String id, StatSnapshot snapshot) async {
    final existing = await (_db.select(
      _db.snapshots,
    )..where((s) => s.id.equals(id))).getSingle();

    // The counters are replaced rather than merged: an edit that removes a
    // value must actually remove it, and a leftover row would resurface in
    // every view that recomputes from the snapshots.
    await _db.transaction(() async {
      await (_db.update(_db.snapshots)..where((s) => s.id.equals(id))).write(
        SnapshotsCompanion(
          agentName: Value(snapshot.agentName),
          faction: Value(snapshot.faction),
          timeSpan: Value(snapshot.timeSpan.name),
          recordedAt: Value(snapshot.recordedAt),
          level: Value(snapshot.level),
        ),
      );

      await (_db.delete(
        _db.counterValues,
      )..where((c) => c.snapshotId.equals(id))).go();

      await _db.batch((batch) {
        batch.insertAll(_db.counterValues, [
          for (final entry in snapshot.counters.entries)
            CounterValuesCompanion.insert(
              snapshotId: id,
              exportHeader: entry.key,
              value: entry.value,
            ),
        ]);
      });
    });

    return StoredSnapshot(
      id: id,
      importedAt: existing.importedAt,
      snapshot: snapshot,
    );
  }

  @override
  Future<void> delete(String id) async {
    await (_db.delete(_db.snapshots)..where((s) => s.id.equals(id))).go();
  }

  @override
  Stream<List<StoredSnapshot>> watchAll() {
    return (_db.select(_db.snapshots)
          ..orderBy([(s) => OrderingTerm.desc(s.recordedAt)]))
        .watch()
        .asyncMap(_hydrate);
  }

  /// Loads the counters of several snapshots in a single query, to avoid one
  /// query per snapshot as the history grows.
  Future<List<StoredSnapshot>> _hydrate(List<Snapshot> rows) async {
    if (rows.isEmpty) return const [];

    final ids = rows.map((r) => r.id).toList();
    final values = await (_db.select(
      _db.counterValues,
    )..where((c) => c.snapshotId.isIn(ids))).get();

    final bySnapshot = <String, Map<String, int>>{};
    for (final value in values) {
      (bySnapshot[value.snapshotId] ??= {})[value.exportHeader] = value.value;
    }

    return [
      for (final row in rows)
        StoredSnapshot(
          id: row.id,
          importedAt: row.importedAt,
          snapshot: StatSnapshot(
            // The enum name was stored verbatim; a value that became unknown
            // after an update falls back to `unknown`, which is the cautious
            // behaviour (§3.1.3).
            timeSpan: TimeSpan.values.firstWhere(
              (t) => t.name == row.timeSpan,
              orElse: () => TimeSpan.unknown,
            ),
            agentName: row.agentName,
            faction: row.faction,
            recordedAt: row.recordedAt,
            level: row.level,
            counters: bySnapshot[row.id] ?? const {},
          ),
        ),
    ];
  }
}
