/// Counter enrichment layer (§3.1.2, §3.1.4).
///
/// **This is not the list of supported counters.** The app tracks every
/// counter it meets in an export, known or not. The registry only adds
/// comfort: a category, a translated label, a display order and, when known,
/// badge thresholds. A counter missing from it stays fully functional, shown
/// under its raw label in the [CounterRegistry.fallbackCategoryKey] category,
/// at the end of the list.
///
/// The source file is `docs/registry/counters.json`, served by GitHub Pages
/// and fetched at startup, with a bundled copy as fallback.
library;

/// A display category, taken as-is from the Ingress Prime stats screen rather
/// than invented.
class CounterCategory {
  const CounterCategory({
    required this.key,
    required this.order,
    required this.labels,
  });

  final String key;
  final int order;

  /// Labels by language code (`en`, `fr`).
  final Map<String, String> labels;

  String label(String languageCode) =>
      labels[languageCode] ?? labels['en'] ?? key;

  factory CounterCategory.fromJson(Map<String, dynamic> json) =>
      CounterCategory(
        key: json['key'] as String,
        order: json['order'] as int,
        labels: Map<String, String>.from(json['label'] as Map),
      );
}

/// A badge threshold (bronze, silver, gold, platinum, onyx) or agent level,
/// used by the projections of §3.6.
class CounterTier {
  const CounterTier({required this.name, required this.value});

  final String name;
  final num value;

  factory CounterTier.fromJson(Map<String, dynamic> json) =>
      CounterTier(name: json['name'] as String, value: json['value'] as num);
}

/// The enrichment entry for one counter.
class CounterEnrichment {
  const CounterEnrichment({
    required this.key,
    required this.exportHeader,
    required this.categoryKey,
    required this.order,
    required this.labels,
    this.periodized = true,
    this.tiers = const [],
    this.recursedTiers = const [],
    this.endsAt,
  });

  /// Technical key (`explorer`), distinct from the export header
  /// (`Unique Portals Visited`). It provides stable identity for labels and is
  /// also what the migration CSV columns are named after (Appendix B).
  final String key;

  /// Exact column name in the TSV export. This is what a snapshot is matched
  /// against.
  final String exportHeader;

  final String categoryKey;
  final int order;
  final Map<String, String> labels;

  /// When this counter's badge stops being earnable, for a ladder that ends
  /// (#99). Null for every permanent badge, which is all of them but the
  /// seasonal ones.
  ///
  /// This is the date the medal can last be claimed — not when the column
  /// disappears from the export, which happens about a year later and matters
  /// to nobody's projection, and not the season's own dates. Only this one
  /// makes a projected date honest or dishonest.
  final DateTime? endsAt;

  /// True once [endsAt] is behind. A ladder that has ended keeps its medal —
  /// earned is earned — but has nothing left to chase.
  bool endedBy(DateTime now) => endsAt != null && !now.isBefore(endsAt!);

  /// False for the three fields Ingress never scopes to the selected period
  /// (§3.1.3). The behavioural guard skips them.
  final bool periodized;

  /// Empty until thresholds are known: no badge projection is computed then,
  /// only the raw history is shown.
  final List<CounterTier> tiers;

  /// Thresholds above [tiers] that only an agent who has recursed can reach.
  ///
  /// Kept apart from [tiers] so that whatever reads a ladder cannot offer one
  /// of these to an agent the game would never show it to. They join the
  /// ladder through [CounterRegistry.forAgent].
  final List<CounterTier> recursedTiers;

  CounterEnrichment _withRecursedTiers() => CounterEnrichment(
    key: key,
    exportHeader: exportHeader,
    categoryKey: categoryKey,
    order: order,
    labels: labels,
    periodized: periodized,
    tiers: [...tiers, ...recursedTiers],
    endsAt: endsAt,
  );

  String label(String languageCode) =>
      labels[languageCode] ?? labels['en'] ?? exportHeader;

  factory CounterEnrichment.fromJson(String key, Map<String, dynamic> json) =>
      CounterEnrichment(
        key: key,
        exportHeader: json['export_header'] as String,
        categoryKey: json['category'] as String,
        order: json['order'] as int,
        labels: Map<String, String>.from(json['label'] as Map),
        periodized: json['periodized'] as bool? ?? true,
        tiers: [
          for (final tier in (json['tiers'] as List? ?? const []))
            CounterTier.fromJson(tier as Map<String, dynamic>),
        ],
        recursedTiers: [
          for (final tier in (json['recursed_tiers'] as List? ?? const []))
            CounterTier.fromJson(tier as Map<String, dynamic>),
        ],
        // Unparseable rather than absent is treated as absent: a malformed
        // date in a file fetched from the network (§3.1.4) must not take the
        // counter down with it.
        endsAt: DateTime.tryParse(json['ends_at'] as String? ?? '')?.toUtc(),
      );
}

