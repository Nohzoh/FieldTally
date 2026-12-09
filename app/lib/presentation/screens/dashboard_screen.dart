import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/router.dart';
import '../../domain/dashboard.dart';
import '../../domain/pace_change.dart';
import '../../l10n/app_localizations.dart';
import '../providers/providers.dart';
import '../widgets/changelog_dialog.dart';
import '../widgets/sparkline.dart';
import '../widgets/history_load_error.dart';

/// Home screen: a handful of pinned counters (§3.3).
///
/// This exists to fix the problem the audit found in Agent Stats — one
/// catch-all chart nobody can read. A few cards the agent chose, each with its
/// own value, its diff and its own sparkline, beats sixty series on one axis.
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  @override
  void initState() {
    super.initState();
    // After the first frame, same as the other startup tasks: this is the
    // home route, so it is always the first screen built, and by then it sits
    // under the Navigator a dialog needs.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_showChangelog()),
    );
  }

  Future<void> _showChangelog() async {
    try {
      final releases = await ref.read(changelogCheckProvider.future);
      if (!mounted || releases.isEmpty) return;
      // Read now: the dashboard may no longer be mounted by the time the
      // dialog closes.
      final markSeen = ref.read(changelogSeenProvider);

      final languageCode = Localizations.localeOf(context).languageCode;
      // Headlines only: this one interrupts an agent who opened the app to
      // use it. Settings → About keeps the full text, and it is bundled
      // either way, so nothing here depends on being online (#112).
      await showChangelogDialog(
        context,
        releases: releases,
        languageCode: languageCode,
        detail: ChangelogDetail.headlines,
      );
      // Only once it is closed. Right after an in-app update, Android can
      // tear the first launch down under the dialog; recording the build up
      // front would lose the notes with it.
      await markSeen();
    } catch (_) {
      // Silent by design, like the other startup tasks: a changelog that
      // could not be checked is not worth interrupting anyone over.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cards = ref.watch(dashboardProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.dashboardTitle),
        // One icon for the action that belongs to this screen, and a menu for
        // the destinations: four icons left no room for the title on a narrow
        // phone, and the title was being ellipsised.
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: l10n.customise,
            onPressed: () => context.go(Routes.customisePins),
          ),
          PopupMenuButton<String>(
            onSelected: context.go,
            itemBuilder: (context) => [
              PopupMenuItem(
                value: Routes.counters,
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.list_alt),
                  title: Text(l10n.countersTitle),
                ),
              ),
              PopupMenuItem(
                value: Routes.withinReach,
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.flag_outlined),
                  title: Text(l10n.withinReachTitle),
                ),
              ),
              PopupMenuItem(
                value: Routes.yearInReview,
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.auto_stories_outlined),
                  title: Text(l10n.yearInReviewMenu),
                ),
              ),
              PopupMenuItem(
                value: Routes.shareCard,
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.ios_share),
                  title: Text(l10n.shareCardAction),
                ),
              ),
              PopupMenuItem(
                value: Routes.compare,
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.group_outlined),
                  title: Text(l10n.compareTitle),
                ),
              ),
              PopupMenuItem(
                value: Routes.snapshots,
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.history),
                  title: Text(l10n.snapshotsTitle),
                ),
              ),
              PopupMenuItem(
                value: Routes.settings,
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.settings_outlined),
                  title: Text(l10n.settingsTitle),
                ),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.go(Routes.addSnapshot),
        icon: const Icon(Icons.add),
        label: Text(l10n.addSnapshotAction),
      ),
      body: cards.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => HistoryLoadError(error: error),
        data: (list) => list.isEmpty
            ? _Empty(
                title: l10n.dashboardEmptyTitle,
                detail: l10n.dashboardEmptyDetail,
              )
            : LayoutBuilder(
                // A scroll view of slivers rather than a grid, so the remark
                // about what stopped or restarted (#149) scrolls with the
                // cards instead of sitting over them.
                builder: (context, constraints) => CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                      sliver: SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          // Two columns are too narrow below roughly
                          // 340pt: counter names are long, and a 110pt
                          // card clipped both the label and the caption.
                          // One column there, three on a tablet.
                          crossAxisCount: _columnsFor(constraints.maxWidth),
                          mainAxisExtent: _cardExtent(context),
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                        ),
                        itemCount: list.length,
                        itemBuilder: (context, index) => _MovableCard(
                          card: list[index],
                          previous: index > 0
                              ? list[index - 1].counter.exportHeader
                              : null,
                          next: index < list.length - 1
                              ? list[index + 1].counter.exportHeader
                              : null,
                        ),
                      ),
                    ),
                    const SliverToBoxAdapter(child: _PaceChanges()),
                    // Room for the floating action button, which the grid's
                    // own bottom padding used to provide.
                    const SliverToBoxAdapter(child: SizedBox(height: 88)),
                  ],
                ),
              ),
      ),
    );
  }
}

