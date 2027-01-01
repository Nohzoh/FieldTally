import 'package:fieldtally/domain/badge_projection.dart';
import 'package:fieldtally/domain/models/counter_registry.dart';
import 'package:flutter_test/flutter_test.dart';

CounterRegistry registry() => CounterRegistry.fromJson({
  'schema_version': 1,
  'updated_at': '2027-01-01',
  'categories': [
    {
      'key': 'events',
      'order': 0,
      'label': {'en': 'Events'},
    },
  ],
  'counters': {
    'season': {
      'export_header': 'Season Tokens',
      'category': 'events',
      'order': 3,
      'label': {'en': 'Season Tokens'},
      'tiers': [
        {'name': 'bronze', 'value': 50},
        {'name': 'gold', 'value': 200},
      ],
      'recursed_tiers': [
        {'name': 'recursed_gold', 'value': 400},
      ],
      'ends_at': '2027-04-30T23:59:00Z',
    },
    'plain': {
      'export_header': 'Plain',
      'category': 'events',
      'order': 4,
      'label': {'en': 'Plain'},
    },
  },
});

void main() {
  CounterEnrichment season({required bool hasRecursed}) => registry()
      .forAgent(hasRecursed: hasRecursed)
      .forExportHeader('Season Tokens')!;

  test('an agent who has not recursed stops at gold', () {
    final ladder = season(hasRecursed: false);
    expect(tierReached(ladder, 999)?.name, 'gold');
    expect(tierStretch(ladder, 100)?.target, 200);
  });

  test('an agent who has recursed climbs on to the reserved tier', () {
    final ladder = season(hasRecursed: true);
    expect(tierReached(ladder, 399)?.name, 'gold');
    expect(tierReached(ladder, 400)?.name, 'recursed_gold');
    expect(tierStretch(ladder, 250), (from: 200, target: 400));
  });

  test('nothing else about the registry changes', () {
    final before = registry();
    final after = before.forAgent(hasRecursed: true);
    final ladder = after.forKey('season')!;

    expect(after.schemaVersion, before.schemaVersion);
    expect(after.updatedAt, before.updatedAt);
    expect(after.categories.keys, before.categories.keys);
    expect(after.length, before.length);
    expect(ladder.endsAt, DateTime.utc(2027, 4, 30, 23, 59));
    expect(ladder.order, 3);
    expect(ladder.label('en'), 'Season Tokens');
  });
}