/// The loaded registry, ready to answer questions about an export header.
class CounterRegistry {
  CounterRegistry({
    required this.schemaVersion,
    required this.updatedAt,
    required List<CounterCategory> categories,
    required List<CounterEnrichment> counters,
  }) : categories = {for (final c in categories) c.key: c},
       _byExportHeader = {for (final c in counters) c.exportHeader: c},
       _byKey = {for (final c in counters) c.key: c};

  /// Fallback category for any counter not yet enriched.
  static const fallbackCategoryKey = 'other';

  /// The newest `schema_version` this build knows how to read. A registry
  /// declaring a later one was written for a newer app and is not used.
  static const supportedSchemaVersion = 1;

  final int schemaVersion;

  /// A date (`YYYY-MM-DD`) or a UTC timestamp (`YYYY-MM-DDTHH:MM:SSZ`). Both
  /// order correctly as plain strings, which is how two registries are
  /// compared.
  final String updatedAt;

  /// The day part of [updatedAt], for display.
  String get updatedOn => updatedAt.split('T').first;

  /// Whether this build can read the registry.
  bool get isSupported => schemaVersion <= supportedSchemaVersion;
  final Map<String, CounterCategory> categories;

  final Map<String, CounterEnrichment> _byExportHeader;
  final Map<String, CounterEnrichment> _byKey;

  /// Empty registry: every counter is unknown to it. Useful as a last resort
  /// if even the bundled copy is unreadable — the app has to keep working.
  factory CounterRegistry.empty() => CounterRegistry(
    schemaVersion: 0,
    updatedAt: '',
    categories: const [],
    counters: const [],
  );

  factory CounterRegistry.fromJson(Map<String, dynamic> json) {
    final counters = <CounterEnrichment>[];
    final raw = json['counters'] as Map<String, dynamic>? ?? const {};
    for (final entry in raw.entries) {
      counters.add(
        CounterEnrichment.fromJson(
          entry.key,
          entry.value as Map<String, dynamic>,
        ),
      );
    }

    return CounterRegistry(
      schemaVersion: json['schema_version'] as int? ?? 0,
      updatedAt: json['updated_at'] as String? ?? '',
      categories: [
        for (final c in (json['categories'] as List? ?? const []))
          CounterCategory.fromJson(c as Map<String, dynamic>),
      ],
      counters: counters,
    );
  }

  /// Export header of the counter that says whether an agent has recursed.
  static const recursionsHeader = 'Recursions';

  /// The registry as it applies to one agent: once they have recursed, the
  /// tiers reserved for that are part of their ladders.
  CounterRegistry forAgent({required bool hasRecursed}) {
    final counters = _byExportHeader.values;
    if (!hasRecursed || counters.every((c) => c.recursedTiers.isEmpty)) {
      return this;
    }

    return CounterRegistry(
      schemaVersion: schemaVersion,
      updatedAt: updatedAt,
      categories: [...categories.values],
      counters: [
        for (final c in counters)
          c.recursedTiers.isEmpty ? c : c._withRecursedTiers(),
      ],
    );
  }

  int get length => _byExportHeader.length;

  /// Null when the counter is not enriched yet — a normal, expected case
  /// rather than an error.
  CounterEnrichment? forExportHeader(String header) => _byExportHeader[header];

  CounterEnrichment? forKey(String key) => _byKey[key];

  /// Display category for a header, falling back to `other`.
  String categoryKeyFor(String header) =>
      _byExportHeader[header]?.categoryKey ?? fallbackCategoryKey;

  /// The three non periodized fields are marked as such in the registry.
  /// Without an entry, a counter is assumed to be periodized: that is true of
  /// the vast majority, and this default tips the behavioural guard towards
  /// caution (it watches rather than ignores).
  bool isPeriodized(String header) =>
      _byExportHeader[header]?.periodized ?? true;

  /// Orders headers the way the in-game stats screen does: by category, then
  /// by order within it. Unknown counters end up last, sorted alphabetically
  /// so the display stays stable between runs.
  List<String> sortHeaders(Iterable<String> headers) {
    final sorted = headers.toList();
    sorted.sort((a, b) {
      final ea = _byExportHeader[a];
      final eb = _byExportHeader[b];

      if (ea == null && eb == null) return a.compareTo(b);
      if (ea == null) return 1;
      if (eb == null) return -1;

      final ca = categories[ea.categoryKey]?.order ?? 1 << 30;
      final cb = categories[eb.categoryKey]?.order ?? 1 << 30;
      if (ca != cb) return ca.compareTo(cb);
      if (ea.order != eb.order) return ea.order.compareTo(eb.order);
      return a.compareTo(b);
    });
    return sorted;
  }
}
