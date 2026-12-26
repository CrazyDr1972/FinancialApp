@AGENTS.md

# FinancialApp — notes for Claude

Personal finance desktop app (Flutter), modelled on YNAB. Primary target is
Windows; Android and Web scaffolding exist. The UI is in Greek (`el_GR`).

## Layout

- `lib/models/` — pure domain code: `Transaction` (UUID `id`, amounts in
  integer cents), `money.dart` (cents helpers, `allocateCents`), `ids.dart`
  (`newId()` UUID v4), `account_type.dart` (`classifyAccount`),
  `NetWorthPoint`.
- `lib/data/ynab_import.dart` — YNAB ZIP/`Register.csv` parsing.
- `lib/data/viva_import.dart` — Viva Wallet statements, planned into the
  bank import preview. Lines match rows already there (also KYZ's, whose
  `bankRef` is kept), two patients paid together, and card purchases entered
  with another amount (dollars), which take the statement's. Unknown sales are
  unticked (KYZ brings them). Cashback and fees: a row a month
  (`viva-cashback:`/`viva-fees:yyyyMM`) replacing hand-made ones; a hand-made
  fee lump's part for an uncovered earlier month stays as that month's row.
- `lib/data/account_import.dart` — Piraeus bank account statements
  (`Κινήσεις Λογαριασμών`, `Import Τράπεζας`): matches rows by amount (bank
  dates are later than purchases; two rows can be one line), adds what is
  missing, fixes amounts and the account of an entry, offers to delete what
  the bank lacks (unticked), locks what it confirms and changes the period's
  reconciliation adjustment so the balance is the bank's. Returned transfers
  are left out. References are `acct:…`, which the card import ignores.
  An entry from the debit card's file (the authorised amount) takes the
  debited one and keeps its reference.
- `lib/models/bank_freshness.dart` — accounts with no bank data for over 40
  days, and bank accounts (by name) that never had any, are marked (sidebar
  icon, label on the account page). The date each file goes up to is the synced setting
  `bank-update:<account>` (table `investment_settings`), else the latest row
  with a bank reference.
- `lib/data/kyz_import.dart` — patient payments from the KYZ_Patients
  program's SQL Server database (read only): one inflow per visit, one per
  pharmacy payment date; ids from the visit's `SyncId`, so both computers
  agree. `bankRef` is `kyz:<modified>:<cents>:<content>` (a pharmacy's also
  lists its visits), so only changes made there update a row, and a row
  deleted here is not brought back. KYZ deletes visits for good: they are
  read from its `SyncChanges` log. A row removed for that reason is marked
  `kyz-removed`, so it can return. Run by the page every 2 minutes where
  `KyzSqlSource.forThisComputer()` is not null. Its rows get a green flag
  (rows from before that were flagged once, meta `kyz-flagged`).
- `lib/data/sync.dart` — `SyncEngine` and the `SyncRemote` interface;
  `lib/data/supabase_sync.dart` — Supabase remote and `SyncService`
  (sign-in, status). `supabase/schema.sql` — server tables, run once.
- `lib/main.dart` — entry point, app theme and imports. The UI lives in
  `lib/ui/*.dart` as `part` files of this library, so private `_Widget`
  classes are shared across them (part files cannot have imports; add them
  to `main.dart`).
- `lib/ui/home_page.dart` — `FinanceHomePage` state: data, editing, pages.
- `lib/ui/transaction_grid.dart` / `transaction_row.dart` — the lazy
  transaction grid (`_TransactionTable`, `_GridRow`) and row cells/editors.
- `lib/ui/navigation.dart`, `reports.dart`, `common_widgets.dart`.
- Windows close button: hides the window (`onWindowClose`), the app keeps
  syncing; "Έξοδος" in the sidebar ends it. `windows/runner/single_instance.cpp`
  makes a second start show the running window (debug builds are kept apart).
- `lib/ui/view_options.dart` + `lib/models/view_options.dart` — the View
  button of the transaction lists (period, reconciled, running balance, flags,
  images, memo; stored per computer as `account-view-options`). It filters
  only what the list shows: balances always count the whole account.