/// What started or stopped moving, under the cards (#149).
///
/// A remark rather than a report: at most three lines, and most months none at
/// all. Nothing is drawn when there is nothing to say — a heading over an
/// empty space reads as a feature that is broken rather than as good news.
///
/// Deliberately not a notification. §3.7 fires on something that happened — a
/// tier, a multiple, a level. A counter having gone quiet is an observation,
/// and pushing an observation is how an app becomes a nag.
class _PaceChanges extends ConsumerWidget {
  const _PaceChanges();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shifts = ref.watch(paceChangesProvider);
    if (shifts.isEmpty) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final registry = ref.watch(counterRegistryProvider).asData?.value;
    final language = Localizations.localeOf(context).languageCode;

    String label(String header) =>
        registry?.forExportHeader(header)?.label(language) ?? header;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.paceChangesTitle,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 4),
          for (final shift in shifts)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                switch (shift.shift) {
                  PaceShift.stopped => l10n.paceStopped(
                    label(shift.exportHeader),
                  ),
                  PaceShift.resumed => l10n.paceResumed(
                    label(shift.exportHeader),
                  ),
                },
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Room a card needs, derived from the text styles it actually uses.
///
/// A fixed height cannot work: the label, the value and the difference all grow
/// with the system font size (§3.9), and a card pinned at one height simply
/// clips them. Only the text is scaled here — the trend line keeps its size,
/// since a sparkline gains nothing from being taller.
double _cardExtent(BuildContext context) {
  final text = Theme.of(context).textTheme;
  final scaler = MediaQuery.textScalerOf(context);

  double lines(TextStyle? style, [int count = 1]) =>
      scaler.scale(style?.fontSize ?? 14) * (style?.height ?? 1.35) * count;

  const padding = 12.0 * 2;
  const gap = 6.0;
  const trend = 30.0;

  return padding +
      gap +
      trend +
      lines(text.labelLarge, 2) +
      lines(text.headlineSmall) +
      lines(text.bodySmall);
}

int _columnsFor(double width) {
  if (width < 340) return 1;
  if (width < 700) return 2;
  return 3;
}

/// A card the agent can long-press and drop onto another to take its place.
///
/// The drop takes the target's slot and saves the whole order at once, so the
/// grid redraws from the stored order rather than from a local copy that could
/// drift from it. The same moves are offered as accessibility actions, since a
/// drag is out of reach with a screen reader.
class _MovableCard extends ConsumerWidget {
  const _MovableCard({required this.card, this.previous, this.next});

  final DashboardCard card;

  /// Export headers of the neighbouring cards, null at either end.
  final String? previous;
  final String? next;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final header = card.counter.exportHeader;

    void move(String moved, String onto) => unawaited(_move(ref, moved, onto));

