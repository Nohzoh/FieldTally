import 'package:drift/drift.dart' hide isNull;
import 'package:drift_dev/api/migrations_native.dart';
import 'package:fieldtally/data/db/database.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

/// Upgrades from the schema of every released version.
///
/// The schemas under `drift_schemas/` are the ones each version shipped.
/// After changing the tables and bumping `schemaVersion`, export the new one
/// and regenerate the helpers with `dart run drift_dev make-migrations`.
///
/// A device only ever upgrades to the version of the build installing it, and
/// `FieldTallyDatabase.migration` creates the current tables, so every version
/// is tested against the latest rather than against each later one.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  final latest = GeneratedHelper.versions.last;

  test('the current schema has been exported', () {
    expect(
      latest,
      FieldTallyDatabase(DatabaseConnection(_unused)).schemaVersion,
    );
  });

  group('upgrading to the current schema', () {
    for (final from in GeneratedHelper.versions.where((v) => v != latest)) {
      test('from v$from', () async {
        final schema = await verifier.schemaAt(from);
        final db = FieldTallyDatabase(schema.newConnection());
        await verifier.migrateAndValidate(db, latest);
        await db.close();
      });
    }
  });

  test('upgrading from v6 keeps the history, the goals and the pins', () async {
    final schema = await verifier.schemaAt(6);
    schema.rawDatabase
      ..execute(
        "INSERT INTO snapshots VALUES ('s1', 'AgentDemo', 'Enlightened', "
        "'allTime', 1767225600, NULL, 1767225600)",
      )
      ..execute("INSERT INTO counter_values VALUES ('s1', 'Hacks', 78735)")
      ..execute("INSERT INTO pinned_counters VALUES ('Hacks', 0)")
      ..execute("INSERT INTO goals VALUES ('Hacks', 100000, NULL, 1767225600)")
      ..execute("INSERT INTO app_settings VALUES ('theme_mode', 'dark')");

    final db = FieldTallyDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, latest);

    final snapshot = await db.select(db.snapshots).getSingle();
    expect(snapshot.agentName, 'AgentDemo');
    expect(snapshot.level, isNull);
    expect((await db.select(db.counterValues).getSingle()).value, 78735);
    expect(
      (await db.select(db.pinnedCounters).getSingle()).exportHeader,
      'Hacks',
    );
    expect((await db.select(db.goals).getSingle()).target, 100000);
    expect((await db.select(db.appSettings).getSingle()).value, 'dark');

    await db.close();
  });
}

/// Never opened: only `schemaVersion` is read from the database built on it.
final _unused = LazyDatabase(() => throw StateError('not opened'));
