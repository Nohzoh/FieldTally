import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/router.dart';
import '../../data/parsing/agent_stats_csv_parser.dart';
import '../../data/parsing/parse_exception.dart';
import '../../domain/csv_import.dart';
import '../../l10n/app_localizations.dart';
import '../import_commit.dart';
import '../providers/providers.dart';
import '../widgets/import_feedback.dart';

/// Bulk import of an Agent Stats history (§3.1, Appendix B).
///
/// The on-ramp for the second target user of §2: someone who already has years
/// of history elsewhere and would otherwise have to start from zero.
///
/// Same principle as a single paste — nothing is written before the agent has
/// seen what would land — but the checking is heavier, because a file spanning
/// years can hold a bad row anywhere in the middle.
class ImportCsvScreen extends ConsumerStatefulWidget {
  const ImportCsvScreen({super.key});

  @override
  ConsumerState<ImportCsvScreen> createState() => _ImportCsvScreenState();
}

class _ImportCsvScreenState extends ConsumerState<ImportCsvScreen> {
  final _controller = TextEditingController();

  CsvImportPlan? _plan;
  ExportParseException? _error;
  bool _saving = false;

  bool get _hasResult => _plan != null || _error != null;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _analyze() async {
    setState(() {
      _plan = null;
      _error = null;
    });

    try {
      final registry = await ref.read(counterRegistryProvider.future);
      final read = AgentStatsCsvParser(
        registry: registry,
      ).parse(_controller.text);
      final repository = ref.read(snapshotRepositoryProvider);
      final existing = await repository.latest();
      final recordedAt = await repository.recordedTimes();

      if (!mounted) return;
      setState(() {
        _plan = const CsvImportPlanner().plan(
          read.snapshots,
          existingLatest: existing?.snapshot,
          registry: registry,
          ignoredLines: read.ignoredLines,
          headerIgnored: read.headerIgnored,
          alreadyRecordedAt: recordedAt,
        );
      });
    } on ExportParseException catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
    }
  }

  Future<void> _import() async {
    final plan = _plan;
    if (plan == null || _saving) return;

    final l10n = AppLocalizations.of(context);
    setState(() => _saving = true);

    await commitImport(ref, plan.snapshots, l10n: l10n);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.importCsvDone(plan.snapshots.length))),
    );
    context.go(Routes.snapshots);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final theme = Theme.of(context);
    final dates = DateFormat(l10n.shortDateFormat, locale);
    final plan = _plan;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.importCsvTitle),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => context.go(Routes.snapshots),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (!_hasResult) ...[
                  Text(l10n.importCsvInstructions),
                  const SizedBox(height: 16),
                ],
                TextField(
                  controller: _controller,
                  maxLines: _hasResult ? 2 : 8,
                  minLines: _hasResult ? 1 : 4,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: l10n.importCsvField,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _analyze,
                  icon: const Icon(Icons.search),
                  label: Text(l10n.analyze),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  ImportErrorCard(error: _error!),
                ],
                if (plan != null && plan.isBlocked) ...[
                  const SizedBox(height: 16),
                  ImportAnomalyCard(plan: plan, dates: dates),
                ],
                if (plan != null && plan.alreadyRecorded > 0) ...[
                  const SizedBox(height: 16),
                  Text(
                    l10n.importAlreadyRecorded(plan.alreadyRecorded),
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
                if (plan != null && !plan.isEmpty) ...[
                  const SizedBox(height: 20),
                  Text(
                    l10n.importCsvSummary(
                      plan.snapshots.length,
                      plan.counterCount,
                    ),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.importCsvRange(
                      dates.format(plan.from!),
                      dates.format(plan.to!),
                    ),
                    style: theme.textTheme.bodyMedium,
                  ),
                  // Tolerating a paste off a web page is only honest if what
                  // was passed over is named: the banner and the pagination
                  // are skipped by the same rule a damaged row would be (#133).
                  if (plan.ignoredLines > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      l10n.importCsvIgnored(plan.ignoredLines),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ],
                  if (plan.headerIgnored) ...[
                    const SizedBox(height: 4),
                    Text(
                      l10n.importCsvHeaderIgnored,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  // Said out loud rather than left implicit: on this path the
                  // declarative guard simply does not exist.
                  Text(
                    l10n.importCsvNoTimeSpan,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (plan != null && !plan.isEmpty)
            Material(
              elevation: 8,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: plan.isBlocked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FilledButton.icon(
                              onPressed: () => context.go(Routes.snapshots),
                              icon: const Icon(Icons.arrow_back),
                              label: Text(l10n.doNotSave),
                            ),
                            const SizedBox(height: 4),
                            TextButton(
                              onPressed: _saving ? null : _confirmOverride,
                              child: Text(l10n.saveAnyway),
                            ),
                          ],
                        )
                      : SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _saving ? null : _import,
                            icon: const Icon(Icons.download),
                            label: Text(
                              l10n.importCsvConfirm(plan.snapshots.length),
                            ),
                          ),
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Same rule as a single import (§3.1.3): overriding takes a separate action
  /// and a confirmation, never a button beside the message.
  Future<void> _confirmOverride() async {
    final l10n = AppLocalizations.of(context);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.saveAnywayTitle),
        content: Text(l10n.saveAnywayBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.saveAnywayConfirm),
          ),
        ],
      ),
    );

    if ((confirmed ?? false) && mounted) await _import();
  }
}
