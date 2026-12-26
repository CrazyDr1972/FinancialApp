# FinancialApp Project Rules

## Versioning

- Use the format `vX.Y.Z`.
- Every component is a single digit from `0` to `9`.
- Increment `Z` normally while it is below `9` (for example, `0.9.2` -> `0.9.3`).
- When `Z` is `9`, carry to `Y` and reset `Z` to `0` (for example, `0.8.9` -> `0.9.0`).
- When `Y` is also `9`, carry to `X` and reset `Y` and `Z` to `0` (for example, `0.9.9` -> `1.0.0`).
- Keep the app version, `pubspec.yaml`, and the release scripts (Windows and Android) in sync.

## Working with the user

- The user writes in Greek; reply in Greek.
- When the Android phone is connected by USB, install new releases on it
  directly (`tool/release_android.ps1` does this). `adb` is not on PATH: use
  `$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe`. On the Xiaomi phone
  the user must accept the on-screen install prompt; otherwise the install fails
  with `INSTALL_FAILED_USER_RESTRICTED`, so tell them before you install.
- Never commit personal financial data or signing secrets (`android/key.properties`,
  the keystore in `%USERPROFILE%\.financialapp\`).
- If the Windows build fails with missing `cpp_client_wrapper` files, delete
  `windows/flutter/ephemeral`, `build/windows` and `.dart_tool/flutter_build`
  (all git-ignored), then rebuild.

## Current status (2026-12-26, v2.2.5)

Done and in daily use on all three devices:

- Supabase sync of data and images, last writer wins per row. The Windows
  desktop, the Windows laptop and the Android phone are all signed in and in
  sync.
- The desktop is updated with `tool/release_windows.ps1`, which publishes to
  Dropbox. The laptop updates itself from Dropbox through
  `tool/start_financial_app.ps1`.
- On Android, the app id is `com.financialapp.personal` and releases are
  signed with the permanent release key. The phone has been migrated to it:
  the old `com.example.financial_app` was synced and uninstalled, and v1.2.1
  was installed by USB; later versions come from GitHub.
- The phone layout covers the transaction list, the full-screen editor, the
  read-only split sheet and pull-to-refresh. The app syncs whenever it
  returns to the foreground.
- Scheduled / recurring transactions and account reconciliation (the
  Reconcile button; cleared -> reconciled, with an adjustment for any
  difference) are done. Run `supabase/schema.sql` before devices sync
  scheduled transactions. v1.4.0 adds `transactions.split_id` (parts of a
  split are grouped by it, not by memo): run
  `alter table public.transactions add column if not exists split_id text;`
  on Supabase BEFORE any device runs v1.4.0, or its sync fails.
- v1.5.6 adds bank statement import (Windows, `Import Τράπεζας`, Piraeus card
  export) and `transactions.bank_ref`: run
  `alter table public.transactions add column if not exists bank_ref text;`
  on Supabase BEFORE any device runs v1.5.6, or its sync fails.
- v1.5.9: in the bank import preview each charge can be plain or split,
  shaped by default like the latest transaction of the payee (parts shared
  out in proportion). Instalments (all monthly rows created at once, and
  converting an existing purchase) are agreed and are the next step.
- v1.6.0: the payee of a bank line can be picked from the full list and is
  remembered per merchant (SharedPreferences `bank-payee-aliases`, per
  computer; payee corrections on rows found by bank reference also count).
  Skroutz, Wolt and e-Food (v1.6.1): no old memos (empty memo -> name +
  total), categories from the latest one on the account and then from what
  the user set on another line of the preview (same kind only: a line never
  changes between plain and split by itself), splits shared out equally.
- v1.6.5: instalments (`lib/models/installments.dart`). All monthly rows
  are real transactions (`Δόση n/m` and the total in the memo), made from a
  bank line or by "Μετατροπή σε δόσεις" on a purchase; a later bank line
  updates the row made ahead. A YNAB import still replaces them.
- v1.7.0: splits can be repeating: one `scheduled_transactions` row per
  part, ids `<group>#<n>` (no schema change); entering, skipping and deleting
  act on the whole group.
- v1.7.3: the phone clears a whole split from the list, and offers Enter
  Now and Make Repeating (long press on a row, or the split's sheet).
- v1.7.4: Make Repeating keeps the original transaction (at the user's
  request); it only adds the schedule.
- v1.7.5: patient payments are entered by themselves from the user's
  KYZ_Patients program (`lib/data/kyz_import.dart`), on the two computers
  that run it (`CRAZYDR`, `LAPTOP-V9QMOQIK`; SQL Server, read only, through
  `sqlcmd`), from 2026-12-13 on. ΕΟΠΥΥ/ΕΔΟΕΑΠ are entered by hand. The
  user still enters everything in YNAB too: a ZIP import drops a generated
  row only when YNAB has the same money. Payments from ΛΥΚΟΥΡΓΙΑ go on from
  the wallet to Δανεικά (split + transfer). Changes to that program's tables
  or payment methods need a change here (its AGENTS.md says so too).
- v1.7.6: deletions in KYZ_Patients arrive too (it removes visits for good;
  they are found in its `SyncChanges` log), and a pharmacy's sum follows
  the visits that are deleted, unmarked or moved. Reconciled rows stay.
  The user confirmed on 2026-12-14 that it all works. The KYZ_Patients side
  (Business bank accounts, settling all of a patient's unpaid pharmacy
  visits) is installed as its v19.7.3; its source changes are not committed.
- v1.7.7: on Windows the close button leaves the app running in the
  background; starting it again shows that window, and "Έξοδος" ends it.
- v1.7.9: a category can be added while changing a transaction's category
  (v1.8.0: also in the bank import and scheduled editors).
- v1.8.0: hidden categories are offered in no list.
- v1.8.1: the account pages have a View button like YNAB's (desktop only).
- v1.8.7: Budgeting step 1, a read-only budget page (envelopes as in YNAB,
  fresh start January 2027, chosen by the user).
- v1.8.8: amounts are assigned and moved between categories; they sync
  through `budget_entries` (`supabase/schema.sql` must be run once on
  Supabase; ask the user whether they have). Next: quick assign/targets,
  category management, phone. `Δανεικά: Νικούλα` is the user's monthly loan
  repayment envelope. The user ran the SQL on 2026-12-14.
- v1.8.9: fixes Δανεικά counting in the budget (negative Ready to Assign).
- v1.9.0: the budget page lists only categories with money or movement; a
  "+" on each group header brings in another one of the group, or a new one
  (refused when the group already has the name).
- v1.9.1: hovering a budget category (name or activity) lists the month's
  transactions behind it.
- v1.9.2: next to the month, the budget page shows assigned, spent and the
  difference (card payment categories stay out of all three).
- v1.9.3: category targets (monthly, yearly or once by a month) and
  Auto-Assign, in a panel on the right of the budget page. Needs
  `category_targets` from `supabase/schema.sql` run once on Supabase (the user ran it on 2026-12-14). Targets are typed in the app: YNAB's export has
  none. Next: category management, budgeting on the phone.
- v1.9.4: an investments page (desktop): the Degiro export is imported, with
  live prices and charts. Needs `investment_securities` and
  `investment_trades` from `supabase/schema.sql` (run by the user).
  v1.9.5 matches Degiro's cost and unrealised gain (the user ran its SQL).
  v1.9.6 imports `Account.csv` too (total gain, dividends, cash); it needs
  `investment_cash` from `supabase/schema.sql` (the user ran it on
  2026-12-15). v1.9.7 adds a help page there. Next, as proposed to the user: adding ETFs to
  follow, the phone, dividends, updating the Degiro account's balance (only
  after cutover, or an import would remove it).
- v1.9.8: the investments page has a target allocation (stocks/bonds,
  default 65/35) and a growth projection (default 500 EUR a month, 15 years;
  worst/base/good scenarios). The user's horizon is 15 years and they accept
  a 30% drop.
- v1.9.9: a switch on the investments page ("Ενημέρωση λογαριασμού με την
  αξία") keeps the Degiro account's balance at holdings value +
  Account.csv cash, with one `Αναπροσαρμογή αξίας` transaction per day
  (`lib/models/value_adjustment.dart`); the user asked for it assuming the app
  is master. A YNAB import still replaces these rows.
- v2.0.0: the investments page warns when the latest Account.csv is more
  than 35 days old (the user imports both CSVs once a month).
- v2.0.1: the investments page's settings (value switch and account, target
  allocation, ETF classes) sync between the devices through the new table
  `investment_settings`. The user asked for this ("the account is one").
  The user ran `supabase/schema.sql` (the new table) on 2026-12-15.
- v2.0.2: the projection can be anchored: "Κλείδωμα αρχικής πορείας" on the
  investments page fixes the end date (today + the years) and draws the path
  as it was then in the chart, with a line saying whether the value is ahead
  or behind it. Without it the horizon stays "years from today". Stored in
  the plan setting (synced), no schema change.
- v2.0.3: "Η επόμενη αγορά" in the investments plan card says how many units
  of which funds to buy with a given amount (default the monthly one) to get
  nearest the target mix without selling; the user buys only UCITS funds, so
  funds with a US ISIN are off by default. No schema change.
- v2.0.4: funds to follow without owning them (card under the investments
  table, setting `investment-watch`, synced). They also appear in "Η επόμενη
  αγορά" so a new UCITS fund (e.g. a bond ETF) can be offered before the
  first purchase. Next, as proposed: a price check against wrong quotes, the
  phone view, dividends.
- v2.0.5: "Σύγκριση πορείας" under the funds to follow: they and the held
  funds in euros from the same day, with the change and the worst fall from a
  high, per period. Next, as proposed: a price check against wrong quotes,
  the phone view, dividends.
- v2.0.6 (installed 2026-12-17 with `release_windows.ps1 -NoGitHub`): the practice's expenses go to KYZ_Patients.
  v2.0.7 (installed 2026-12-17): the export also takes the category
  `Φόρος Εισοδήματος` (group Τράπεζες & Εφορία), because the user counts income
  tax as a practice expense (decided 2026-12-17). `ΕΦΚΑ` is NOT one: it is for
  Σάκαλη's flat. ΕΝΦΙΑ and the rest of that group are not exported.
  v2.0.8 (installed 2026-12-17): the file also has an `income` list, the inflows
  whose payee is `ΕΟΠΥΥ` or `ΗΔΙΚΑ` (id, date, payee, memo, cents). KYZ reads the
  month a payment is for from the memo, so keep memos like `Μάιος 2025: ...` or
  `10/2025: ...`; a memo without a month is not counted as income.
  `lib/data/kyz_expense_export.dart` writes the transactions of the category
  group `Ιατρείο - Εκπαίδευση` to `<Dropbox>\FinancialApp\kyz-expenses.json`
  (now and every 5 min, only on the two computers that run KYZ; rewritten
  only when the content changes, no time stamp, so the two computers never
  conflict). Outflow is a positive amount, a refund negative. KYZ_Patients
  reads it (from 2025-01-01) for its net-profit form (`frmNetProfits`); the
  file's format and the group's name must change there too. Splitting yearly
  bills over months is done there (rules per payee with a start date), not
  here. Payee `Στέλλα Σάκαλη` is another flat's rent that sits in the
  group's rent category (27 rows, -12150 EUR); KYZ ignores it by a rule.
  Rule: anything that writes into the real Dropbox (backups, this export) must
  be limited to Windows (`defaultTargetPlatform`), or the widget tests write there.
- v2.0.9 (user's requests): every payee field lists the earlier payees that
  contain what is typed, ignoring case and accents (also when editing an
  existing row or a split); collapsed splits are remembered after closing.
- v2.1.0: editing a collapsed split opens it until Save or Cancel.
- v2.1.1: the all-accounts list has the toolbar of an account page (without
  adding and bank import); View applies to it too, and the account and
  category dropdowns are gone (the search covers both).
- v2.1.2: that page is titled "Όλοι οι λογαριασμοί", with the balance card,
  "Προσθήκη συναλλαγής" (asks for the account) and "Import Τράπεζας". The
  list had no account column yet. The phone remembers its future rows too
  (the desktop already did).
- v2.1.3: that list has a "Λογαριασμός" column (sortable, resizable; empty on a transfer
  shown as one row). Payee
  suggestions appear a second after typing stops (`_PayeeSearch`); Enter
  before that keeps what was typed.
- v2.1.4: the all-accounts list keeps its own column widths. No column may
  be cut off at the right (the user's rule): `fitColumns`
  (`lib/models/column_fit.dart`) squeezes them into the window.
- v2.1.5: right click on a budget category -> "Κινήσεις" opens a floating
  window inside the app (`lib/ui/category_window.dart`) with all its
  transactions, read only (the user's rule), like an account page without the category column; it
  remembers its place, size and column widths (per computer).
- The user stopped using YNAB (2026-12-26): the app is now the master.
- v2.1.6: Make Repeating is offered for reconciled transactions too.
- v2.1.7: scheduled ones that are due (pending) are listed on their account
  too, in the top group, in italic orange (desktop only; the header says how
  many). View's period does not hide them.
- v2.1.8: the phone list has the scheduled ones too (top group, pending in
  italic orange); a tap offers Enter Now, Skip, Edit and Delete.
- v2.1.9: "10$" in a transaction's amount (desktop grid, phone editor, which
  has a $ button) becomes euros at the Yahoo EUR/USD close of the
  transaction's day (`lib/ui/dollar_amount.dart`). Not in scheduled, bank
  import or budget fields; changing the date afterwards does not recompute.
- v2.2.0: `Import Τράπεζας` also reads Viva Wallet's monthly statements
  (`WalletExtrait_*.xls`, HTML; several at once). Movements stay one by one;
  the user wants Viva Cashback and the fees as one row a month each, which
  replaces the hand-made entries of that month (shown in the preview).
  The user keeps the files in `<Dropbox>\MOBILE APP\Desktop2Laptop\VivaWallet`.
- v2.2.2: a Viva import locks (reconciles) what matches the statement and
  what it adds, and lists the period's rows the files do not have.
  The user ran it for all of 2026 (2026-12-26): the account agrees with Viva.
  A later December export updates that month's two rows and locks the rest.
  Viva's amounts are the truth for card purchases (entries made in dollars
  taken as euros were corrected).
- v2.2.3: `Import Τράπεζας` also reads Piraeus' debit card export
  (`Κινήσεις Χρεωστικών Καρτών`, personal and business). Nothing is locked.
  A purchase that looks like an entry with another amount, or like two
  entries, is left unticked with a note. The card export shows the amount
  authorised, not the one debited (Wolt orders come out higher): the bank
  account's statement (`Κινήσεις Λογαριασμών`, with the running balance and
  the same `PO` codes) has the real amounts, and the user's entries agreed
  with it.
- v2.2.4: `Import Τράπεζας` reads Piraeus' bank account statement too
  (`lib/data/account_import.dart`) and corrects the differences, including
  the reconciliation adjustment. Import Business before the personal account
  (an entry of one may move to the other). The user keeps the files in
  `<Dropbox>\MOBILE APP\Desktop2Laptop\Τράπεζες`.
- v2.2.5: money a person sends back is not given a shop as payee by itself.
  The user books such a reimbursement under the shop (and so its category),
  so that the category counts only the user's own purchases; they pick the
  shop in the preview, which fills the category.
- v2.2.6: the account statement corrects an entry that came from the debit
  card's file to the amount debited (same merchant, up to 30%), instead of
  adding the purchase again. For debit cards the account's file is enough.
  The user imported both accounts' statements (29/6 - 28/12/2026) on
  2026-12-26: both reconciled balances equal the bank's. The personal one
  keeps one adjustment (6/11) for a difference older than 29/6; an earlier
  statement would explain it. Card-only imports may still bring the amount
  authorised, so the account statement is the one to trust.
- v2.2.7: an account with no bank data for more than 40 days is marked (the
  user's request). v2.2.8: bank accounts never updated (Εθνική, Alphabank)
  are marked too.
- Windows keeps daily database backups in `<Dropbox>\FinancialApp\backups`.
- The apps update themselves from GitHub releases (since v1.2.2; the
  Windows restart works from v1.2.3). Verified on Windows and on the phone
  (v1.2.2 -> v1.2.4). Releases are public: the repo is public.

- The new phone app is signed in and synced.
- At the user's request, the release keystore and `key.properties` are also
  copied to `<Dropbox>\FinancialApp\signing`. If the key is lost on this
  machine, restore it from there: `release.jks` to
  `%USERPROFILE%\.financialapp\` and `key.properties` to `android\`.

## Next steps (ask the user which to start; do not start without confirmation)

The app has replaced YNAB (no parallel run or cutover is left to do).

1. Receipt photo from the phone camera (attach an image to a transaction).
2. Budgeting: category management (rename, hide, order), budgeting on the
   phone, management of accounts and payees. The user is setting up January
   2027, the first budgeted month.
3. Split editing on the phone.
4. More reports, Undo/Redo (the buttons are there, disabled).
5. Investments: a price check against wrong quotes, dividends, phone view.
