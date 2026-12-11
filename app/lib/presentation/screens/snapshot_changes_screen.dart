import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/router.dart';
import '../../domain/models/counter_registry.dart';
import '../../domain/repositories/snapshot_repository.dart';
import '../../domain/snapshot_changes.dart';
import '../../l10n/app_localizations.dart';
import '../providers/providers.dart';

/// What changed between two snapshots.
///
/// The rest of the app answers "where do I stand". This screen answers "what
/// did that afternoon produce", or that week, or that season — the same
/// history, read between two points rather than at one. Either end can be
/// moved to any other snapshot from the header.
class SnapshotChangesScreen extends ConsumerWidget {
  const SnapshotChangesScreen({
    required this.snapshotId,
    this.fromId,
    super.key,
  });

  /// The end of the interval.
  final String snapshotId;

  /// The start of the interval, or null for the snapshot just before the end.
  final String? fromId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final comparison = ref.watch(
      snapshotChangesProvider((to: snapshotId, from: fromId)),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.snapshotChangesTitle),
        // Moving an end replaces the route rather than stacking on it, so
        // back always returns to the list the reading was opened from.
        leading: BackButton(onPressed: () => context.go(Routes.snapshots)),
      ),
      body: switch (comparison) {
        // The earliest snapshot has nothing before it. Said plainly rather
        // than shown as an empty list, which would read as a bug.
        null => _Message(text: l10n.snapshotChangesNoPrevious),
        final c => _Changes(comparison: c),
      },
    );
  }
}

class _Changes extends ConsumerWidget {
  const _Changes({required this.comparison});

  final SnapshotComparison comparison;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final registry = ref.watch(counterRegistryProvider).asData?.value;
    final language = Localizations.localeOf(context).languageCode;
    final changes = comparison.changes;

    final rows = <Widget>[_Header(comparison: comparison)];
    // The header stays when nothing moved: the ends are still worth moving.
    if (changes.isEmpty) {
      rows.add(_Message(text: l10n.snapshotChangesNone));
    }
    for (final section in changes.sections) {
      rows.add(
        _CategoryHeading(
          categoryKey: section.categoryKey,
          registry: registry,
          language: language,
        ),
      );
      for (final change in section.changes) {
        rows.add(
          _ChangeTile(
            change: change,
            label:
                registry
                    ?.forExportHeader(change.exportHeader)
                    ?.label(language) ??
                change.exportHeader,
          ),
        );
      }
    }

    return ListView(padding: const EdgeInsets.only(bottom: 24), children: rows);
  }
}

/// The interval itself: both moments, how long it lasted, how much moved.
///
/// Each moment is a button that moves that end to another snapshot.
class _Header extends StatelessWidget {
  const _Header({required this.comparison});

  final SnapshotComparison comparison;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toString();
    final format = DateFormat(l10n.snapshotDateFormat, locale);
    final changes = comparison.changes;
    final earlier = comparison.earlier;
    final later = comparison.later;

    Future<void> moveStart() async {
      final picked = await _pickSnapshot(
        context,
        title: l10n.snapshotChangesPickStart,
        choices: comparison.startChoices,
        current: earlier.id,
      );
      if (picked == null || !context.mounted) return;
      context.go(Routes.snapshotChanges(later.id, from: picked));
    }

    Future<void> moveEnd() async {
      final picked = await _pickSnapshot(
        context,
        title: l10n.snapshotChangesPickEnd,
        choices: comparison.endChoices,
        current: later.id,
      );
      if (picked == null || !context.mounted) return;
      context.go(Routes.snapshotChanges(picked, from: earlier.id));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // A Wrap rather than a Row: two full dates do not always fit side by
          // side on a phone, and the second one moving below the first reads
          // just as well.
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton(
                key: const ValueKey('snapshotChangesStart'),
                onPressed: moveStart,
                child: Text(
                  format.format(changes.from),
                  semanticsLabel: l10n.snapshotChangesStartLabel(
                    format.format(changes.from),
                  ),
                ),
              ),
              ExcludeSemantics(
                child: Text('→', style: theme.textTheme.titleMedium),
              ),
              OutlinedButton(
                key: const ValueKey('snapshotChangesEnd'),
                onPressed: moveEnd,
                child: Text(
                  format.format(changes.to),
                  semanticsLabel: l10n.snapshotChangesEndLabel(
                    format.format(changes.to),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            // Two facts about the interval, and neither is a claim about what
            // happened during it: the app knows when the agent recorded, not
            // when they played.
            '${l10n.snapshotChangesSpan(changes.span.inDays)}'
            ' · '
            '${l10n.snapshotChangesCount(changes.changedCount)}',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryHeading extends StatelessWidget {
  const _CategoryHeading({
    required this.categoryKey,
    required this.registry,
    required this.language,
  });

  final String categoryKey;
  final CounterRegistry? registry;
  final String language;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
      child: Text(
        registry?.categories[categoryKey]?.label(language) ??
            l10n.fallbackCategory,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

class _ChangeTile extends StatelessWidget {
  const _ChangeTile({required this.change, required this.label});

  final CounterChange change;
  final String label;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final numbers = NumberFormat.decimalPattern(locale);

    final delta = change.delta;
    final formatted = numbers.format(delta.abs());

    return ListTile(
      title: Text(label),
      subtitle: Text(
        l10n.snapshotChangesValues(
          numbers.format(change.from),
          numbers.format(change.to),
        ),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.outline,
        ),
      ),
      // The sign is a character, never a colour on its own (§3.9): a counter
      // that went down on a recursion reads as "−15" whatever the theme does.
      trailing: Text(
        delta >= 0 ? '+$formatted' : '−$formatted',
        style: theme.textTheme.titleMedium?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
          color: delta >= 0
              ? theme.colorScheme.primary
              : theme.colorScheme.error,
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.outline,
          ),
        ),
      ),
    );
  }
}

/// Lets the agent pick one of [choices]; returns its id, or null when the
/// sheet is dismissed or the current one is picked again.
Future<String?> _pickSnapshot(
  BuildContext context, {
  required String title,
  required List<StoredSnapshot> choices,
  required String current,
}) {
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toString();
  final format = DateFormat(l10n.snapshotDateFormat, locale);

  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final stored in choices)
                    ListTile(
                      selected: stored.id == current,
                      trailing: stored.id == current
                          ? const Icon(Icons.check)
                          : null,
                      title: Text(format.format(stored.snapshot.recordedAt)),
                      subtitle: Text(
                        l10n.snapshotSubtitle(
                          stored.snapshot.counters.length,
                          stored.snapshot.agentName,
                        ),
                      ),
                      onTap: () => Navigator.of(
                        context,
                      ).pop(stored.id == current ? null : stored.id),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
