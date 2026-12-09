import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../../domain/models/counter_registry.dart';

/// Reads the counter enrichment layer (§3.1.4): the copy bundled at build
/// time, and the JSON of any copy, bundled or downloaded.
///
/// Deciding which copy to use belongs to `CounterRegistryService`.
class CounterRegistryLoader {
  const CounterRegistryLoader();

  /// Bundled fallback copy, generated from `docs/registry/counters.json` by
  /// `tool/sync_registry_seed.dart`.
  static const seedAssetPath = 'assets/counters_registry_seed.json';

  /// Reads the bundled registry.
  ///
  /// Never rethrows: an unreadable registry degrades the display (every
  /// counter falls into "Other"), it must not stop the app from starting or
  /// from importing a snapshot.
  Future<CounterRegistry> loadSeed() async {
    try {
      return parse(await rootBundle.loadString(seedAssetPath));
    } catch (_) {
      return CounterRegistry.empty();
    }
  }

  /// Decodes a registry from its raw JSON.
  ///
  /// Kept separate from [loadSeed] so it can be tested without the Flutter
  /// asset bundle, and so the downloaded copy goes through the same code.
  CounterRegistry parse(String rawJson) =>
      CounterRegistry.fromJson(jsonDecode(rawJson) as Map<String, dynamic>);
}