    return LayoutBuilder(
      builder: (context, constraints) => DragTarget<String>(
        onWillAcceptWithDetails: (details) => details.data != header,
        onAcceptWithDetails: (details) => move(details.data, header),
        builder: (context, candidates, rejected) => LongPressDraggable<String>(
          data: header,
          // The card itself, lifted, at the size it has in the grid: the
          // overlay it is drawn in has no grid to size it.
          feedback: Transform.scale(
            scale: 1.04,
            child: SizedBox.fromSize(
              size: constraints.biggest,
              child: _Card(card: card, lifted: true),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.3, child: _Card(card: card)),
          // The card under the finger shrinks a little, so it is clear which
          // slot the dragged one will take.
          child: AnimatedScale(
            scale: candidates.isEmpty ? 1 : 0.92,
            duration: const Duration(milliseconds: 120),
            child: _Card(
              card: card,
              moves: {
                if (previous case final previous?)
                  CustomSemanticsAction(label: l10n.dashboardMoveEarlier): () =>
                      move(header, previous),
                if (next case final next?)
                  CustomSemanticsAction(label: l10n.dashboardMoveLater): () =>
                      move(header, next),
              },
            ),
          ),
        ),
      ),
    );
  }

  /// Reads the stored order rather than the cards on screen: a pinned counter
  /// with no card is still part of it and must keep its place.
  Future<void> _move(WidgetRef ref, String moved, String onto) async {
    final repository = ref.read(pinnedCounterRepositoryProvider);
    final pinned = await repository.pinned();
    final reordered = movePinned(pinned, moved: moved, onto: onto);
    if (!identical(reordered, pinned)) await repository.setPinned(reordered);
  }
}

class _Card extends ConsumerWidget {
  const _Card({required this.card, this.lifted = false, this.moves});

  final DashboardCard card;

  /// Accessibility actions that move the card, on the card's own node so a
  /// screen reader offers them where the card is focused.
  final Map<CustomSemanticsAction, VoidCallback>? moves;

  /// Drawn raised while it is being dragged.
  final bool lifted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final theme = Theme.of(context);
    final numbers = NumberFormat.decimalPattern(language);

    final registry = ref.watch(counterRegistryProvider).asData?.value;
    final label =
        registry?.forExportHeader(card.counter.exportHeader)?.label(language) ??
        card.counter.exportHeader;
    final delta = card.counter.delta;

    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: lifted ? 8 : null,
      child: Semantics(
        customSemanticsActions: moves,
        child: InkWell(
          // Pushed rather than gone to: the counter opens on top of the
          // dashboard, so backing out returns here instead of passing through
          // the counter list the agent never opened.
          onTap: () =>
              context.push(Routes.counterDetail(card.counter.exportHeader)),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Not flexible, and two lines rather than three: the card
                // reserves exactly this much for the label, so it is ellipsised
                // when it is too long instead of being sliced mid-line. A
                // Flexible here competed with the trend area below for the same
                // free space, and lost half of it even when the trend area held
                // nothing but a one-line caption.
                Text(
                  label,
                  style: theme.textTheme.labelLarge,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                // The number is the point of the card, so it shrinks to fit
                // rather than wrapping or being clipped.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    numbers.format(card.counter.lastValue),
                    maxLines: 1,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                // An em dash rather than a sentence: the card is narrow, and the
                // line below already says why there is nothing to compare
                // against. Spelling it out twice truncated both.
                Text(
                  delta == null
                      ? '—'
                      : '${delta >= 0 ? '+' : '−'}${numbers.format(delta.abs())}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
                // A sparkline needs two points; with a single snapshot the card
                // says so rather than drawing a flat line that means nothing.
                //
                // Loose rather than Expanded, so this is what actually gives way
                // when space runs short — the promise the previous comment made
                // and the layout did not keep.
                Flexible(
                  fit: FlexFit.loose,
                  child: card.hasSparkline
                      ? Align(
                          alignment: Alignment.bottomCenter,
                          child: SizedBox(
                            height: 30,
                            width: double.infinity,
                            child: Sparkline(values: card.series),
                          ),
                        )
                      : Align(
                          alignment: Alignment.bottomLeft,
                          child: Text(
                            l10n.notEnoughHistory,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.title, required this.detail});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.dashboard_outlined,
              size: 48,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
