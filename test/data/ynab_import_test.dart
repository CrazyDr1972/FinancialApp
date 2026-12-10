import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:financial_app/data/ynab_import.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic data only: never put real exports in tests.
const _header =
    '"Account","Flag","Date","Payee","Category Group/Category",'
    '"Category Group","Category","Memo","Outflow","Inflow","Cleared"';

String _csv(List<String> rows) => '﻿$_header\n${rows.join('\n')}\n';

void main() {
  group('parseRegister', () {
    test('parses rows into cents, newest first, with unique ids', () {
      final transactions = parseRegister(
        _csv([
          '"Πορτοφόλι","","01/09/2026","Φούρνος","Καθημερινά: Τρόφιμα",'
              '"Καθημερινά","Τρόφιμα","ψωμί","€2.40","€0.00","Cleared"',
          '"Τράπεζα","Red","15/09/2026","Εργοδότης","Inflow: Ready to Assign",'
              '"Inflow","Ready to Assign","","€0.00","€1,500.00","Uncleared"',
        ]),
      );

      expect(transactions, hasLength(2));
      final salary = transactions.first;
      expect(salary.date, DateTime(2026, 9, 15));
      expect(salary.inflowCents, 150000);
      expect(salary.outflowCents, 0);
      expect(salary.flag, 'Red');

      final bread = transactions.last;
      expect(bread.account, 'Πορτοφόλι');
      expect(bread.outflowCents, 240);
      expect(bread.category, 'Τρόφιμα');
      expect(bread.categoryGroup, 'Καθημερινά');
      expect(bread.memo, 'ψωμί');
      expect(bread.cleared, 'Cleared');

      expect(salary.id, isNot(bread.id));
    });

    test('skips rows with unparseable dates', () {
      final transactions = parseRegister(
        _csv([
          '"A","","not a date","P","","","","","€1.00","€0.00","Cleared"',
          '"A","","2026-09-02","P","","","","","€1.00","€0.00","Cleared"',
        ]),
      );
      expect(transactions, hasLength(1));
      expect(transactions.single.date, DateTime(2026, 9, 2));
    });

    test('rejects files missing required columns', () {
      expect(
        () => parseRegister('"Account","Date"\n"A","01/09/2026"\n'),
        throwsA(isA<FormatException>()),
      );
    });

    test('tolerates a missing optional Flag column', () {
      final transactions = parseRegister(
        '"Account","Date","Payee","Category Group","Category","Memo",'
        '"Outflow","Inflow","Cleared"\n'
        '"A","01/09/2026","P","G","C","","€1.00","€0.00","Cleared"\n',
      );
      expect(transactions.single.flag, '');
    });
  });

  group('import ids', () {
    const bread =
        '"Πορτοφόλι","","01/09/2026","Φούρνος","Καθημερινά: Τρόφιμα",'
        '"Καθημερινά","Τρόφιμα","ψωμί","€2.40","€0.00","Cleared"';

    test('the same row gets the same id in every import', () {
      final first = parseRegister(_csv([bread])).single;
      final again = parseRegister(_csv([bread])).single;
      expect(again.id, first.id);
    });

    test('cleared state and flag do not change the id', () {
      final first = parseRegister(_csv([bread])).single;
      final reconciled = parseRegister(
        _csv([bread.replaceFirst('"Cleared"', '"Reconciled"')]),
      ).single;
      final flagged = parseRegister(
        _csv([bread.replaceFirst('""', '"Red"')]),
      ).single;
      expect(reconciled.id, first.id);
      expect(flagged.id, first.id);
    });

    test('a changed memo or amount makes a different row', () {
      final first = parseRegister(_csv([bread])).single;
      expect(
        parseRegister(_csv([bread.replaceFirst('ψωμί', 'κουλούρι')])).single.id,
        isNot(first.id),
      );
      expect(
        parseRegister(_csv([bread.replaceFirst('€2.40', '€2.50')])).single.id,
        isNot(first.id),
      );
    });

    test('identical rows stay distinct', () {
      final twins = parseRegister(_csv([bread, bread]));
      expect(twins.map((t) => t.id).toSet(), hasLength(2));
    });
  });

  group('readYnabZip', () {
    // [modified] is written as the entry's local modification time.
    List<int> zipWith(String name, String content, {DateTime? modified}) {
      final file = ArchiveFile.bytes(name, utf8.encode(content));
      if (modified != null) {
        file.lastModTime = modified.millisecondsSinceEpoch ~/ 1000;
      }
      return ZipEncoder().encode(Archive()..addFile(file));
    }

    test('extracts Register.csv from the export', () {
      final csv = '$_header\n';
      final export = readYnabZip(
        zipWith('My Budget as of 2026-08-27 14-24 - Register.csv', csv),
      );
      expect(export.register, csv);
    });

    test('fails when the ZIP has no register', () {
      expect(
        () => readYnabZip(zipWith('Plan.csv', 'x')),
        throwsA(isA<FormatException>()),
      );
    });

    test('takes the date from the ZIP name first', () {
      final export = readYnabZip(
        zipWith('B as of 2026-08-01 09-00 - Register.csv', ''),
        fileName: 'B as of 2026-08-27 14-24.zip',
      );
      expect(export.exportDate, DateTime(2026, 8, 27, 14, 24));
    });

    test('falls back to the name of an entry', () {
      final export = readYnabZip(
        zipWith('B as of 2026-08-01 09-00 - Register.csv', ''),
        fileName: 'renamed.zip',
      );
      expect(export.exportDate, DateTime(2026, 8, 1, 9, 0));
    });

    test('falls back to the modification time of Register.csv', () {
      final export = readYnabZip(
        zipWith('Register.csv', '', modified: DateTime(2026, 9, 3, 18, 45)),
        fileName: 'renamed.zip',
      );
      expect(export.exportDate, DateTime(2026, 9, 3, 18, 45));
    });

    test('has no date when nothing usable is found', () {
      final export = readYnabZip(
        zipWith('Register.csv', '', modified: DateTime(1990, 1, 1)),
        fileName: 'renamed.zip',
      );
      expect(export.exportDate, isNull);
    });
  });

  group('export dates', () {
    test('reads the timestamp from a YNAB file name', () {
      final date = exportDateFromFileName(
        'My Budget as of 2026-08-27 14-24.zip',
      );
      expect(date, DateTime(2026, 8, 27, 14, 24));
      expect(formatExportDate(date!), '2026-08-27 14:24');
    });

    test('returns null for unrelated names', () {
      expect(exportDateFromFileName('backup.zip'), isNull);
      expect(parseExportDate('yesterday'), isNull);
    });
  });
}