- Budgeting (roadmap 4): `lib/models/budget.dart` computes YNAB's envelopes
  from the transactions (`computeBudget`), `lib/ui/budget.dart` shows them
  (section 4). Fresh start `budgetStart` = January 2027: the cash then is
  Ready to Assign; earlier months show activity only. Liquid and card
  accounts are on budget, investment/asset/loan ones never, inactive ones if
  categorised; cards are `AccountType.creditCard` ones, each with a payment
  category. The app's transfers carry `Category not needed`
  (`noCategoryName`), which is no category; YNAB's export leaves it empty, so
  check budget logic against the app's database too. Activity and
  available of YNAB's `Plan.csv` matched for normal categories (2026); card
  payment categories differed in overspent months (loan category with
  charges and returns on different cards). Rows: only categories with assigned, activity or available; the
  "+" of a group header adds others (`_shownBudgetRows`, not stored) or a new
  one. Amounts are typed in the page
  (`parseAssignment`, Enter goes down) or moved from the Available chip;
  table `budget_entries`, keyed by month and `Group: Name` label (renaming a
  category must move its rows). A server without that table is skipped
  (`MissingTableException`). A YNAB import never touches the budget.
- Targets and Auto-Assign: `lib/models/targets.dart` (rules checked against
  YNAB: underfunded is the larger of overspending and what the target asks;
  dated targets are shared over the months left; averages cover up to 12
  earlier months from the first with an amount, rounded half up, without
  card payments for spending), `lib/ui/budget_panel.dart` (side panel from
  1000px of page width, else a dialog). One target per category label, table
  `category_targets` (optional in sync, like `budget_entries`). Covering a
  card purchase funds the payment category, so Underfunded recomputes the
  budget before covering the cards. Changes to many categories are confirmed.
