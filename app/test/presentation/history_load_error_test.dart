import 'package:fieldtally/l10n/app_localizations.dart';
import 'package:fieldtally/presentation/widgets/history_load_error.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('says the history could not be read, then the error', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(body: HistoryLoadError(error: StateError('disk full'))),
      ),
    );

    expect(find.text("Impossible de lire l'historique"), findsOneWidget);
    expect(find.textContaining('disk full'), findsOneWidget);
  });
}
