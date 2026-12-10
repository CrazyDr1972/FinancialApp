// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:financial_app/main.dart';

void main() {
  testWidgets('loads the private register seed on startup', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      FinancialApp(
        openDatabase: () => AppDatabase(NativeDatabase.memory()),
        loadSeed: true,
      ),
    );
    // The first run copies the seed into the database; wait for it.
    final accounts = find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == '_NavAccountItem',
    );
    for (var i = 0; i < 100 && accounts.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();

    expect(find.text('Financial App'), findsWidgets);
    expect(find.text('Επισκόπηση'), findsWidgets);
    expect(find.text('Δεν υπάρχουν δεδομένα ακόμη'), findsNothing);
  });
}