- Investments (section 5, desktop sidebar; `lib/ui/investments.dart`):
  trades come from Degiro's `Transactions.csv`
  (`lib/data/degiro_import.dart`, read by column position; ids from the row
  content, so importing again only adds). `lib/models/portfolio.dart`:
  average-cost holdings and the value history in euros. As Degiro does, the
  cost leaves out transaction fees (`fee_cents`), and a same-day sale and
  purchase (change of listing) applies the sale first. `Account.csv` (same
  import button, told apart by its 12 columns) gives deposits, distributions,
  withheld tax, account fees and the cash (`investment_cash`); Degiro's total
  P/L is value + cash - deposits, and per security unrealised + sales +
  distributions net of tax + fees. Foreign amounts take the statement's next
  exchange rate. Descriptions are matched in Greek and English. The page's
  help (`lib/ui/investments_help.dart`) explains the import and every figure:
  keep it true when either changes. `lib/data/quotes.dart`:
  daily prices from Yahoo Finance's chart service (unofficial) and the ticker
  from the ISIN via OpenFIGI, accepted only if its currency and price match
  the latest trade; the user can type another. Price histories are cached in
  meta, per device. Tables `investment_securities`, `investment_trades`
  (optional in sync). A YNAB import never touches them. Split-adjusted
  prices with unadjusted quantities would be wrong (not handled).
  Value into the account (v1.9.9, `lib/models/value_adjustment.dart`): when
  the switch is on (setting `investment-value-on` / `investment-value-account`,
  see below) each price refresh adds or
  replaces one transaction a day (id from account + day, payee
  `Αναπροσαρμογή αξίας`, no category) so the account equals value + cash; it
  does nothing without every price and the cash, and asks first when the
  change is over 15% (`_applyInvestmentValue` in the home page). Holdings are
  personal data: never put them in tests or docs.
  Target allocation and projection (v1.9.8): `lib/models/allocation.dart`
  (stocks/bonds guessed from the fund's name, `AllocationGap`, `project`,
  `planPurchase`: next purchase = amount split between the classes to get
  nearest the target without selling, then whole units of the funds the user
  buys, lowest value first; followed funds (`lib/ui/watchlist.dart`, `lib/models/watchlist.dart`,
  setting `investment-watch`, JSON list, checked by fetching a price when
  added) join it with value 0 and the class the user gave; `compareFunds`
  (`lib/models/comparison.dart`) draws their path against the held funds in
  euros from one day (index 100, worst fall from a high); setting
  `investment-buy` ISIN -> bool, default
  every fund but US ISINs, i.e. non-UCITS),
  `lib/ui/investment_plan.dart` (card under the table). The page's settings
  (`investment-value-on`, `investment-value-account`, `investment-plan`, the
  per-ETF class override `investment-classes`; the plan may hold a fixed path
  `baseline`, `FixedPath` in `lib/models/allocation.dart`: date, start value,
  monthly, return, years; its end date is fixed and the projection runs to it,
  the chart and a status line compare it with today's value) are rows of the synced table
  `investment_settings` (v2.0.1; optional in sync, key -> JSON/text, last
  writer wins); values a computer kept in SharedPreferences are handed to the
  table once, when it has none. Scenarios are the mix's
  return -2 / +1.5 points; every figure is an assumption, the help says so.
- `lib/ui/new_category.dart` — "Νέα κατηγορία" in the category pickers
  (grid, new transaction, Categorize menu, phone, bank import, scheduled).
  Categories of YNAB's `Hidden Categories` group are in no list, and the bank
  import does not suggest them. A new category is stored at once
  (`addCategory`); `loadCategories` lists it before any transaction uses it,
  and hides one left only on deleted rows (renamed in YNAB).
- `lib/ui/scheduled.dart` + `lib/models/scheduled_transaction.dart` — scheduled
  / recurring transactions (section 3). Entering one creates the real
  transaction(s) with ids derived from the schedule id and date
  (`occurrenceId`), so two devices entering the same occurrence agree. The
  `scheduled_transactions` table syncs like the others; its SQL is in
  `supabase/schema.sql` and must be run before devices with this version sync.
- `lib/ui/mobile.dart` — phone layout (width < `_compactWidth`): day-grouped
  transaction list, full-screen editor (saves through `_saveInlineEdit`, so
  transfers behave as on the desktop), read-only split sheet. Duplicate
  (`_duplicateTransaction`, shared with the desktop's right-click menu) from
  a long press, the editor's copy button or the split sheet. The long press
  and the split sheet also offer Enter Now (future rows) and Make Repeating.
- Split transactions: each part is a `Transaction` with a shared `splitId`
  (`lib/models/split_groups.dart`); grouping never depends on the memo, which
  may differ per part, and parts carry no `Split (i/n)` prefix. YNAB's prefix
  is only read to group an import (`groupImportedSplits`, ids computed before
  the prefix is dropped by `stripSplitPrefixes`); rows without an id or with a
  prefix (older data, older apps) are fixed when loaded
  (`assignMissingSplitIds`).
- `test/` — unit tests for models and import (synthetic data only) plus a
  widget smoke test that loads the private seed register.
- `tool/release_windows.ps1` — builds Windows release, refreshes the desktop
  shortcut, publishes the build (without the private seed) to
  `<Dropbox>\FinancialApp` and launches the exe (`-NoPublish` skips Dropbox).
- `tool/release_android.ps1` — builds the release APKs (split per ABI),
  copies the arm64 one to `<Dropbox>\FinancialApp\android` and installs it
  on a phone connected by USB. App id `com.financialapp.personal`. Signed
  with the release key named in `android/key.properties` (git-ignored; the
  key is in `%USERPROFILE%\.financialapp\release.jks`). Without that key
  updates cannot be installed over the phone's app.
- `tool/start_financial_app.ps1` — launcher for the other Windows machines,
  run from the Dropbox folder: copies the newest complete build (checked
  against the file list in `latest.txt`) to `%LOCALAPPDATA%\FinancialApp\app`
  and starts it. `-Install` creates the desktop shortcut. Keep it UTF-8 with
  BOM (Windows PowerShell 5.1).
- `data/private/register.csv` — private seed data, bundled as an asset for
  Windows only (`platforms: [windows]`; `FinancialApp.loadSeed`), git-ignored. Never commit financial data (`*.csv`, `*.zip`, `*.db`, …).

## Data flow

- Source of truth is a local SQLite database (drift, `lib/data/database.dart`,
  file `financial_app.sqlite` in the app support dir, on Windows under
  `%APPDATA%`). Tables: accounts, category groups, categories, payees,
  transactions, transaction images, meta. Synced tables have UUID `id`,
  `updatedAt` (ms) and a soft-delete `deleted` flag.
- `FinanceRepository` maps rows to/from the name-based `Transaction` model,
  creating entities on first use. After editing `database.dart` run
  `dart run build_runner build` and bump `schemaVersion` with a migration.
- The page keeps an in-memory list; every change goes through
  `_mutateTransactions`, which diffs old/new lists and queues the writes
  (`_persistChanges`/`_enqueueWrite`). Never mutate the list another way.
- YNAB import (`lib/data/ynab_import.dart`): Register.csv from the ZIP.
  Until cutover YNAB is master: an import replaces all local data, after a
  warning if `countLocalChanges()` > 0. Older exports are rejected; the
  export date comes from the ZIP name, else an entry name, else the
  Register.csv modification time. With none the user confirms, and the stored
  date is cleared.
  Import ids are content-based (`importIds`: account, date, amounts, payee,
  category, memo, plus an occurrence number; not cleared/flag), so an
  unchanged row keeps its id and `replaceAll` writes only differences and
  soft-deletes missing rows. Entity ids are `stableId(name)` (UUID v5), so
  devices agree on them. Images of deleted rows move to a new row by an
  exact key (account, date, amounts, payee, category, memo), then a loose
  key (without category/memo) only when one candidate is left.
- Sync (`SyncEngine`): every local write sets the row's `dirty` flag; a
  sync pushes dirty rows (clearing the flag only if `updated_at` is
  unchanged), then pulls rows with `seq` above a per-table cursor (meta
  `sync-cursor:<table>`). Last writer wins per row by `updated_at`, on the
  server (trigger) and locally (a dirty row yields only to a newer one).
  Image bytes go to the private Storage bucket `images`
  (`<user id>/<transaction id>`), uploaded before their `transaction_images`
  row; a pull downloads only images whose row wins. The page syncs at start, every 2 minutes and
  3 s after a change, and reloads the list when rows arrive (deferred while
  editing), and again whenever the app returns to the foreground; the
  phone list has pull-to-refresh. A device's first sync asks to replace or merge when both sides
  have data. Before the first sync an import deletes missing rows outright.
- Updates (`lib/data/updater.dart`, `lib/ui/updates.dart`): at start,
  every 6 hours and on resume, the app reads the latest GitHub release of
  the (public) repo and downloads `FinancialApp-v<ver>-windows.zip` or
  `FinancialApp-v<ver>.apk` when newer (size + SHA-256 checked), then offers
  it. Windows: a PowerShell script started through `Start-Process` (a
  detached `Process.start` of PowerShell does not run) waits for the app to
  exit, copies the files over it and restarts it; skipped for builds under
  `build\windows\` (the desktop). Android: `MainActivity.kt` opens the
  installer through a FileProvider, after asking for the install permission.
  The release scripts publish the release with `tool/github_release.ps1`
  (`-NoGitHub` skips it); never attach personal data.
- Backups (`lib/data/backup.dart`, Windows only): at most daily, a
  `VACUUM INTO` copy to `<Dropbox>\FinancialApp\backups`, named per
  computer, newest 14 kept.
- First run with an empty database migrates the legacy
  `imported-register-csv` preference, or the bundled seed, into the database.
- UI state (window geometry, sidebar/column widths, sort, collapsed groups
  and splits) is persisted in `SharedPreferences`.
- Payee fields all filter with `matchingPayees` (`lib/main.dart`): anywhere in
  the name, ignoring case and Greek accents.
- Tests open `AppDatabase(NativeDatabase.memory())` via
  `FinancialApp(openDatabase: ...)`.

## Roadmap

Goal: replace YNAB on 3 devices (Windows desktop, Windows laptop, Android
phone) that are rarely online together. Offline-first: local SQLite (drift)
per device, changes synced through Supabase.

1. Foundations — UUIDs + cents, split `main.dart`, tests (done).
2. Local SQLite database (drift) with account/category/payee entities;
   edits survive restarts (done). Until cutover YNAB stays master: Import ZIP
   replaces local data, warning first if local changes would be lost.
3. Sync via Supabase (done for data and images; last writer wins per row).
4. Budgeting (monthly assignments, Ready to Assign, rollover, targets).
5. Mobile layout (in progress: transaction list and editor done; split
   editing and budgeting screens to come).
6. Scheduled transactions, reconciliation, reports, bank CSV import.
7. Parallel run with YNAB, then cutover.

## Model rules

- Money is `int` cents (`outflowCents`, `inflowCents`, `netCents`). Do all
  arithmetic in cents; the `double` getters are for display only. Use
  `toCents`/`fromCents` at UI boundaries.
- `Transaction` equality is by `id`. `copyWith` keeps the id (an edit is the
  same transaction); pass `id: newId()` when creating a new transaction from
  an existing one (duplicate, new split part).

## Commands

```text
flutter pub get
flutter run -d windows
flutter analyze
flutter test
pwsh tool/release_windows.ps1   # release build + desktop shortcut
```

## Conventions

- Every commit so far bumps the version: `appVersion` in `lib/main.dart`,
  `version:` in `pubspec.yaml` (also increment the `+build` number) and the
  defaults in `tool/release_windows.ps1` and `tool/release_android.ps1`. Follow the rollover rule in
  AGENTS.md.
- User-facing strings are Greek; amounts use thousands separators and
  right alignment, matching YNAB's look.
- Commit messages: short imperative English sentence.
