import 'package:flutter/material.dart';

enum AccountType {
  liquid,
  creditCard,
  investment,
  asset,
  personalDebts,
  inactive,
}

const accountTypeOrder = [
  AccountType.liquid,
  AccountType.creditCard,
  AccountType.investment,
  AccountType.asset,
  AccountType.personalDebts,
  AccountType.inactive,
];

AccountType classifyAccount(String account) {
  final name = account.toLowerCase();
  if (name.contains('diners') ||
      name.contains('highlow') ||
      name.contains('neteller') ||
      name == '3. εμπορική' ||
      name == 'εθνική' ||
      name == 'σπίτι 2' ||
      name == 'tdm900') {
    return AccountType.inactive;
  }
  if (name == 'δανεικά') return AccountType.personalDebts;
  if (name.contains('prepaid')) return AccountType.creditCard;
  if (name.contains('visa')) {
    return AccountType.creditCard;
  }
  if (name.contains('degiro')) {
    return AccountType.investment;
  }
  if (name.contains('kawasaki') ||
      name.contains('tdm900') ||
      name.contains('διαμέρισμα') ||
      name == 'σπίτι 2') {
    return AccountType.asset;
  }
  return AccountType.liquid;
}

String accountTypeLabel(AccountType type) => switch (type) {
  AccountType.liquid => 'Ρευστά & Καταθέσεις',
  AccountType.creditCard => 'Πιστωτικές Κάρτες',
  AccountType.investment => 'Επενδύσεις',
  AccountType.asset => 'Περιουσιακά Στοιχεία',
  AccountType.personalDebts => 'Δανεικά & Ιδιωτικές Οφειλές',
  AccountType.inactive => 'Μη Ενεργά',
};

IconData accountTypeIcon(AccountType type) => switch (type) {
  AccountType.liquid => Icons.account_balance,
  AccountType.creditCard => Icons.credit_card,
  AccountType.investment => Icons.trending_up,
  AccountType.asset => Icons.home_work_outlined,
  AccountType.personalDebts => Icons.people_outline,
  AccountType.inactive => Icons.archive_outlined,
};

Color accountTypeColor(AccountType type) => switch (type) {
  AccountType.liquid => const Color(0xFF159A9C),
  AccountType.creditCard => const Color(0xFFD45D4C),
  AccountType.investment => const Color(0xFF356AE6),
  AccountType.asset => const Color(0xFF8A5A44),
  AccountType.personalDebts => const Color(0xFF8A63B8),
  AccountType.inactive => const Color(0xFF718096),
};
