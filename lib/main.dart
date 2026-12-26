import 'dart:async';
import 'dart:convert' show jsonDecode, jsonEncode, utf8;
import 'dart:io' show Directory, File, Platform, exit;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'data/account_import.dart';
import 'data/backup.dart';
import 'data/bank_import.dart';
import 'data/database.dart';
import 'data/degiro_import.dart';
import 'data/finance_repository.dart';
import 'data/kyz_expense_export.dart';
import 'data/kyz_import.dart';
import 'data/quotes.dart';
import 'data/supabase_sync.dart';
import 'data/sync.dart';
import 'data/updater.dart';
import 'data/viva_import.dart';
import 'data/ynab_import.dart';
import 'models/column_fit.dart';
import 'models/account_type.dart';
import 'models/bank_freshness.dart';
import 'models/allocation.dart';
import 'models/budget.dart';
import 'models/comparison.dart';
import 'models/ids.dart';
import 'models/installments.dart';
import 'models/memo_total.dart';
import 'models/money.dart';
import 'models/net_worth_point.dart';
import 'models/portfolio.dart';
import 'models/reconciliation.dart';
import 'models/scheduled_transaction.dart';
import 'models/split_groups.dart';
import 'models/targets.dart';
import 'models/transfer_pairs.dart';
import 'models/transaction.dart';
import 'models/value_adjustment.dart';
import 'models/view_options.dart';
import 'models/watchlist.dart';

part 'ui/bank_import.dart';
part 'ui/bank_line_editor.dart';
part 'ui/budget.dart';
part 'ui/budget_panel.dart';
part 'ui/category_window.dart';
part 'ui/dollar_amount.dart';
part 'ui/common_widgets.dart';
part 'ui/context_menu.dart';
part 'ui/home_page.dart';
part 'ui/installments.dart';
part 'ui/investment_plan.dart';
part 'ui/investments.dart';
part 'ui/investments_help.dart';
part 'ui/mobile.dart';
part 'ui/navigation.dart';
part 'ui/new_category.dart';
part 'ui/reconcile.dart';
part 'ui/reports.dart';
part 'ui/scheduled.dart';
part 'ui/transaction_grid.dart';
part 'ui/transaction_row.dart';
part 'ui/updates.dart';
part 'ui/view_options.dart';
part 'ui/watchlist.dart';

const appVersion = 'v2.2.8';
const seedExportDate = '2026-08-27 14:24';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('el_GR');
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    await windowManager.ensureInitialized();
    final preferences = await SharedPreferences.getInstance();
    final width = preferences.getDouble('window-width') ?? 1280;
    final height = preferences.getDouble('window-height') ?? 800;
    final savedX = preferences.getDouble('window-x');
    final savedY = preferences.getDouble('window-y');
    final options = WindowOptions(
      size: Size(width, height),
      minimumSize: const Size(900, 600),
      center: savedX == null || savedY == null,
      title: 'Financial App $appVersion',
    );
    windowManager.waitUntilReadyToShow(options, () async {
      if (savedX != null && savedY != null) {
        await windowManager.setPosition(Offset(savedX, savedY));
      }
      await windowManager.maximize();
      await windowManager.show();
      await windowManager.focus();
    });
  }
  // The private seed is for the Windows desktop; other devices get their
  // data through sync.
  runApp(
    FinancialApp(
      loadSeed: !kIsWeb && defaultTargetPlatform == TargetPlatform.windows,
      checkUpdates: true,
      // Only on the computers where the patient program runs.
      kyzSource: kIsWeb ? null : KyzSqlSource.forThisComputer(),
    ),
  );
}

class FinancialApp extends StatelessWidget {
  const FinancialApp({
    super.key,
    this.openDatabase = AppDatabase.open,
    this.loadSeed = false,
    this.checkUpdates = false,
    this.kyzSource,
    this.fetchQuotes = fetchOverHttp,
  });

  /// Where prices come from; tests pass their own.
  final QuoteFetch fetchQuotes;

  /// Opens the local database; tests pass an in-memory one.
  final AppDatabase Function() openDatabase;

  /// Fill an empty database from the bundled private seed.
  final bool loadSeed;

  /// Look for new releases on GitHub (off in tests).
  final bool checkUpdates;

  /// Patient payments to enter by themselves (null: none).
  final KyzSource? kyzSource;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Financial App $appVersion',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF159A9C),
          surface: const Color(0xFFF7F9FB),
        ),
        scaffoldBackgroundColor: const Color(0xFFF7F9FB),
        fontFamily: 'Arial',
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF102A43),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          margin: EdgeInsets.zero,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFFE5EAF0)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFD8E0E8)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFD8E0E8)),
          ),
        ),
      ),
      home: FinanceHomePage(
        openDatabase: openDatabase,
        loadSeed: loadSeed,
        checkUpdates: checkUpdates,
        kyzSource: kyzSource,
        fetchQuotes: fetchQuotes,
      ),
    );
  }
}

String uppercaseWithoutGreekTones(String value) {
  const replacements = {
    'Ά': 'Α',
    'Έ': 'Ε',
    'Ή': 'Η',
    'Ί': 'Ι',
    'Ό': 'Ο',
    'Ύ': 'Υ',
    'Ώ': 'Ω',
    'ά': 'α',
    'έ': 'ε',
    'ή': 'η',
    'ί': 'ι',
    'ό': 'ο',
    'ύ': 'υ',
    'ώ': 'ω',
    'Ϊ': 'Ι',
    'Ϋ': 'Υ',
    'ϊ': 'ι',
    'ϋ': 'υ',
    'ΐ': 'ι',
    'ΰ': 'υ',
  };
  var result = value;
  for (final entry in replacements.entries) {
    result = result.replaceAll(entry.key, entry.value);
  }
  return result.toUpperCase();
}

/// The payees with [typed] anywhere in the name, whatever its case and
/// accents; a name typed in full comes first, so that Enter keeps it.
List<String> matchingPayees(Iterable<String> payees, String typed) {
  final query = uppercaseWithoutGreekTones(typed.trim());
  final exact = <String>[];
  final others = <String>[];
  for (final payee in payees) {
    final name = uppercaseWithoutGreekTones(payee);
    if (!name.contains(query)) continue;
    (name == query ? exact : others).add(payee);
  }
  return [...exact, ...others];
}
