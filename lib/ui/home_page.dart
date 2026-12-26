part of '../main.dart';

class FinanceHomePage extends StatefulWidget {
  const FinanceHomePage({
    super.key,
    required this.openDatabase,
    this.loadSeed = false,
    this.checkUpdates = false,
    this.kyzSource,
    this.fetchQuotes = fetchOverHttp,
  });

  final QuoteFetch fetchQuotes;

  /// Opens the local database (an in-memory one in tests).
  final AppDatabase Function() openDatabase;
  final bool loadSeed;
  final bool checkUpdates;
  final KyzSource? kyzSource;

  @override
  State<FinanceHomePage> createState() => _FinanceHomePageState();
}

class _FinanceHomePageState extends State<FinanceHomePage>
    with WindowListener, WidgetsBindingObserver {
  final _currency = NumberFormat.currency(locale: 'el_GR', symbol: '€');
  final _dateFormat = DateFormat('dd/MM/yyyy');
  final _searchController = TextEditingController();
  // The transaction list is immutable: every change assigns a new list via
  // the setter, which bumps [_dataRevision] so cached derived data
  // (balances, categories, filtered rows, ...) is recomputed only then.
  List<Transaction> _transactionsData = const [];

  /// Categories stored in the database, some not on any transaction yet.
  List<String> _storedCategories = const [];
  int _dataRevision = 0;
  List<ScheduledTransaction> _scheduled = const [];
  final Map<String, (List<Object?>, Object?)> _memoCache = {};
  int _section = 0;
  String? _selectedAccount;
  bool _loading = false;
  String? _error;
  int _reportMode = 1; // Net Worth
  /// The month the budget page shows; until chosen, the current one, or the
  /// first budgeted one while that is still ahead.
  DateTime? _budgetMonth;
  final Set<String> _collapsedBudgetGroups = {};
  Map<DateTime, Map<String, int>> _assigned = const {};
  Map<String, CategoryTarget> _targets = const {};
  int _budgetRevision = 0;

  /// Rows added to a month's budget page that have no money yet (this run).
  final Map<DateTime, Set<String>> _shownBudgetRows = {};
  int? _hoveredNetWorthIndex;
  final Set<AccountType> _collapsedGroups = {};
  bool _futureTransactionsCollapsed = false;
  static const _defaultColumnWidths = <double>[
    34, 34, 120, 220, 180, 220, 110, 110, 90, 170, //
  ];
  List<double> _columnWidths = _defaultColumnWidths;
  List<double> _allColumnWidths = _defaultColumnWidths;

  /// The width the grid has on screen (set while building).
  double _gridRoom = double.infinity;

  /// What the account pages show (the View button).
  ViewOptions _view = const ViewOptions();
  final Set<Transaction> _selectedTransactions = {};
  final Map<Transaction, Uint8List> _transactionImages = {};
  Transaction? _editingOriginal;
  Transaction? _editingDraft;
  List<Transaction>? _editingSplitDraft;
  List<Transaction>? _editingSplitOriginal;
  String? _editingSplitKey;
  bool _isCreatingTransaction = false;
  // Bumped when a field of the edited draft is set from outside its editor.
  int _editVersion = 0;
  final Set<String> _collapsedSplits = {};
  int _transactionSortColumn = 0;
  bool _transactionSortAscending = false;
  double _sidebarWidth = 300;
  Timer? _windowSaveTimer;
  FinanceRepository? _repository;
  Future<void> _pendingWrite = Future.value();
  SyncService? _syncService;
  Timer? _syncTimer;
  Timer? _backupTimer;
  Timer? _kyzTimer;
  Timer? _kyzExpenseTimer;
  bool _kyzRunning = false;
  bool _kyzErrorShown = false;
  Timer? _syncSoon;
  // Data arrived from another device while a row was being edited; the list
  // is reloaded once the edit ends.
  bool _reloadPending = false;
  // Automatic updates (ui/updates.dart).
  AppUpdater? _updater;
  Directory? _updateInstallFolder;
  Timer? _updateTimer;
  DateTime? _lastUpdateCheck;
  bool _updateBusy = false;
  String? _declinedUpdate;
  File? _updateAwaitingPermission;

  @override
  void initState() {
    super.initState();
    _rateFetch = widget.fetchQuotes;
    _loading = true;
    _loadData();
    _loadCollapsedGroups();
    _loadSidebarWidth();
    _loadColumnWidths();
    _loadTransactionSort();
    _loadViewOptions();
    _loadCollapsedBudgetGroups();
    _loadCollapsedSplits();
    _loadCategoryWindow();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    WidgetsBinding.instance.addObserver(this);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      windowManager.addListener(this);
      // The close button only hides the window (see onWindowClose).
      unawaited(windowManager.setPreventClose(true).catchError((_) {}));
    }
    _startUpdateChecks();
  }

  Future<void> _loadSidebarWidth() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final width = preferences.getDouble('sidebar-width');
      if (!mounted || width == null) return;
      setState(() => _sidebarWidth = width.clamp(220, 420));
    } catch (_) {}
  }

  Future<void> _setSidebarWidth(double width) async {
    final clamped = width.clamp(220, 420).toDouble();
    setState(() => _sidebarWidth = clamped);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setDouble('sidebar-width', clamped);
  }

  Future<void> _loadColumnWidths() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      List<double>? saved(String key) {
        final values = preferences.getStringList(key);
        // Widths saved before the account column keep its default.
        if (values == null || values.length < 9) return null;
        if (values.length > _defaultColumnWidths.length) return null;
        return [
          ...values.map(double.parse),
          ..._defaultColumnWidths.skip(values.length),
        ];
      }

      final account = saved(_accountWidthsKey);
      // The list of all the accounts starts from the accounts' widths.
      final all = saved(_allWidthsKey) ?? account;
      if (!mounted) return;
      setState(() {
        if (account != null) _columnWidths = account;
        if (all != null) _allColumnWidths = all;
      });
    } catch (_) {}
  }

  static const _accountWidthsKey = 'transaction-column-widths';
  static const _allWidthsKey = 'all-accounts-column-widths';

  /// Columns left out of the grid: by View, and the account column of an
  /// account's own page.
  Set<int> get _skippedColumns => {
    ..._hiddenColumns,
    if (_selectedAccount != null) _kAccountColumn,
  };

  /// The widths the grid is drawn with: the stored ones of this kind of list,
  /// squeezed when the window is too narrow for them.
  List<double> get _shownColumnWidths =>
      _fitted(_selectedAccount == null ? _allColumnWidths : _columnWidths);

  List<double> _fitted(List<double> widths, {int? keep}) {
    final skipped = _skippedColumns;
    // Everything of a row that is not a column: margins, checkbox, gaps and
    // the running balance.
    var rest = _gridWidth(
      widths,
      hidden: _hiddenColumns,
      balance: _runningBalances != null,
      account: _selectedAccount == null,
    );
    for (var index = 0; index < widths.length; index++) {
      if (!skipped.contains(index)) rest -= widths[index];
    }
    return fitColumns(widths, _gridRoom - rest, skipped: skipped, keep: keep);
  }

  Future<void> _setColumnWidth(int index, double width) async {
    final all = _selectedAccount == null;
    final changed = [..._shownColumnWidths];
    final minimum = index < 2 ? 34.0 : 80.0;
    changed[index] = width.clamp(minimum, 420).toDouble();
    // What it gains is taken from the other columns when there is no room.
    final widths = _fitted(changed, keep: index);
    setState(() => all ? _allColumnWidths = widths : _columnWidths = widths);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      all ? _allWidthsKey : _accountWidthsKey,
      widths.map((value) => value.toString()).toList(),
    );
  }

  Future<void> _loadTransactionSort() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final column = preferences.getInt('transaction-sort-column-3');
      final ascending = preferences.getBool('transaction-sort-ascending');
      if (!mounted || column == null || ascending == null) return;
      if (column < 0 || column > _kAccountColumn) return;
      setState(() {
        _transactionSortColumn = column;
        _transactionSortAscending = ascending;
      });
    } catch (_) {}
  }

  Future<void> _loadViewOptions() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getString('account-view-options');
      if (!mounted || saved == null) return;
      final view = ViewOptions.fromJson(
        (jsonDecode(saved) as Map).cast<String, Object?>(),
      );
      setState(() => _view = view);
    } catch (_) {}
  }

  Future<void> _openViewOptions(String? account) async {
    if (_editingDraft != null) {
      // The new options could take the edited row off the screen.
      if (_isEditDirty) {
        _showMessage('Υπάρχουν αλλαγές που δεν αποθηκεύτηκαν: Save ή Cancel.');
        return;
      }
      _cancelInlineEdit();
    }
    final years = [
      DateTime.now().year,
      for (final item in _transactions)
        if (account == null || item.account == account) item.date.year,
    ];
    final view = await showDialog<ViewOptions>(
      context: context,
      builder: (context) => _ViewOptionsDialog(
        initial: _view,
        firstYear: years.reduce(math.min),
        lastYear: years.reduce(math.max),
        onResetColumnWidths: _resetColumnWidths,
        offersBalance: account != null,
      ),
    );
    if (view == null || !mounted) return;
    setState(() {
      _view = view;
      // Rows that are no longer shown must not stay selected.
      _selectedTransactions.clear();
    });
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      'account-view-options',
      jsonEncode(view.toJson()),
    );
  }

  Future<void> _resetColumnWidths() async {
    final all = _selectedAccount == null;
    setState(
      () => all
          ? _allColumnWidths = _defaultColumnWidths
          : _columnWidths = _defaultColumnWidths,
    );
    final preferences = await SharedPreferences.getInstance();
    // Removing the stored ones would give all the accounts the accounts'.
    await preferences.setStringList(all ? _allWidthsKey : _accountWidthsKey, [
      for (final width in _defaultColumnWidths) '$width',
    ]);
  }

  /// The grid columns the lists leave out.
  Set<int> get _hiddenColumns => {
    if (!_view.showFlags) 0,
    if (!_view.showImages) 1,
    if (!_view.showMemo) 5,
  };

  /// The balance after each row of the open account, when View asks for it.
  Map<String, int>? get _runningBalances {
    final account = _selectedAccount;
    if (account == null || !_view.showBalance) return null;
    return _memo(
      '_runningBalances',
      [..._dataDeps, account],
      () => runningBalances([
        for (final item in _transactions)
          if (item.account == account) item,
      ]),
    );
  }

  Future<void> _pickTransactionImage(Transaction transaction) async {
    final result = await FilePicker.pickFiles(type: FileType.image);
    final bytes = result.isEmpty ? null : await result.single.readAsBytes();
    if (bytes == null || !mounted) return;
    setState(() => _transactionImages[transaction] = bytes);
    final repository = _repository;
    if (repository != null) {
      _enqueueWrite(() => repository.saveImage(transaction.id, bytes));
    }
  }

  /// Removes [transaction]'s image after the user confirms; returns whether
  /// it was removed.
  Future<bool> _removeTransactionImage(Transaction transaction) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Διαγραφή εικόνας'),
        content: const Text('Να διαγραφεί η εικόνα αυτής της συναλλαγής;'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Άκυρο'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Διαγραφή'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return false;
    setState(() => _transactionImages.remove(transaction));
    final repository = _repository;
    if (repository != null) {
      _enqueueWrite(() => repository.deleteImage(transaction.id));
    }
    return true;
  }

  void _scheduleWindowSave() {
    _windowSaveTimer?.cancel();
    _windowSaveTimer = Timer(
      const Duration(milliseconds: 400),
      _saveWindowGeometry,
    );
  }

  Future<void> _saveWindowGeometry() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    try {
      final size = await windowManager.getSize();
      final position = await windowManager.getPosition();
      final preferences = await SharedPreferences.getInstance();
      await preferences.setDouble('window-width', size.width);
      await preferences.setDouble('window-height', size.height);
      await preferences.setDouble('window-x', position.dx);
      await preferences.setDouble('window-y', position.dy);
    } catch (_) {}
  }

  @override
  void onWindowResized() => _scheduleWindowSave();

  @override
  void onWindowMoved() => _scheduleWindowSave();

  @override
  void onWindowClose() => _hideWindow();

  /// The app goes on running (and syncing) out of sight; starting it again
  /// brings the window back (windows/runner/single_instance.cpp).
  Future<void> _hideWindow() async {
    await _saveWindowGeometry();
    await windowManager.hide();
  }

  Future<void> _quitApp() async {
    await _pendingWrite;
    await _saveWindowGeometry();
    await _closeAndExit();
  }

  Future<void> _closeAndExit() async {
    final repository = _repository;
    _repository = null;
    try {
      await repository?.close();
    } catch (_) {}
    exit(0);
  }

  Future<void> _loadCollapsedGroups() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        for (final type in accountTypeOrder) {
          if (preferences.getBool('account-group-collapsed-${type.name}') ??
              false) {
            _collapsedGroups.add(type);
          }
        }
        _futureTransactionsCollapsed =
            preferences.getBool('future-transactions-collapsed') ?? false;
        _futureExpanded =
            preferences.getBool('mobile-future-expanded') ?? false;
      });
    } catch (_) {
      // Persistence is optional in test runners without native plugins.
    }
  }

  Future<void> _setGroupCollapsed(AccountType type, bool collapsed) async {
    setState(() {
      if (collapsed) {
        _collapsedGroups.add(type);
      } else {
        _collapsedGroups.remove(type);
      }
    });
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(
      'account-group-collapsed-${type.name}',
      collapsed,
    );
  }

  Future<void> _loadCollapsedSplits() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final keys = preferences.getStringList('collapsed-splits');
      if (keys == null || !mounted) return;
      setState(() => _collapsedSplits.addAll(keys));
    } catch (_) {
      // Without stored preferences the splits start expanded.
    }
  }

  Future<void> _saveCollapsedSplits() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setStringList(
        'collapsed-splits',
        _collapsedSplits.toList(),
      );
    } catch (_) {
      // Only remembering it for next time fails.
    }
  }

  Future<void> _setFutureTransactionsCollapsed(bool collapsed) async {
    setState(() => _futureTransactionsCollapsed = collapsed);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('future-transactions-collapsed', collapsed);
  }

  /// The phone's future rows, which start closed.
  Future<void> _toggleMobileFuture() async {
    setState(() => _futureExpanded = !_futureExpanded);
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool('mobile-future-expanded', _futureExpanded);
    } catch (_) {}
  }

  @override
  void dispose() {
    _windowSaveTimer?.cancel();
    _syncTimer?.cancel();
    _syncSoon?.cancel();
    _backupTimer?.cancel();
    _kyzTimer?.cancel();
    _kyzExpenseTimer?.cancel();
    _updateTimer?.cancel();
    _syncService?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      windowManager.removeListener(this);
    }
    _searchController.dispose();
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    final repository = _repository;
    if (repository != null) {
      _pendingWrite.whenComplete(repository.close);
    }
    super.dispose();
  }

  List<Transaction> get _transactions => _transactionsData;

  // Cached views of the data; recomputed only when their inputs change.
  List<String> get _accounts => _memo('_accounts', _dataDeps, _computeAccounts);

  List<String> get _categories =>
      _memo('_categories', _dataDeps, _computeCategories);

  List<String> get _payees => _memo('_payees', _dataDeps, _computePayees);

  Set<String> get _splitKeys =>
      _memo('_splitKeys', _dataDeps, _computeSplitKeys);

  double get _totalInflow =>
      _memo('_totalInflow', _dataDeps, _computeTotalInflow);

  double get _totalOutflow =>
      _memo('_totalOutflow', _dataDeps, _computeTotalOutflow);

  Map<String, double> get _accountBalances =>
      _memo('_accountBalances', _dataDeps, _computeAccountBalances);

  Map<AccountType, List<MapEntry<String, double>>> get _groupedBalances =>
      _memo('_groupedBalances', _dataDeps, _computeGroupedBalances);

  Map<String, double> get _categoryOutflows =>
      _memo('_categoryOutflows', _dataDeps, _computeCategoryOutflows);

  List<NetWorthPoint> get _netWorthPoints =>
      _memo('_netWorthPoints', _dataDeps, _computeNetWorthPoints);

  List<Transaction> get _filteredTransactions =>
      _memo('_filteredTransactions', [
        ..._dataDeps,
        _searchController.text,
        _selectedAccount,
        _transactionSortColumn,
        _transactionSortAscending,
      ], _computeFilteredTransactions);

  set _transactions(List<Transaction> value) {
    _transactionsData = List.unmodifiable(value);
    _dataRevision++;
  }

  /// Applies [change] to a copy of the transactions and stores the result.
  void _mutateTransactions(void Function(List<Transaction> list) change) {
    final before = _transactionsData;
    final list = [...before];
    change(list);
    _transactions = list;
    _persistChanges(before, list);
  }

  /// Returns the cached value for [key] while [deps] are unchanged.
  T _memo<T>(String key, List<Object?> deps, T Function() compute) {
    final cached = _memoCache[key];
    if (cached != null && listEquals(cached.$1, deps)) return cached.$2 as T;
    final value = compute();
    _memoCache[key] = (deps, value);
    return value;
  }

  /// Balances exclude future-dated rows, so cached data also depends on today.
  List<Object?> get _dataDeps {
    final now = DateTime.now();
    return [_dataRevision, now.year, now.month, now.day];
  }

  List<String> _computeAccounts() =>
      _transactions.map((t) => t.account).toSet().toList()..sort();

  /// Accounts offered for transfers and new entries: inactive ones are left
  /// out, except [keep] (the account an edited item already belongs to).
  List<String> _activeAccounts([String? keep]) => [
    for (final account in _accounts)
      if (account == keep || classifyAccount(account) != AccountType.inactive)
        account,
  ];

  List<String> _computeCategories() =>
      {
            ..._storedCategories,
            ..._transactions.map(
              (t) => t.categoryGroup.isEmpty
                  ? t.category
                  : '${t.categoryGroup}: ${t.category}',
            ),
          }
          .where(
            (value) => value.trim().isNotEmpty && !_isHiddenCategory(value),
          )
          .toList()
        ..sort();

  /// See [_CreateCategory].
  Future<String?> _createCategory(String name, String group) async {
    final groups = {
      for (final label in _categories)
        if (label.contains(':')) label.substring(0, label.indexOf(':')).trim(),
    }..remove('Inflow');
    final label = await showDialog<String>(
      context: context,
      builder: (context) => _NewCategoryDialog(
        groups: groups.isEmpty ? const ['Γενικά'] : (groups.toList()..sort()),
        name: name,
        group: group,
      ),
    );
    if (label == null || !mounted) return null;
    _storeCategory(label);
    return label;
  }

  /// Keeps the category of a `Group: Name` label, if it is a new one.
  void _storeCategory(String label) {
    if (_categories.contains(label)) return;
    setState(() {
      _storedCategories = [..._storedCategories, label];
      _dataRevision++;
    });
    final repository = _repository;
    if (repository != null) {
      final separator = label.indexOf(':');
      _enqueueWrite(
        () => repository.addCategory(
          label.substring(0, separator),
          label.substring(separator + 1).trim(),
        ),
      );
    }
  }

  List<String> _computePayees() =>
      _transactions
          .map((transaction) => transaction.payee.trim())
          .where((payee) => payee.isNotEmpty)
          .where((payee) {
            final match = _transferPayee.firstMatch(payee);
            return match == null ||
                classifyAccount(match.group(1)!.trim()) != AccountType.inactive;
          })
          .toSet()
          .toList()
        ..sort(
          (first, second) =>
              first.toLowerCase().compareTo(second.toLowerCase()),
        );

  List<Transaction> _computeFilteredTransactions() {
    final query = _searchController.text.trim().toLowerCase();
    final filtered = _transactions.where((transaction) {
      final category = transaction.categoryGroup.isEmpty
          ? transaction.category
          : '${transaction.categoryGroup}: ${transaction.category}';
      final matchesSearch =
          query.isEmpty ||
          '${transaction.payee} ${transaction.memo} $category ${transaction.account}'
              .toLowerCase()
              .contains(query);
      final matchesAccount =
          _selectedAccount == null || transaction.account == _selectedAccount;
      return matchesSearch && matchesAccount;
    }).toList();
    _addMissingSplitParts(filtered);
    // Rows of one date keep a fixed order (the running balance follows it).
    final position = {
      for (final (index, item) in _transactions.indexed) item.id: index,
    };
    _sortAsChosen(filtered, position);
    return filtered;
  }

  /// The order picked on the column headers; [position] is each id's place in
  /// the data.
  void _sortAsChosen(List<Transaction> list, Map<String, int> position) {
    list.sort((first, second) {
      var comparison = _compareTransactions(
        first,
        second,
        _transactionSortColumn,
      );
      if (comparison == 0 && _transactionSortColumn == 2) {
        comparison = position[second.id]!.compareTo(position[first.id]!);
      }
      return _transactionSortAscending ? comparison : -comparison;
    });
  }

  /// A filter that matches one part of a split shows the whole split, so it
  /// is displayed (and duplicated, deleted) as one transaction.
  void _addMissingSplitParts(List<Transaction> filtered) {
    final splitKeys = _splitKeys;
    final matched = filtered
        .map(_splitKeyOf)
        .where((key) => key != null && splitKeys.contains(key))
        .toSet();
    if (matched.isEmpty) return;
    final present = filtered.toSet();
    for (final transaction in _transactions) {
      if (present.contains(transaction)) continue;
      final key = _splitKeyOf(transaction);
      if (key != null && matched.contains(key)) filtered.add(transaction);
    }
  }

  int _compareTransactions(Transaction first, Transaction second, int column) {
    int compareText(String a, String b) =>
        a.toLowerCase().compareTo(b.toLowerCase());
    switch (column) {
      case 2:
        return first.date.compareTo(second.date);
      case 3:
        return compareText(first.payee, second.payee);
      case 4:
        return compareText(first.category, second.category);
      case 5:
        return compareText(first.memo, second.memo);
      case 6:
        return first.outflowCents.compareTo(second.outflowCents);
      case 7:
        return first.inflowCents.compareTo(second.inflowCents);
      case 8:
        int statusRank(String status) => switch (status.toLowerCase()) {
          'uncleared' => 0,
          'cleared' => 1,
          'reconciled' => 2,
          _ => -1,
        };
        return statusRank(first.cleared).compareTo(statusRank(second.cleared));
      case _kAccountColumn:
        return compareText(first.account, second.account);
      default:
        return 0;
    }
  }

  void _sortTransactions(int column, bool ascending) {
    setState(() {
      _transactionSortColumn = column;
      _transactionSortAscending = ascending;
    });
    SharedPreferences.getInstance().then((preferences) async {
      await preferences.setInt('transaction-sort-column-3', column);
      await preferences.setBool('transaction-sort-ascending', ascending);
    });
  }

  void _setTransactionSelected(Transaction transaction, bool selected) {
    if (_isScheduledRow(transaction)) return;
    setState(() {
      if (selected) {
        _selectedTransactions.add(transaction);
      } else {
        _selectedTransactions.remove(transaction);
      }
    });
  }

  void _clearSelection() => setState(_selectedTransactions.clear);

  Future<void> _beginAddTransaction() async {
    if (_editingDraft != null) return;
    // With all the accounts open, the new row's account is asked for.
    final account =
        _selectedAccount ??
        await showDialog<String>(
          context: context,
          builder: (context) => SimpleDialog(
            title: const Text('Σε ποιον λογαριασμό;'),
            children: [
              for (final name in _activeAccounts())
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, name),
                  child: Text(name),
                ),
            ],
          ),
        );
    if (account == null || !mounted || _editingDraft != null) return;
    final draft = Transaction(
      account: account,
      flag: '',
      date: DateTime.now(),
      payee: '',
      category: '',
      categoryGroup: '',
      memo: '',
      outflowCents: 0,
      inflowCents: 0,
      cleared: 'Uncleared',
    );
    setState(() {
      _isCreatingTransaction = true;
      _editingOriginal = draft;
      _editingDraft = draft;
      _editingSplitDraft = null;
      _editingSplitOriginal = null;
      _editingSplitKey = null;
    });
  }

  void _beginNewSplit() {
    final draft = _editingDraft;
    if (draft == null || !_isCreatingTransaction) return;
    // An amount typed before splitting is shared out equally.
    final halves = allocateCents(draft.outflowCents + draft.inflowCents, const [
      1,
      1,
    ]);
    final splitId = newId();
    final parts = [
      for (var index = 0; index < 2; index++)
        draft.copyWith(
          id: newId(),
          splitId: splitId,
          category: '',
          memo: draft.memo.trim(),
          outflowCents: draft.outflowCents > 0 ? halves[index] : 0,
          inflowCents: draft.outflowCents > 0 ? 0 : halves[index],
        ),
    ];
    setState(() {
      _editingDraft = draft.copyWith(
        category: 'Split (Multiple Categories)...',
        categoryGroup: '',
      );
      _editingSplitOriginal = parts;
      _editingSplitDraft = parts;
      _editingSplitKey = '__new__';
    });
  }

  Future<void> _chooseNewCategory() async {
    if (!_isCreatingTransaction || _editingDraft == null) return;
    var choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Επιλογή κατηγορίας'),
        content: SizedBox(
          width: 430,
          height: 420,
          child: ListView(
            children: [
              ListTile(
                leading: const Icon(Icons.add_circle),
                title: const Text(_newCategoryLabel),
                onTap: () => Navigator.pop(dialogContext, _newCategoryOption),
              ),
              ListTile(
                leading: const Icon(Icons.add_circle_outline),
                title: const Text('Inflow: Ready to Assign'),
                onTap: () =>
                    Navigator.pop(dialogContext, 'Inflow: Ready to Assign'),
              ),
              ListTile(
                leading: const Icon(Icons.swap_horiz),
                title: const Text('Transfer'),
                onTap: () => Navigator.pop(dialogContext, 'transfer'),
              ),
              ListTile(
                leading: const Icon(Icons.call_split),
                title: const Text('Split'),
                onTap: () => Navigator.pop(dialogContext, 'split'),
              ),
              const Divider(),
              ..._categories.map(
                (category) => ListTile(
                  title: Text(category),
                  onTap: () => Navigator.pop(dialogContext, category),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == _newCategoryOption) {
      choice = await _createCategory('', _editingDraft!.categoryGroup);
      if (!mounted || choice == null) return;
    }
    if (choice == 'split') {
      _beginNewSplit();
      return;
    }
    if (choice == 'transfer') {
      final target = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Transfer'),
          content: SizedBox(
            width: 360,
            height: 360,
            child: ListView(
              children: _activeAccounts()
                  .where((account) => account != _selectedAccount)
                  .map(
                    (account) => ListTile(
                      title: Text('To/From $account'),
                      onTap: () => Navigator.pop(dialogContext, account),
                    ),
                  )
                  .toList(),
            ),
          ),
        ),
      );
      if (target == null || !mounted) return;
      _editVersion++;
      _updateInlineEdit(
        _editingDraft!.copyWith(
          payee: 'Transfer: $target',
          category: 'Category not needed',
          categoryGroup: '',
        ),
      );
      return;
    }
    final separator = choice.indexOf(':');
    _updateInlineEdit(
      _editingDraft!.copyWith(
        categoryGroup: separator < 0
            ? ''
            : choice.substring(0, separator).trim(),
        category: separator < 0
            ? choice
            : choice.substring(separator + 1).trim(),
      ),
    );
  }

  Future<void> _pickNewDate() async {
    final draft = _editingDraft;
    if (draft == null) return;
    final picked = await showDatePicker(
      context: context,
      initialDate: draft.date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    _updateInlineEdit(draft.copyWith(date: picked));
  }

  void _setSplitSelected(List<Transaction> transactions, bool selected) {
    setState(() {
      if (selected) {
        _selectedTransactions.addAll(transactions);
      } else {
        _selectedTransactions.removeAll(transactions);
      }
    });
  }

  void _setSplitCollapsed(String key, bool collapsed) {
    setState(() {
      if (collapsed) {
        _collapsedSplits.add(key);
      } else {
        _collapsedSplits.remove(key);
      }
    });
    _saveCollapsedSplits();
  }

  Set<String> _computeSplitKeys() {
    final counts = <String, int>{};
    for (final transaction in _transactions) {
      final key = _splitKeyOf(transaction);
      if (key != null) counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts.entries
        .where((entry) => entry.value > 1)
        .map((entry) => entry.key)
        .toSet();
  }

  void _toggleAllSplits() {
    final keys = _splitKeys;
    if (keys.isEmpty) return;
    final collapse = keys.any((key) => !_collapsedSplits.contains(key));
    setState(() {
      if (collapse) {
        _collapsedSplits.addAll(keys);
      } else {
        _collapsedSplits.removeAll(keys);
      }
    });
    _saveCollapsedSplits();
  }

  Future<void> _showTransactionMenu(
    Offset position,
    Transaction transaction,
    List<Transaction>? splitParts,
  ) async {
    if (_isScheduledRow(transaction)) {
      final item = _scheduledOf(transaction);
      if (item == null) return;
      // A scheduled transfer shows in both accounts; this is the other one.
      final wholeSplit = transaction.id.startsWith(_scheduledSplitPrefix);
      final target = wholeSplit ? null : transferTargetOf(item.payee);
      final other = target == null || !_accounts.contains(target)
          ? null
          : transaction.account == item.account
          ? target
          : item.account;
      await _showContextMenu(context, position, [
        if (other != null)
          _MenuEntry(
            label: 'Go To Other Side',
            icon: Icons.swap_horiz,
            onSelect: () =>
                _goToTransaction(transaction.copyWith(account: other)),
          ),
        _MenuEntry(
          label: 'Enter Now',
          icon: Icons.check_circle_outline,
          onSelect: () => _enterScheduled(item),
        ),
        _MenuEntry(
          label: item.frequency == Frequency.once
              ? 'Skip (Delete)'
              : 'Skip This Occurrence',
          icon: Icons.skip_next_outlined,
          onSelect: () => _skipScheduled(item),
        ),
        const _MenuEntry.divider(),
        _MenuEntry(
          label: 'Edit Scheduled…',
          icon: Icons.edit_outlined,
          onSelect: () =>
              wholeSplit ? _editScheduledGroup(item) : _editScheduled(item),
        ),
        _MenuEntry(
          label: 'Delete Scheduled',
          icon: Icons.delete_outline,
          onSelect: () => _deleteScheduled(item),
        ),
      ]);
      return;
    }
    final clicked = splitParts ?? [transaction];
    // Right-clicking a selected row acts on the whole selection.
    final onSelection =
        _selectedTransactions.length > 1 &&
        clicked.any(_selectedTransactions.contains);
    final groups = onSelection ? _selectionGroups() : [clicked];
    // The row under the pointer (not a split's own row), whatever is selected.
    await _showContextMenu(
      context,
      position,
      _menuEntries(groups, row: splitParts == null ? transaction : null),
    );
  }

  /// The selected transactions, a split counting as one group of its parts.
  List<List<Transaction>> _selectionGroups() {
    final groups = <List<Transaction>>[];
    final seen = <String>{};
    for (final transaction in _selectedTransactions) {
      final key = _splitKeyOf(transaction);
      if (key != null && _splitKeys.contains(key)) {
        if (seen.add(key)) {
          groups.add([
            for (final item in _transactions)
              if (_splitKeyOf(item) == key) item,
          ]);
        }
      } else {
        groups.add([transaction]);
      }
    }
    return groups;
  }

  /// Menus opened from the selection bar (Categorize, Flag, More).
  Future<void> _showSelectionMenu(Offset position, String which) async {
    final groups = _selectionGroups();
    if (groups.isEmpty) return;
    final entries = switch (which) {
      'flag' => _flagEntry(groups).children!,
      'categorize' => _categorizeEntry(groups).children!,
      _ => _menuEntries(groups, flag: false, categorize: false),
    };
    await _showContextMenu(context, position, entries);
  }

  _MenuEntry _flagEntry(List<List<Transaction>> groups) {
    const flagColors = {
      'Red': Color(0xFFF44336),
      'Orange': Color(0xFFFF9800),
      'Yellow': Color(0xFFFFC107),
      'Green': Color(0xFF4CAF50),
      'Blue': Color(0xFF42A5F5),
      'Purple': Color(0xFFAB47BC),
    };
    final parts = [for (final group in groups) ...group];
    return _MenuEntry(
      label: 'Flag',
      icon: Icons.flag,
      children: [
        _MenuEntry(
          label: 'Clear',
          icon: Icons.close,
          onSelect: () => _setFlagFor(parts, ''),
        ),
        for (final entry in flagColors.entries)
          _MenuEntry(
            label: entry.key,
            icon: Icons.flag,
            iconColor: entry.value,
            onSelect: () => _setFlagFor(parts, entry.key),
          ),
      ],
    );
  }

  _MenuEntry _categorizeEntry(List<List<Transaction>> groups) {
    final groupedCategories = <String, List<String>>{};
    final categories = {..._categories, 'Inflow: Ready to Assign'};
    for (final item in categories) {
      final separator = item.indexOf(':');
      final group = separator < 0 ? '' : item.substring(0, separator).trim();
      groupedCategories.putIfAbsent(group, () => []).add(item);
    }
    final groupNames = groupedCategories.keys.toList()
      ..sort((first, second) {
        if (first.isEmpty != second.isEmpty) return first.isEmpty ? 1 : -1;
        return first.toLowerCase().compareTo(second.toLowerCase());
      });
    // Splits and transfers have no category of their own.
    final eligible = [
      for (final group in groups)
        if (group.length == 1 &&
            _transferCounterpart(group.first) == null &&
            group.first.transferLinkId == null)
          group.first,
    ];
    _MenuEntry categoryEntry(String item) {
      final separator = item.indexOf(':');
      return _MenuEntry(
        label: separator < 0 ? item : item.substring(separator + 1).trim(),
        onSelect: () => _categorizeTransactions(eligible, item),
      );
    }

    return _MenuEntry(
      label: 'Categorize',
      icon: Icons.category_outlined,
      enabled: eligible.isNotEmpty,
      children: [
        _MenuEntry(
          label: _newCategoryLabel,
          icon: Icons.add_circle,
          onSelect: () async {
            final label = await _createCategory('', '');
            if (label != null) _categorizeTransactions(eligible, label);
          },
        ),
        const _MenuEntry.divider(),
        for (final group in groupNames)
          if (group.isEmpty)
            for (final item in groupedCategories[group]!) categoryEntry(item)
          else
            _MenuEntry(
              label: group,
              children: [
                for (final item in groupedCategories[group]!..sort())
                  categoryEntry(item),
              ],
            ),
      ],
    );
  }

  bool _anyReconciled(List<Transaction> parts) =>
      parts.any((part) => part.cleared.toLowerCase() == 'reconciled');

  bool _isFuture(List<Transaction> parts) =>
      parts.every((part) => part.date.isAfter(DateTime.now()));

  bool _canEnterNow(List<Transaction> parts) =>
      _isFuture(parts) && !_anyReconciled(parts);

  /// The right-click menu for [groups] (a transaction, or a split's parts, per
  /// group). [flag] and [categorize] leave out the two entries that the
  /// selection bar has as buttons of their own.
  List<_MenuEntry> _menuEntries(
    List<List<Transaction>> groups, {
    bool flag = true,
    bool categorize = true,
    Transaction? row,
  }) {
    final multi = groups.length > 1;
    final transaction = groups.first.first;
    final splitParts = groups.first.length > 1 ? groups.first : null;
    final parts = [for (final group in groups) ...group];
    final reconciled = _anyReconciled(parts);
    final allCleared = parts.every(
      (part) => part.cleared.toLowerCase() == 'cleared',
    );
    final hasSplit = groups.any((group) => group.length > 1);
    // A transfer to go to the other side of: the row clicked (it may be one
    // part of a split), or else the only transaction selected.
    final transfer = row ?? (!multi && splitParts == null ? transaction : null);
    final future = _isFuture(parts);
    return [
      if (future) ...[
        _MenuEntry(
          label: 'Enter Now',
          icon: Icons.check_circle_outline,
          enabled: !reconciled,
          onSelect: () => _enterNow(parts),
        ),
        const _MenuEntry.divider(),
      ],
      _MenuEntry(
        label: allCleared ? 'Mark as Uncleared' : 'Mark as Cleared',
        icon: allCleared ? Icons.radio_button_unchecked : Icons.check_circle,
        enabled: !reconciled,
        onSelect: () => _setClearedFor(parts, !allCleared),
      ),
      const _MenuEntry.divider(),
      _MenuEntry(
        label: 'Duplicate',
        icon: Icons.copy_outlined,
        enabled: !multi,
        onSelect: () => _duplicateTransaction(transaction, splitParts),
      ),
      if (transfer != null && transferTargetOf(transfer.payee) != null)
        _MenuEntry(
          label: 'Go To Other Side',
          icon: Icons.swap_horiz,
          enabled: _pairedOf(transfer) != null,
          onSelect: () {
            final other = _pairedOf(transfer);
            if (other != null) _goToTransaction(other);
          },
        ),
      _MenuEntry(
        label: 'Μετατροπή σε δόσεις…',
        icon: Icons.splitscreen_outlined,
        enabled:
            !multi &&
            groups.first.fold<int>(0, (sum, part) => sum + part.netCents) < 0,
        onSelect: () => _convertToInstallments(groups.first),
      ),
      _MenuEntry(
        label: 'Make Repeating…',
        icon: Icons.repeat,
        // A reconciled one too: it only adds a schedule.
        enabled: !multi,
        onSelect: () => _makeRepeating(transaction),
      ),
      const _MenuEntry.divider(),
      if (flag) _flagEntry(groups),
      _MenuEntry(
        label: 'Memo…',
        icon: Icons.sticky_note_2_outlined,
        enabled: !multi || !hasSplit,
        onSelect: () =>
            multi ? _editMemos(parts) : _editMemo(transaction, splitParts),
      ),
      if (categorize) _categorizeEntry(groups),
      _MenuEntry(
        label: 'Move to Account',
        icon: Icons.drive_file_move_outline,
        children: [
          for (final account in _activeAccounts())
            if (parts.any((part) => part.account != account))
              _MenuEntry(
                label: account,
                onSelect: () async {
                  for (final group in groups) {
                    await _moveTransaction(
                      group.first,
                      group.length > 1 ? group : null,
                      account,
                    );
                  }
                },
              ),
        ],
      ),
      const _MenuEntry.divider(),
      _MenuEntry(
        label: 'Delete',
        icon: Icons.delete_outline,
        onSelect: () => _deleteGroups(groups),
      ),
    ];
  }

  /// A purchase becomes monthly instalments: its rows are the first one (or
  /// the one its memo names), and the later ones are added.
  Future<void> _convertToInstallments(List<Transaction> parts) async {
    final cents = -parts.fold<int>(0, (sum, part) => sum + part.netCents);
    final note = parts
        .map((part) => installmentOf(part.memo))
        .nonNulls
        .firstOrNull;
    final choice = await showDialog<_InstallmentChoice>(
      context: context,
      builder: (context) => _InstallmentDialog(
        // An imported instalment has the amount of one, not of the purchase.
        totalCents: note == null ? cents : cents * note.count,
        count: note?.count ?? 6,
        number: note?.number ?? 1,
        date: parts.first.date,
        reconciled: parts.any(
          (part) => part.cleared.toLowerCase() == 'reconciled',
        ),
        currency: _currency,
        dateFormat: _dateFormat,
      ),
    );
    if (choice == null || !mounted) return;
    final otherSides = <String, Transaction>{
      for (final part in parts)
        if (transferTargetOf(part.payee) != null) part.id: ?_pairedOf(part),
    };
    final result = convertToInstallments(
      parts: parts,
      otherSides: otherSides,
      totalCents: choice.totalCents,
      count: choice.count,
      number: note?.number ?? 1,
      date: choice.date,
      accounts: _accounts.toSet(),
    );
    final changed = {for (final t in result.changed) t.id: t};
    setState(() {
      _selectedTransactions.clear();
      _mutateTransactions((list) {
        for (var i = 0; i < list.length; i++) {
          final replacement = changed[list[i].id];
          if (replacement != null) list[i] = replacement;
        }
        list.addAll(result.added);
      });
    });
    _showMessage(
      'Δημιουργήθηκαν δόσεις έως ${choice.count}: οι μελλοντικές είναι στις '
      '«Μελλοντικές συναλλαγές».',
    );
  }

  /// Replaces stored transactions by [changes] (old -> new), keeping linked
  /// transfers in step and the selection on the new rows.
  void _replaceTransactions(Map<Transaction, Transaction> changes) {
    if (changes.isEmpty) return;
    setState(() {
      _mutateTransactions((list) {
        for (var index = 0; index < list.length; index++) {
          final replacement = changes[list[index]];
          if (replacement == null) continue;
          list[index] = replacement;
          _syncTransferMetadata(list, replacement);
        }
      });
      for (final entry in changes.entries) {
        if (_selectedTransactions.remove(entry.key)) {
          _selectedTransactions.add(entry.value);
        }
      }
    });
  }

  /// Moves future transactions (all parts of a split) to today, with the
  /// other sides of their transfers.
  void _enterNow(List<Transaction> parts) {
    final today = DateUtils.dateOnly(DateTime.now());
    final changes = {
      for (final part in parts) part: part.copyWith(date: today),
    };
    // Linked other sides follow by themselves; YNAB's are not linked.
    for (final part in parts) {
      if (part.transferLinkId != null) continue;
      final other = _pairedOf(part);
      if (other != null) {
        changes.putIfAbsent(other, () => other.copyWith(date: today));
      }
    }
    _replaceTransactions(changes);
    _showMessage('Καταχωρήθηκε με ημερομηνία ${_dateFormat.format(today)}.');
  }

  void _setClearedFor(List<Transaction> parts, bool cleared) =>
      _replaceTransactions({
        for (final part in parts)
          if (part.cleared.toLowerCase() != 'reconciled')
            part: part.copyWith(cleared: cleared ? 'Cleared' : 'Uncleared'),
      });

  void _setFlagFor(List<Transaction> parts, String flag) =>
      _replaceTransactions({
        for (final part in parts) part: part.copyWith(flag: flag),
      });

  void _categorizeTransactions(List<Transaction> items, String category) {
    final separator = category.indexOf(':');
    final group = separator < 0 ? '' : category.substring(0, separator).trim();
    final name = separator < 0
        ? category
        : category.substring(separator + 1).trim();
    _replaceTransactions({
      for (final item in items)
        item: item.copyWith(categoryGroup: group, category: name),
    });
  }

  Future<String?> _askMemo(String initial) async {
    final controller = TextEditingController(text: initial);
    final memo = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Memo'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: controller,
            autofocus: true,
            onSubmitted: (value) => Navigator.pop(dialogContext, value),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Άκυρο'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('Αποθήκευση'),
          ),
        ],
      ),
    );
    controller.dispose();
    return memo;
  }

  /// Sets one memo on several plain transactions.
  Future<void> _editMemos(List<Transaction> items) async {
    final memo = await _askMemo('');
    if (memo == null || !mounted) return;
    _replaceTransactions({
      for (final item in items) item: item.copyWith(memo: memo),
    });
  }

  Future<void> _editMemo(
    Transaction transaction,
    List<Transaction>? splitParts,
  ) async {
    final oldMemo = splitParts == null ? '' : _masterMemoOf(splitParts);
    final memo = await _askMemo(
      splitParts == null ? transaction.memo : oldMemo,
    );
    if (memo == null || !mounted) return;
    if (splitParts == null) {
      _replaceTransactions({transaction: transaction.copyWith(memo: memo)});
      return;
    }
    final updated = await _splitPartsWithMemo(splitParts, oldMemo, memo.trim());
    if (!mounted || identical(updated, splitParts)) return;
    _replaceTransactions({
      for (var index = 0; index < splitParts.length; index++)
        splitParts[index]: updated[index],
    });
  }

  /// Moves a transaction, or every part of a split, to another account. The
  /// other side of a transfer stays where it is and now points at the new
  /// account; a transfer between the two accounts cannot be moved into
  /// either of them, as it would become a transfer to itself.
  Future<void> _moveTransaction(
    Transaction transaction,
    List<Transaction>? splitParts, [
    String? chosenTarget,
  ]) async {
    final parts = splitParts ?? [transaction];
    final current = transaction.account;
    final target =
        chosenTarget ??
        await showDialog<String>(
          context: context,
          builder: (dialogContext) => SimpleDialog(
            title: const Text('Move To'),
            children: [
              SizedBox(
                width: 320,
                height: 360,
                child: ListView(
                  children: [
                    for (final account in _activeAccounts())
                      if (account != current)
                        ListTile(
                          dense: true,
                          title: Text(account),
                          onTap: () => Navigator.pop(dialogContext, account),
                        ),
                  ],
                ),
              ),
            ],
          ),
        );
    if (target == null || !mounted) return;
    for (final part in parts) {
      final counterpart = _transferCounterpart(part);
      if (counterpart != null && counterpart.account == target) {
        _showMessage(
          'Δεν γίνεται μεταφορά: η μεταφορά (transfer) θα γινόταν προς '
          'τον ίδιο λογαριασμό.',
        );
        return;
      }
    }
    final moved = <Transaction, Transaction>{
      for (final part in parts) part: part.copyWith(account: target),
    };
    final linkIds = {
      for (final part in parts)
        if (part.transferLinkId != null) part.transferLinkId,
    };
    final updatedCounterparts = <Transaction, Transaction>{
      for (final item in _transactions)
        if (!moved.containsKey(item) && linkIds.contains(item.transferLinkId))
          item: item.copyWith(payee: 'Transfer: $target'),
    };
    setState(() {
      _mutateTransactions((list) {
        for (var index = 0; index < list.length; index++) {
          final replacement =
              moved[list[index]] ?? updatedCounterparts[list[index]];
          if (replacement != null) list[index] = replacement;
        }
      });
      _selectedTransactions
        ..removeAll(parts)
        ..addAll(moved.values);
    });
    _showMessage('Η συναλλαγή μεταφέρθηκε στον λογαριασμό «$target».');
  }

  /// Copies a transaction, or every part of a split, to a chosen date with
  /// a chosen total. The copy is a new, uncleared transaction: parts keep
  /// their share and direction, and a transfer gets its own other side.
  Future<void> _duplicateTransaction(
    Transaction transaction,
    List<Transaction>? splitParts,
  ) async {
    final parts = splitParts ?? [transaction];
    // Outflow positive, inflow negative.
    final signed = [for (final item in parts) -item.netCents];
    final net = signed.fold<int>(0, (sum, value) => sum + value);
    final initialCents = net != 0
        ? net.abs()
        : signed.fold<int>(0, (sum, value) => sum + value.abs());
    final date = await showDatePicker(
      context: context,
      initialDate: DateUtils.dateOnly(DateTime.now()),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    final totalCents = await showDialog<int>(
      context: context,
      builder: (_) => _DuplicateAmountDialog(initialCents: initialCents),
    );
    if (totalCents == null || !mounted) return;
    final amounts = rescaleSignedCents(signed, totalCents);
    final total = fromCents(totalCents);
    // Split parts carry the split's total in their memo; a plain
    // transaction keeps its memo as it is.
    final memos = splitParts == null
        ? [transaction.memo]
        : [for (final item in parts) _memoWithTotal(item.memo, total)];
    // The copy of a split is a split of its own.
    final newSplitId = splitParts == null ? null : newId();
    final duplicates = <Transaction>[];
    final counterparts = <Transaction>[];
    for (var index = 0; index < parts.length; index++) {
      final cents = amounts[index];
      final copy = parts[index].copyWith(
        // A duplicate is a new transaction, so it needs its own identity.
        id: newId(),
        date: date,
        memo: memos[index],
        splitId: newSplitId,
        outflowCents: cents > 0 ? cents : 0,
        inflowCents: cents < 0 ? -cents : 0,
        cleared: 'Uncleared',
        // Never linked to the original's transfer.
        clearTransferLink: true,
      );
      final isTransfer = _transferCounterpart(copy) != null && cents != 0;
      final linked = isTransfer ? copy.copyWith(transferLinkId: newId()) : copy;
      duplicates.add(linked);
      if (isTransfer) {
        final counterpart = _transferCounterpart(linked)!;
        // The other side is a plain transaction, not part of a split.
        counterparts.add(
          counterpart.copyWith(memo: _displaySplitMemo(counterpart.memo)),
        );
      }
    }
    setState(
      () => _mutateTransactions(
        (list) => list
          ..addAll(duplicates)
          ..addAll(counterparts),
      ),
    );
    // The copy may land on a date that is not on screen.
    _showMessage('Δημιουργήθηκε αντίγραφο στις ${_dateFormat.format(date)}.');
  }

  String _memoWithTotal(String memo, double amount) =>
      memoWithTotal(memo, amount);

  Future<void> _deleteTransaction(
    Transaction transaction,
    List<Transaction>? splitParts,
  ) => _deleteGroups([
    splitParts ?? [transaction],
  ]);

  /// Deletes transactions (a split's parts count as one group), after one
  /// confirmation. A transfer's other side goes with it, unless that side is
  /// part of a split: then the user is told and can go and see the split.
  Future<void> _deleteGroups(List<List<Transaction>> groups) async {
    final chosen = {for (final group in groups) ...group};
    final linkIds = {
      for (final group in groups)
        if (group.length == 1 && group.first.transferLinkId != null)
          group.first.transferLinkId,
    };
    final linkedTransfer = [
      for (final item in _transactions)
        if (!chosen.contains(item) && linkIds.contains(item.transferLinkId))
          item,
    ];
    // Transfers imported from YNAB have no link: their other side is found
    // by date, amount and the accounts they name.
    final pairs = pairTransfers(_transactions);
    final outflowOf = {
      for (final entry in pairs.entries) entry.value.id: entry.key,
    };
    final byId = {for (final item in _transactions) item.id: item};
    final others = <Transaction>{};
    for (final item in chosen) {
      final otherId = pairs[item.id]?.id ?? outflowOf[item.id];
      final other = otherId == null ? null : byId[otherId];
      if (other != null &&
          !chosen.contains(other) &&
          !linkedTransfer.contains(other)) {
        others.add(other);
      }
    }
    bool inSplit(Transaction item) {
      final key = _splitKeyOf(item);
      return key != null && _splitKeys.contains(key);
    }

    final splitOthers = [
      for (final other in others)
        if (inSplit(other)) other,
    ];
    final plainOthers = [
      for (final other in others)
        if (!inSplit(other)) other,
    ];
    final parts = [...chosen, ...linkedTransfer, ...plainOthers];
    final hasLinkedTransfer = linkedTransfer.isNotEmpty;
    final baseText = groups.length > 1
        ? 'This will delete ${chosen.length + linkedTransfer.length} '
              'transactions'
              '${hasLinkedTransfer ? ', including linked transfers' : ''}.'
        : hasLinkedTransfer
        ? 'This will also delete the linked transfer transaction.'
        : chosen.length > 1
        ? 'This will delete all ${chosen.length} split parts.'
        : 'This transaction will be deleted.';
    String accountsOf(List<Transaction> list) =>
        {for (final item in list) '«${item.account}»'}.join(', ');
    final text = [
      if (splitOthers.isEmpty) baseText,
      if (plainOthers.isNotEmpty)
        'Θα διαγραφεί και η αντίστοιχη γραμμή της μεταφοράς στον λογαριασμό '
            '${accountsOf(plainOthers)}.',
      if (splitOthers.isNotEmpty)
        'Δεν μπορεί να διαγραφεί αυτή η συναλλαγή από εδώ, γιατί είναι μέρος '
            'μιας split συναλλαγής στον λογαριασμό '
            '${accountsOf(splitOthers)}. Αν θέλεις να τη διαγράψεις, '
            'μετάβαινε στον λογαριασμό που έχει ολόκληρη τη συναλλαγή και '
            'διέγραψέ την από εκεί.',
    ].join('\n\n');
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          splitOthers.isNotEmpty
              ? 'Δεν μπορεί να διαγραφεί'
              : groups.length > 1
              ? 'Delete transactions?'
              : 'Delete transaction?',
        ),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          if (splitOthers.isNotEmpty)
            OutlinedButton(
              onPressed: () => Navigator.pop(dialogContext, 'goto'),
              child: Text('Μετάβαση στον «${splitOthers.first.account}»'),
            ),
          if (splitOthers.isEmpty)
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, 'delete'),
              child: const Text('Delete'),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'goto') {
      _goToTransaction(splitOthers.first);
      return;
    }
    if (choice != 'delete') return;
    setState(() {
      _mutateTransactions((list) => list.removeWhere(parts.contains));
      _selectedTransactions.removeAll(parts);
    });
  }

  /// Opens [target]'s account, scrolls to the transaction and selects it
  /// (a split opens so that its part shows).
  void _goToTransaction(Transaction target) {
    final key = _splitKeyOf(target);
    // A target in a closed future group would not be on screen.
    if ((target.date.isAfter(DateTime.now()) || _isScheduledRow(target)) &&
        _futureTransactionsCollapsed) {
      _setFutureTransactionsCollapsed(false);
    }
    setState(() {
      // A row the View options leave out would not be on screen.
      if (_view.apply([target], DateTime.now()).isEmpty) {
        _view = _view.copyWith(preset: DatePreset.all, showReconciled: true);
      }
      _categoryWindow = null;
      _section = 1;
      _selectedAccount = target.account;
      _searchController.clear();
      if (key != null && _collapsedSplits.remove(key)) _saveCollapsedSplits();
      _selectedTransactions.clear();
      // A scheduled row is not selectable.
      if (!_isScheduledRow(target)) _selectedTransactions.add(target);
      _revealId = target.id;
    });
    // The tables read it while building the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealId = null);
  }

  // --- Scheduled rows in the transaction lists ---

  static const _scheduledRowPrefix = 'scheduled:';

  /// The row the grid makes up for a scheduled split.
  static const _scheduledSplitPrefix = 'split:scheduled-split:';

  bool _isScheduledRow(Transaction transaction) =>
      transaction.id.startsWith(_scheduledRowPrefix) ||
      transaction.id.startsWith(_scheduledSplitPrefix);

  /// The schedule of a row; the first part for a split's own row.
  ScheduledTransaction? _scheduledOf(Transaction row) {
    if (row.id.startsWith(_scheduledSplitPrefix)) {
      final group = row.id.substring(_scheduledSplitPrefix.length);
      return ScheduledTransaction.groups(_scheduled)[group]?.first;
    }
    final id = row.id.substring(_scheduledRowPrefix.length);
    for (final item in _scheduled) {
      if (item.id == id) return item;
    }
    return null;
  }

  /// The next occurrence of each scheduled transaction, as rows for the top
  /// group of the lists (honouring the search), with how often each repeats.
  /// One whose date has come is pending: it waits there to be entered.
  ({List<Transaction> rows, Map<String, String> labels})
  _upcomingScheduledRows() {
    final query = _searchController.text.trim().toLowerCase();
    final rows = <Transaction>[];
    final labels = <String, String>{};
    final groups = ScheduledTransaction.groups(_scheduled);
    for (final item in [for (final parts in groups.values) ...parts]) {
      // In the account a scheduled transfer goes to, show its other side.
      final otherSide =
          _selectedAccount != null &&
          item.account != _selectedAccount &&
          transferTargetOf(item.payee) == _selectedAccount;
      if (_selectedAccount != null &&
          item.account != _selectedAccount &&
          !otherSide) {
        continue;
      }
      final group = otherSide ? '' : item.categoryGroup;
      final name = otherSide ? 'Category not needed' : item.category;
      final payee = otherSide ? 'Transfer : ${item.account}' : item.payee;
      final category = group.isEmpty ? name : '$group: $name';
      if (query.isNotEmpty &&
          !'$payee ${item.memo} $category ${otherSide ? _selectedAccount : item.account}'
              .toLowerCase()
              .contains(query)) {
        continue;
      }
      final row = Transaction(
        id: '$_scheduledRowPrefix${item.id}',
        account: otherSide ? _selectedAccount! : item.account,
        flag: item.flag,
        date: item.nextDate,
        payee: payee,
        category: name,
        categoryGroup: group,
        memo: item.memo,
        outflowCents: otherSide ? item.inflowCents : item.outflowCents,
        inflowCents: otherSide ? item.outflowCents : item.inflowCents,
        cleared: 'Uncleared',
        // The other side, in another account, is a plain row.
        splitId: !otherSide && groups[item.groupId]!.length > 1
            ? 'scheduled-split:${item.groupId}'
            : null,
      );
      rows.add(row);
      labels[row.id] = item.frequency.label;
    }
    return (rows: rows, labels: labels);
  }

  /// The View options cover the scheduled rows that lie ahead; a pending one
  /// is shown whatever they are.
  List<Transaction> _shownScheduledRows(List<Transaction> rows) {
    final now = DateTime.now();
    final ahead = _view
        .apply(rows.where((row) => row.date.isAfter(now)).toList(), now)
        .toSet();
    return [
      for (final row in rows)
        if (!row.date.isAfter(now) || ahead.contains(row)) row,
    ];
  }

  String _futureTitle(List<Transaction> rows) {
    final now = DateTime.now();
    final pending = _countTransactions(
      rows.where((row) => _isScheduledRow(row) && !row.date.isAfter(now)),
    );
    return pending == 0
        ? 'Μελλοντικές συναλλαγές'
        : 'Μελλοντικές συναλλαγές · $pending προς καταχώρηση';
  }

  /// [future] with the upcoming scheduled rows added, latest date first
  /// (rows of one date keep their order from the list's own sort).
  List<Transaction> _withUpcomingRows(
    List<Transaction> future,
    List<Transaction> upcoming,
  ) {
    final all = [...future, ...upcoming];
    final order = {for (final (index, item) in all.indexed) item.id: index};
    return all..sort((first, second) {
      final byDate = second.date.compareTo(first.date);
      return byDate != 0
          ? byDate
          : order[first.id]!.compareTo(order[second.id]!);
    });
  }

  /// The other side of a transfer, when it is in the list.
  Transaction? _pairedOf(Transaction transaction) {
    if (transferTargetOf(transaction.payee) == null) return null;
    final pairs = pairTransfers(_transactions);
    final direct = pairs[transaction.id];
    if (direct != null) return direct;
    for (final entry in pairs.entries) {
      if (entry.value.id == transaction.id) {
        return _transactions.firstWhere((item) => item.id == entry.key);
      }
    }
    return null;
  }

  /// Schedules a repeat of a transaction (or of its whole split), starting on
  /// the chosen date; the transaction itself stays as it is.
  Future<void> _makeRepeating(Transaction transaction) async {
    // The whole split, even when one of its parts was clicked.
    final key = _splitKeyOf(transaction);
    final parts = key != null && _splitKeys.contains(key)
        ? [
            for (final item in _transactions)
              if (_splitKeyOf(item) == key) item,
          ]
        : [transaction];
    final result = await showDialog<({DateTime date, Frequency frequency})>(
      context: context,
      builder: (_) => _MakeRepeatingDialog(transactionDate: transaction.date),
    );
    if (result == null || !mounted) return;
    final ids = parts.length > 1
        ? ScheduledTransaction.splitIds(parts.length)
        : [newId()];
    final items = [
      for (final (index, part) in parts.indexed)
        ScheduledTransaction(
          id: ids[index],
          account: part.account,
          payee: part.payee,
          category: part.category,
          categoryGroup: part.categoryGroup,
          memo: withoutSplitPrefix(part.memo),
          outflowCents: part.outflowCents,
          inflowCents: part.inflowCents,
          flag: part.flag,
          frequency: result.frequency,
          nextDate: DateUtils.dateOnly(result.date),
        ),
    ];
    setState(() => _mutateScheduled((list) => list.addAll(items)));
    _showMessage(
      'Προγραμματίστηκε επανάληψη (${result.frequency.label}) από τις '
      '${_dateFormat.format(items.first.nextDate)}.',
    );
  }

  /// [item], or all the parts of its split.
  List<ScheduledTransaction> _scheduledGroup(ScheduledTransaction item) =>
      ScheduledTransaction.groups(_scheduled)[item.groupId] ?? [item];

  // --- Scheduled transactions (ui/scheduled.dart) ---

  /// Scheduled transactions due today or earlier.
  int get _scheduledDueCount {
    final today = DateUtils.dateOnly(DateTime.now());
    return {
      for (final item in _scheduled)
        if (!item.nextDate.isAfter(today)) item.groupId,
    }.length;
  }

  /// Applies [change] to a copy of the scheduled list and stores the diff.
  void _mutateScheduled(void Function(List<ScheduledTransaction> list) change) {
    final before = _scheduled;
    final list = [...before];
    change(list);
    _scheduled = List.unmodifiable(list);
    final repository = _repository;
    if (repository == null) return;
    final previous = {for (final item in before) item.id: item};
    final upserts = <ScheduledTransaction>[];
    for (final item in list) {
      final old = previous.remove(item.id);
      if (old == null || !old.hasSameValues(item)) upserts.add(item);
    }
    final deletedIds = previous.keys.toList();
    if (upserts.isEmpty && deletedIds.isEmpty) return;
    _enqueueWrite(
      () => repository.saveScheduled(upserts: upserts, deletedIds: deletedIds),
    );
  }

  Widget _buildScheduled() => _ScheduledPage(
    items: _scheduled,
    currency: _currency,
    dateFormat: _dateFormat,
    onNew: () => _editScheduled(null),
    onEnter: _enterScheduled,
    onSkip: _skipScheduled,
    onEdit: _editScheduledGroup,
    onDelete: _deleteScheduled,
  );

  Future<void> _editScheduled(ScheduledTransaction? initial) async {
    final result = await showDialog<ScheduledTransaction>(
      context: context,
      builder: (_) => _ScheduledEditorDialog(
        initial: initial,
        accounts: _activeAccounts(initial?.account),
        payees: _payees,
        categories: () => _categories,
        onCreateCategory: _createCategory,
      ),
    );
    if (result == null || !mounted) return;
    setState(
      () => _mutateScheduled((list) {
        final index = list.indexWhere((item) => item.id == result.id);
        if (index < 0) {
          list.add(result);
        } else {
          list[index] = result;
        }
      }),
    );
    // The parts of a split stay on one account and date.
    if (initial != null && _scheduledGroup(result).length > 1) {
      setState(
        () => _mutateScheduled((list) {
          for (var i = 0; i < list.length; i++) {
            if (list[i].groupId != result.groupId || list[i].id == result.id) {
              continue;
            }
            list[i] = list[i].copyWith(
              account: result.account,
              frequency: result.frequency,
              nextDate: result.nextDate,
              anchorDay: result.anchorDay,
            );
          }
        }),
      );
    }
  }

  /// Edits a scheduled transaction; for a split, asks which part first.
  Future<void> _editScheduledGroup(ScheduledTransaction item) async {
    final parts = _scheduledGroup(item);
    if (parts.length == 1) return _editScheduled(item);
    final part = await showDialog<ScheduledTransaction>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Ποιο μέρος του split;'),
        children: [
          for (final part in parts)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, part),
              child: Text(
                [
                  part.payee,
                  if (part.category.isNotEmpty) part.category,
                  _currency.format(fromCents(part.netCents)),
                ].join(' · '),
              ),
            ),
        ],
      ),
    );
    if (part != null && mounted) await _editScheduled(part);
  }

  /// Creates today's transaction for the next occurrence (a transfer gets its
  /// other side) and moves the schedule on, or ends a one-off. The ids come
  /// from the date it was due, so two devices entering it agree.
  void _enterScheduled(ScheduledTransaction item) {
    final due = item.nextDate;
    final date = DateUtils.dateOnly(DateTime.now());
    final parts = _scheduledGroup(item);
    final splitId = parts.length > 1 ? item.occurrenceSplitId(due) : null;
    final entries = <Transaction>[];
    final counterparts = <Transaction>[];
    var existed = false;
    for (final part in parts) {
      var created = part
          .toTransaction(due)
          .copyWith(date: date, splitId: splitId);
      if (_transactions.any((t) => t.id == created.id)) {
        existed = true;
        continue;
      }
      final hasAmount = created.outflowCents > 0 || created.inflowCents > 0;
      if (hasAmount && _transferCounterpart(created) != null) {
        created = created.copyWith(
          transferLinkId: stableId('${created.id}\u0000link'),
        );
        counterparts.add(
          _transferCounterpart(
            created,
          )!.copyWith(id: part.occurrenceId(due, counterpart: true)),
        );
      }
      entries.add(created);
    }
    setState(() {
      if (entries.isNotEmpty) {
        _mutateTransactions((list) {
          list
            ..addAll(entries)
            ..addAll(counterparts);
        });
      }
      _advanceScheduled(item);
    });
    _showMessage(
      existed
          ? 'Η συναλλαγή της ${_dateFormat.format(due)} υπήρχε ήδη.'
          : 'Δημιουργήθηκε η συναλλαγή της ${_dateFormat.format(date)}.',
    );
  }

  /// Moves [item] (with the rest of its split) to its next date, or removes
  /// it when it was a one-off.
  void _advanceScheduled(ScheduledTransaction item) {
    _mutateScheduled((list) {
      for (var i = list.length - 1; i >= 0; i--) {
        if (list[i].groupId != item.groupId) continue;
        final next = list[i].advanced();
        if (next == null) {
          list.removeAt(i);
        } else {
          list[i] = next;
        }
      }
    });
  }

  Future<void> _skipScheduled(ScheduledTransaction item) async {
    if (item.frequency == Frequency.once) {
      await _deleteScheduled(item);
      return;
    }
    setState(() => _advanceScheduled(item));
    _showMessage(
      'Παραλείφθηκε η ${_dateFormat.format(item.nextDate)}. '
      'Επόμενη: ${_dateFormat.format(item.advanced()!.nextDate)}.',
    );
  }

  Future<void> _deleteScheduled(ScheduledTransaction item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Διαγραφή προγραμματισμένης'),
        content: Text(
          item.frequency == Frequency.once
              ? 'Να διαγραφεί αυτή η προγραμματισμένη συναλλαγή;'
              : 'Να διαγραφεί η προγραμματισμένη συναλλαγή και όλες οι '
                    'επόμενες επαναλήψεις της;',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Άκυρο'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Διαγραφή'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(
      () => _mutateScheduled(
        (list) => list.removeWhere((other) => other.groupId == item.groupId),
      ),
    );
  }

  /// Esc cancels the inline edit wherever focus is (but not inside dialogs).
  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        (_editingDraft == null && _categoryWindow == null) ||
        !mounted ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return false;
    }
    if (_categoryWindow != null) {
      _closeCategoryWindow();
    } else {
      _cancelInlineEdit();
    }
    return true;
  }

  /// Opens [transaction] for editing, first saving the row being edited.
  /// Stays on the current row if it cannot be saved.
  void _requestInlineEdit(Transaction transaction, [String? splitKey]) {
    if (_isScheduledRow(transaction)) {
      final item = _scheduledOf(transaction);
      if (item == null) return;
      if (transaction.id.startsWith(_scheduledSplitPrefix)) {
        _editScheduledGroup(item);
      } else {
        _editScheduled(item);
      }
      return;
    }
    if (_editingDraft != null) {
      final sameRow = splitKey != null
          ? splitKey == _editingSplitKey
          : _editingSplitKey == null && transaction == _editingDraft;
      if (sameRow) return;
      if (_isEditDirty) {
        // Unsaved changes stay put; the row shows Save/Cancel for them.
        _showMessage('Υπάρχουν αλλαγές που δεν αποθηκεύτηκαν: Save ή Cancel.');
        return;
      }
      _cancelInlineEdit();
    }
    _beginInlineEdit(transaction, splitKey);
  }

  /// Whether the row being edited differs from what it was when editing
  /// started. Reverting every change makes it clean again.
  bool get _isEditDirty {
    final original = _editingOriginal;
    final draft = _editingDraft;
    if (original == null || draft == null) return false;
    if (!draft.hasSameValues(original)) return true;
    final parts = _editingSplitDraft;
    if (parts == null) return false;
    final originalParts = _editingSplitOriginal;
    if (originalParts == null || parts.length != originalParts.length) {
      return true;
    }
    for (var index = 0; index < parts.length; index++) {
      if (parts[index] != originalParts[index] ||
          !parts[index].hasSameValues(originalParts[index])) {
        return true;
      }
    }
    return false;
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _beginInlineEdit(Transaction transaction, [String? splitKey]) {
    final splitParts = splitKey == null
        ? null
        : _transactions.where((item) => _splitKeyOf(item) == splitKey).toList();
    _splitAmountTyped.value = false;
    setState(() {
      _editingOriginal = transaction;
      _editingDraft = transaction;
      _editingSplitOriginal = splitParts;
      _editingSplitDraft = null;
      _editingSplitKey = splitKey;
    });
  }

  void _updateInlineEdit(Transaction transaction) {
    setState(() {
      if (_editingSplitOriginal != null && transaction != _editingDraft) {
        final parts = [...(_editingSplitDraft ?? _editingSplitOriginal!)];
        final index = parts.indexWhere((part) => part.id == transaction.id);
        if (index >= 0 && index < parts.length) {
          parts[index] = transaction;
          _editingSplitDraft = parts;
          return;
        }
      }
      _editingDraft = transaction;
    });
    _logSplitEditState(
      transaction == _editingDraft ? 'parent-field' : 'child-field',
    );
  }

  void _logSplitEditState(String source) {
    final parts = _editingSplitDraft ?? _editingSplitOriginal;
    if (parts == null || parts.isEmpty || _editingDraft == null) return;
    final parentNet = _editingDraft!.netCents;
    final childrenNet = parts.fold<int>(0, (sum, part) => sum + part.netCents);
    final remaining = parentNet - childrenNet;
    debugPrint(
      '[SplitEdit] source=$source '
      'parentNetCents=$parentNet childrenNetCents=$childrenNet '
      'remainingCents=$remaining canSave=${remaining == 0} '
      'partsCents=${parts.map((part) => part.netCents).join(',')}',
    );
  }

  /// A split's new total ([amount]: outflow positive, inflow negative),
  /// shared out equally among its parts; each part can then be changed.
  void _updateInlineSplitAmount(List<Transaction> parts, double amount) {
    setState(() {
      _editingSplitOriginal ??= parts;
      final totalCents = toCents(amount.abs());
      final isOutflow = amount >= 0;
      final allocated = allocateCents(totalCents, [for (final _ in parts) 1]);
      final updated = <Transaction>[
        for (var index = 0; index < parts.length; index++)
          parts[index].copyWith(
            outflowCents: isOutflow ? allocated[index] : 0,
            inflowCents: isOutflow ? 0 : allocated[index],
          ),
      ];
      _editingDraft = _editingDraft?.copyWith(
        outflowCents: isOutflow ? totalCents : 0,
        inflowCents: isOutflow ? 0 : totalCents,
      );
      _editingSplitDraft = updated;
    });
    _logSplitEditState('parent-amount');
  }

  void _addInlineSplit() {
    final original = _editingSplitOriginal;
    if (original == null || original.isEmpty) return;
    final parts = _editingSplitDraft ?? original;
    final first = parts.first;
    final next = Transaction(
      account: first.account,
      flag: '',
      date: first.date,
      payee: first.payee,
      category: '',
      categoryGroup: '',
      memo: '',
      outflowCents: 0,
      inflowCents: 0,
      cleared: first.cleared,
      splitId: first.splitId,
    );
    // A new part starts with the master's memo; the others keep their own.
    final masterMemo = (_editingDraft?.memo ?? '').trim();
    final baseMemo = masterMemo.isNotEmpty ? masterMemo : _masterMemoOf(parts);
    _editingSplitDraft = [...parts, next.copyWith(memo: baseMemo)];
    setState(() {});
  }

  void _cancelInlineEdit() => setState(_resetEditingState);

  /// Clears inline editing and selection state (call inside setState).
  void _resetEditingState() {
    _splitAmountTyped.value = false;
    _isCreatingTransaction = false;
    _editingOriginal = null;
    _editingDraft = null;
    _editingSplitDraft = null;
    _editingSplitOriginal = null;
    _editingSplitKey = null;
    if (_reloadPending) {
      _reloadPending = false;
      Future.microtask(_reloadFromDatabase);
    }
  }

  Transaction? _transferCounterpart(Transaction source) {
    // YNAB writes `Transfer : Account`; this app wrote `Transfer: Account`.
    final match = _transferPayee.firstMatch(source.payee.trim());
    if (match == null) return null;
    final target = match.group(1)!.trim();
    if (target.isEmpty ||
        target == source.account ||
        !_accounts.contains(target)) {
      return null;
    }
    return Transaction(
      account: target,
      flag: '',
      date: source.date,
      payee: 'Transfer: ${source.account}',
      category: 'Category not needed',
      categoryGroup: '',
      memo: source.memo,
      outflowCents: source.inflowCents,
      inflowCents: source.outflowCents,
      cleared: source.cleared,
      transferLinkId: source.transferLinkId,
    );
  }

  /// Save from the grid (button or Enter): leaves the focused field first,
  /// so that a split total still being typed is shared out among the parts
  /// (that happens when its cell loses focus) before the row is saved.
  void _commitAndSave() {
    if (_hasUnconvertedDollars) {
      _showMessage('Το ποσό σε δολάρια δεν έχει μετατραπεί ακόμη.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    // Focus listeners run in a microtask scheduled by unfocus; this one
    // runs after them.
    scheduleMicrotask(() async {
      if (!mounted) return;
      await _applyMasterMemoToSplit();
      if (mounted) _saveInlineEdit();
    });
  }

  /// The master memo of a split: its first non-empty part memo.
  String _masterMemoOf(List<Transaction> parts) => parts
      .map((part) => _displaySplitMemo(part.memo))
      .firstWhere((memo) => memo.isNotEmpty, orElse: () => '');

  /// Gives every part of a split the memo [newMemo] in place of [oldMemo], the
  /// master's memo until now. When some part has a memo of its own, asks
  /// first; if the user declines, the parts are returned unchanged.
  Future<List<Transaction>> _splitPartsWithMemo(
    List<Transaction> parts,
    String oldMemo,
    String newMemo,
  ) async {
    if (newMemo == oldMemo) return parts;
    final allSame = parts.every(
      (part) => _displaySplitMemo(part.memo) == oldMemo,
    );
    if (!allSame) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Memo των μερών'),
          content: const Text(
            'Κάποια μέρη του split έχουν διαφορετικό memo από το κύριο. '
            'Να αντικατασταθούν όλα με το νέο memo;',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Όχι, να μείνουν'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Αντικατάσταση όλων'),
            ),
          ],
        ),
      );
      if (replace != true) return parts;
    }
    return [for (final part in parts) part.copyWith(memo: newMemo)];
  }

  /// Before saving an edited split: a changed master memo goes to the parts.
  Future<void> _applyMasterMemoToSplit() async {
    final draft = _editingDraft;
    final original = _editingSplitOriginal;
    if (draft == null || original == null || _editingSplitKey == null) return;
    final current = _editingSplitDraft ?? original;
    final updated = await _splitPartsWithMemo(
      current,
      _masterMemoOf(original),
      _displaySplitMemo(draft.memo),
    );
    if (!mounted || identical(updated, current)) return;
    setState(() => _editingSplitDraft = updated);
  }

  /// Saves the row being edited. Returns false, with a message, when it
  /// cannot be saved (an unbalanced split); an empty new row is discarded.
  bool _saveInlineEdit() {
    final original = _editingOriginal;
    final draft = _editingDraft;
    if (original == null || draft == null) return true;
    final parts = _editingSplitDraft ?? _editingSplitOriginal;
    if (_editingSplitKey != null && parts != null) {
      final remaining =
          draft.netCents -
          parts.fold<int>(0, (sum, part) => sum + part.netCents);
      if (remaining != 0) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'Το split δεν ισοσκελίζεται: απομένουν '
                '${_currency.format(fromCents(remaining.abs()))}.',
              ),
            ),
          );
        return false;
      }
    }
    if (!_isEditDirty) {
      // Nothing changed (or an untouched new row): just close the editor.
      _cancelInlineEdit();
      return true;
    }
    setState(() {
      if (_isCreatingTransaction &&
          _editingSplitDraft != null &&
          _editingSplitOriginal != null) {
        final savedParts = [..._editingSplitDraft!];
        _mutateTransactions((list) => list.addAll(savedParts));
        _selectedTransactions
          ..clear()
          ..addAll(savedParts);
      } else if (_isCreatingTransaction) {
        final saved = draft;
        final hasTransferAmount =
            saved.outflowCents > 0 || saved.inflowCents > 0;
        final transferTarget = _transferCounterpart(saved);
        final linked = transferTarget != null && hasTransferAmount
            ? saved.copyWith(transferLinkId: newId())
            : saved;
        final counterpart = _transferCounterpart(linked);
        _mutateTransactions((list) {
          list.add(linked);
          if (counterpart != null && hasTransferAmount) list.add(counterpart);
        });
        _selectedTransactions
          ..clear()
          ..add(linked);
        if (counterpart != null && hasTransferAmount) {
          _selectedTransactions.add(counterpart);
        }
      } else if (_editingSplitDraft != null && _editingSplitOriginal != null) {
        final originalParts = _editingSplitOriginal!;
        final savedParts = [..._editingSplitDraft!];
        _mutateTransactions(
          (list) => list
            ..removeWhere(originalParts.contains)
            ..addAll(savedParts),
        );
        _selectedTransactions
          ..clear()
          ..addAll(savedParts);
        debugPrint(
          '[SplitEdit] save partsCents='
          '${savedParts.map((part) => '${part.outflowCents}/${part.inflowCents}').join(',')}',
        );
      } else {
        final index = _transactions.indexOf(original);
        if (index >= 0) {
          _mutateTransactions((list) {
            list[index] = draft;
            _syncTransferMetadata(list, draft);
          });
          _selectedTransactions
            ..clear()
            ..add(draft);
        }
      }
      _isCreatingTransaction = false;
      _editingOriginal = null;
      _editingDraft = null;
      _editingSplitDraft = null;
      _editingSplitOriginal = null;
      _editingSplitKey = null;
    });
    return true;
  }

  void _cycleFlag(Transaction transaction) {
    const flags = ['', 'Red', 'Orange', 'Yellow', 'Green', 'Blue', 'Purple'];
    final current = flags.indexOf(transaction.flag);
    final next = flags[(current < 0 ? 0 : current + 1) % flags.length];
    final index = _transactions.indexOf(transaction);
    if (index < 0) return;
    setState(
      () => _mutateTransactions(
        (list) => list[index] = transaction.copyWith(flag: next),
      ),
    );
  }

  double _computeTotalInflow() =>
      fromCents(_transactions.fold(0, (sum, item) => sum + item.inflowCents));
  double _computeTotalOutflow() =>
      fromCents(_transactions.fold(0, (sum, item) => sum + item.outflowCents));
  double get _netChange => _totalInflow - _totalOutflow;

  Map<String, double> _computeAccountBalances() {
    final balances = <String, int>{};
    for (final transaction in _transactions) {
      if (transaction.date.isAfter(DateTime.now())) continue;
      balances.update(
        transaction.account,
        (value) => value + transaction.netCents,
        ifAbsent: () => transaction.netCents,
      );
    }
    return balances.map(
      (account, cents) => MapEntry(account, fromCents(cents)),
    );
  }

  Map<AccountType, List<MapEntry<String, double>>> _computeGroupedBalances() {
    final grouped = <AccountType, List<MapEntry<String, double>>>{};
    for (final entry in _accountBalances.entries) {
      final type = classifyAccount(entry.key);
      grouped.putIfAbsent(type, () => []).add(entry);
    }
    for (final entries in grouped.values) {
      entries.sort((a, b) => _compareAccounts(a.key, b.key));
    }
    return grouped;
  }

  int _compareAccounts(String first, String second) {
    final firstType = classifyAccount(first);
    final secondType = classifyAccount(second);
    if (firstType == AccountType.creditCard &&
        secondType == AccountType.creditCard) {
      const prepaidName = 'εθνική prepaid';
      final firstIsPrepaid = first.toLowerCase() == prepaidName;
      final secondIsPrepaid = second.toLowerCase() == prepaidName;
      if (firstIsPrepaid != secondIsPrepaid) {
        return firstIsPrepaid ? 1 : -1;
      }
    }
    if (firstType == AccountType.liquid && secondType == AccountType.liquid) {
      final firstName = first.toLowerCase();
      final secondName = second.toLowerCase();
      const priority = {'πορτοφόλι': 0, 'σπίτι': 1};
      final firstPriority = priority[firstName];
      final secondPriority = priority[secondName];
      if (firstPriority != null || secondPriority != null) {
        return (firstPriority ?? 2).compareTo(secondPriority ?? 2);
      }
      final firstMatch = RegExp(r'^(\d+)\.').firstMatch(firstName);
      final secondMatch = RegExp(r'^(\d+)\.').firstMatch(secondName);
      if (firstMatch != null || secondMatch != null) {
        if (firstMatch == null) return 1;
        if (secondMatch == null) return -1;
        final numberOrder = int.parse(
          firstMatch.group(1)!,
        ).compareTo(int.parse(secondMatch.group(1)!));
        if (numberOrder != 0) return numberOrder;
      }
    }
    return first.toLowerCase().compareTo(second.toLowerCase());
  }

  Map<String, double> _computeCategoryOutflows() {
    final values = <String, int>{};
    for (final transaction in _transactions) {
      if (transaction.outflowCents == 0) continue;
      final name = transaction.categoryGroup.isEmpty
          ? (transaction.category.isEmpty
                ? 'Χωρίς κατηγορία'
                : transaction.category)
          : transaction.categoryGroup;
      values.update(
        name,
        (value) => value + transaction.outflowCents,
        ifAbsent: () => transaction.outflowCents,
      );
    }
    return values.map((name, cents) => MapEntry(name, fromCents(cents)));
  }

  List<NetWorthPoint> _computeNetWorthPoints() {
    final relevant = _transactions.where((transaction) {
      return !transaction.date.isAfter(DateTime.now());
    }).toList();
    if (relevant.isEmpty) return const [];
    relevant.sort((a, b) => a.date.compareTo(b.date));
    DateTime monthOf(DateTime date) => DateTime(date.year, date.month);
    final firstMonth = monthOf(relevant.first.date);
    final lastMonth = monthOf(DateTime.now());
    final monthlyChanges = <DateTime, List<Transaction>>{};
    for (final transaction in relevant) {
      monthlyChanges
          .putIfAbsent(monthOf(transaction.date), () => [])
          .add(transaction);
    }

    // Rebuild each account's balance first. This preserves Starting Balance
    // rows and prevents unrelated accounts from masking negative balances.
    final balances = <String, int>{};
    final points = <NetWorthPoint>[];
    for (
      var month = firstMonth;
      !month.isAfter(lastMonth);
      month = DateTime(month.year, month.month + 1)
    ) {
      for (final transaction
          in monthlyChanges[month] ?? const <Transaction>[]) {
        balances.update(
          transaction.account,
          (value) => value + transaction.netCents,
          ifAbsent: () => transaction.netCents,
        );
      }

      var assetsCents = 0;
      var debtsCents = 0;
      for (final entry in balances.entries) {
        // YNAB's All Accounts Net Worth includes receivables and inactive
        // accounts too; the sign of the reconstructed balance determines
        // whether it is an asset or a debt.
        if (entry.value > 0) {
          assetsCents += entry.value;
        } else {
          debtsCents -= entry.value;
        }
      }
      points.add(
        NetWorthPoint(
          month: month,
          assets: fromCents(assetsCents),
          debts: fromCents(debtsCents),
          netWorth: fromCents(assetsCents - debtsCents),
        ),
      );
    }
    return points;
  }

  /// The synced settings; here for the date of each account's bank data.
  Map<String, String> _sharedSettings = const {};

  /// Accounts with no bank data for long (see [staleBankAccounts]).
  Map<String, DateTime?> get _staleBankAccounts =>
      staleBankAccounts(_transactions, _sharedSettings, DateTime.now());

  /// Remembers that [account] has bank data up to [date].
  void _saveBankDate(String account, DateTime date) {
    final key = '$bankDateKeyPrefix$account';
    final value = bankDateText(date);
    final known = _sharedSettings[key];
    final repository = _repository;
    if (repository == null || (known != null && known.compareTo(value) >= 0)) {
      return;
    }
    setState(() => _sharedSettings = {..._sharedSettings, key: value});
    _enqueueWrite(() => repository.saveInvestmentSetting(key, value));
  }

  /// Imports a bank statement file into an account (Windows): shows what is
  /// new, then adds those lines (see `planBankImport`).
  Future<void> _importBankFile() async {
    // Several Viva Wallet months can be chosen together.
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['txt', 'csv', 'tsv', 'xls'],
    );
    if (files.isEmpty || !mounted) return;
    final texts = <String>[];
    for (final file in files) {
      var text = utf8.decode(await file.readAsBytes(), allowMalformed: true);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      texts.add(text);
    }
    final vivaLines = [
      for (final text in texts)
        if (isVivaStatement(text)) ...parseVivaStatement(text),
    ];
    final viva = vivaLines.isNotEmpty;
    final accountFile = !viva && isPiraeusAccountStatement(texts.first)
        ? parsePiraeusAccountStatement(texts.first)
        : null;
    final statement = viva
        ? const BankStatement(lines: [])
        : accountFile != null
        ? accountFile.statement
        : isPiraeusDebitStatement(texts.first)
        ? parsePiraeusDebitStatement(texts.first)
        : parsePiraeusCardStatement(texts.first);
    if (statement.lines.isEmpty && !viva) {
      _showMessage('Δεν βρέθηκαν συναλλαγές στο αρχείο.');
      return;
    }
    final preferences = await SharedPreferences.getInstance();
    final accounts = _activeAccounts();
    if (accounts.isEmpty || !mounted) return;
    final key = viva
        ? 'bank-import-account:viva'
        : accountFile != null
        ? 'bank-import-account:acct-${accountFile.key}'
        : 'bank-import-account:${statement.cardLast4 ?? ''}';
    final remembered = preferences.getString(key);
    String guess() {
      if (remembered != null && accounts.contains(remembered)) {
        return remembered;
      }
      for (final account in accounts) {
        final name = account.toLowerCase();
        if (viva && name.contains('viva')) return account;
        if (statement.debit) {
          if (name.contains('πειραι') &&
              !name.contains('visa') &&
              name.contains('business') ==
                  (accountFile?.business ?? statement.business)) {
            return account;
          }
          continue;
        }
        if (name.contains('visa') && name.contains('πειραι')) return account;
      }
      return accounts.firstWhere(
        (account) => classifyAccount(account) == AccountType.creditCard,
        orElse: () => accounts.first,
      );
    }

    // Payees chosen for merchants in earlier imports (on this computer).
    const aliasKey = 'bank-payee-aliases';
    final aliases = <String, String>{
      ...(jsonDecode(preferences.getString(aliasKey) ?? '{}') as Map)
          .cast<String, String>(),
    };
    if (!mounted) return;
    final choice = await showDialog<_BankImportChoice>(
      context: context,
      builder: (context) => _BankImportDialog(
        statement: statement,
        accounts: accounts,
        initialAccount: guess(),
        existing: _transactions,
        currency: _currency,
        dateFormat: _dateFormat,
        payees: _payees,
        categories: () => _categories,
        onCreateCategory: _createCategory,
        aliases: aliases,
        planner: viva
            ? (account) => planVivaImport(
                lines: vivaLines,
                account: account,
                existing: _transactions,
                aliases: aliases,
              )
            : accountFile != null
            ? (account) => planAccountImport(
                file: accountFile,
                account: account,
                existing: _transactions,
                aliases: aliases,
              )
            : null,
      ),
    );
    if (choice == null || !mounted) return;
    await preferences.setString(key, choice.account);
    await preferences.setString(
      aliasKey,
      jsonEncode({...aliases, ...choice.aliases}),
    );
    final dates = viva
        ? [for (final line in vivaLines) line.date]
        : [for (final line in statement.lines) line.date];
    _saveBankDate(
      choice.account,
      bankFileDate(
        viva ? '' : texts.first,
        dates.reduce((a, b) => a.isAfter(b) ? a : b),
        DateTime.now(),
      ),
    );
    final stamped = {for (final t in choice.stamped) t.id: t};
    final removed = {for (final t in choice.removed) t.id};
    setState(() {
      _selectedTransactions.removeWhere((t) => removed.contains(t.id));
      _mutateTransactions((list) {
        list.removeWhere((t) => removed.contains(t.id));
        for (var i = 0; i < list.length; i++) {
          final replacement = stamped[list[i].id];
          if (replacement != null) list[i] = replacement;
        }
        list.addAll(choice.rows);
      });
    });
    _showMessage(
      'Προστέθηκαν ${choice.count} συναλλαγές στον «${choice.account}».',
    );
  }

  Future<void> _importRegister() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
      if (file == null) {
        setState(() => _loading = false);
        return;
      }
      final export = readYnabZip(await file.readAsBytes(), fileName: file.name);
      final text = export.register;
      final imported = [...parseRegister(text)];
      final repository = _repository;
      final preferences = await SharedPreferences.getInstance();
      final importedExportDate = export.exportDate;
      if (importedExportDate == null && !await _confirmUndatedImport()) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final currentExportDate = parseExportDate(
        await repository?.exportDate() ??
            preferences.getString('imported-export-date') ??
            seedExportDate,
      );
      if (importedExportDate != null &&
          currentExportDate != null &&
          importedExportDate.isBefore(currentExportDate)) {
        setState(() {
          _loading = false;
          _error =
              'Το ZIP είναι παλαιότερο από τα ήδη φορτωμένα δεδομένα '
              '(${formatExportDate(currentExportDate)}). Δεν έγινε αντικατάσταση.';
        });
        return;
      }
      final exportDate = importedExportDate == null
          ? null
          : formatExportDate(importedExportDate);
      var images = <String, Uint8List>{};
      ImportResult? result;
      if (repository != null) {
        // YNAB stays the master until cutover: an import replaces local data,
        // so warn before discarding changes made in this app.
        await _pendingWrite;
        final changes = await repository.countLocalChanges();
        if (changes > 0 && !await _confirmDiscardChanges(changes)) {
          if (mounted) setState(() => _loading = false);
          return;
        }
        // Patient payments that YNAB does not have stay.
        imported.addAll(kyzRowsToKeep(_transactions, imported));
        result = await repository.replaceAll(imported, exportDate: exportDate);
        images = await repository.loadImages();
      } else {
        await preferences.setString('imported-register-csv', text);
        if (exportDate != null) {
          await preferences.setString('imported-export-date', exportDate);
        } else {
          await preferences.remove('imported-export-date');
        }
      }
      if (!mounted) return;
      setState(() {
        _resetEditingState();
        _selectedTransactions.clear();
        _transactionImages.clear();
        for (final transaction in imported) {
          final bytes = images[transaction.id];
          if (bytes != null) _transactionImages[transaction] = bytes;
        }
        _transactions = imported;
        _loading = false;
        _selectedAccount = _firstAccount(imported);
        _section = 1;
      });
      _scheduleSync();
      if (result != null && result.restoredImages + result.lostImages > 0) {
        _showMessage(
          'Επανασυνδέθηκαν ${result.restoredImages} εικόνες'
          '${result.lostImages == 0 ? '' : ', ${result.lostImages} δεν βρέθηκαν'}.',
        );
      }
    } catch (error) {
      setState(() {
        _loading = false;
        _error = 'Αποτυχία εισαγωγής ZIP: $error';
      });
    }
  }

  Future<bool> _confirmUndatedImport() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Άγνωστη ημερομηνία εξαγωγής'),
        content: const Text(
          'Δεν βρέθηκε η ημερομηνία εξαγωγής του ZIP, ούτε στο όνομα του '
          'αρχείου ούτε στα περιεχόμενά του. Δεν μπορεί να ελεγχθεί αν είναι '
          'παλαιότερο από τα ήδη φορτωμένα δεδομένα.\n\n'
          'Να συνεχιστεί η εισαγωγή;',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Άκυρο'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Συνέχεια'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<bool> _confirmDiscardChanges(int changes) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Αντικατάσταση δεδομένων;'),
        content: Text(
          'Υπάρχουν $changes αλλαγές που έγιναν σε αυτή την εφαρμογή μετά την '
          'τελευταία εισαγωγή. Η εισαγωγή του ZIP θα τις αντικαταστήσει με τα '
          'δεδομένα του YNAB και θα χαθούν.\n\n'
          'Οι εικόνες θα επανασυνδεθούν με τις αντίστοιχες συναλλαγές.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Άκυρο'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Αντικατάσταση'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  /// Loads the data from the local database. On first run (empty database)
  /// it migrates the last ZIP import kept by older versions, or the bundled
  /// private seed, into the database.
  Future<void> _loadData() async {
    FinanceRepository? repository;
    try {
      repository = FinanceRepository(widget.openDatabase());
      final stored = await repository.loadTransactions();
      if (stored.isNotEmpty) {
        final images = await repository.loadImages();
        final scheduled = await repository.loadScheduled();
        final categories = await repository.loadCategories();
        final assigned = await repository.loadBudget();
        final targets = await repository.loadTargets();
        final settings = await repository.loadInvestmentSettings();
        if (!mounted) return;
        _repository = repository;
        setState(() {
          _sharedSettings = settings;
          _assigned = assigned;
          _targets = targets;
          _budgetRevision++;
          _storedCategories = categories;
          _transactions = stored;
          _scheduled = List.unmodifiable(scheduled);
          for (final transaction in stored) {
            final bytes = images[transaction.id];
            if (bytes != null) _transactionImages[transaction] = bytes;
          }
          _selectedAccount = _firstAccount(stored);
          _section = 1;
          _loading = false;
        });
        await _startSync();
        return;
      }
    } catch (error) {
      // Without a database the app still works, but changes are not kept.
      debugPrint('Database unavailable: $error');
      repository = null;
    }
    _repository = repository;
    await _loadInitialRegister();
    await _startSync();
  }

  bool get _isEditing =>
      _editingOriginal != null ||
      _isCreatingTransaction ||
      _editingSplitKey != null;

  /// Daily database copies to Dropbox, on the Windows machines.
  void _startBackups(FinanceRepository repository) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    final folder = DatabaseBackup.dropboxFolder();
    if (folder == null) return;
    final backup = DatabaseBackup(
      repository.database,
      folder: folder,
      device: DatabaseBackup.deviceName(),
    );
    Future<void> run() async {
      try {
        final file = await backup.backupIfDue();
        if (file != null) debugPrint('Backup written: ${file.path}');
      } catch (error) {
        debugPrint('Backup failed: $error');
      }
    }

    run();
    _backupTimer = Timer.periodic(const Duration(hours: 1), (_) => run());
  }

  /// Opens the saved Supabase sign-in, if any, and starts syncing.
  Future<void> _startSync() async {
    final repository = _repository;
    if (repository == null || kIsWeb || !mounted) return;
    _startBackups(repository);
    final service = _syncService = SyncService(repository.database);
    try {
      await service.restore();
    } catch (error) {
      debugPrint('Sync unavailable: $error');
    }
    if (!mounted) return;
    setState(() {});
    _onSyncEnabled();
    _startKyzImport();
    _startKyzExpenseExport(repository);
  }

  /// Hands the practice's expenses to the patient program (a file in
  /// Dropbox) now and every five minutes, on the computers that run it.
  void _startKyzExpenseExport(FinanceRepository repository) {
    // Like the backups: only on Windows, so that tests never write to the
    // real Dropbox.
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    if (widget.kyzSource == null) return;
    final folder = DatabaseBackup.dropboxFolder();
    if (folder == null) return;
    final file = kyzExpenseFile(folder);
    Future<void> run() async {
      try {
        if (await writeKyzExpenses(repository.database, file)) {
          debugPrint('KYZ expenses written: ${file.path}');
        }
      } catch (error) {
        debugPrint('KYZ expenses failed: $error');
      }
    }

    run();
    _kyzExpenseTimer?.cancel();
    _kyzExpenseTimer = Timer.periodic(const Duration(minutes: 5), (_) => run());
  }

  /// Enters the patient program's payments now and every two minutes.
  void _startKyzImport() {
    if (widget.kyzSource == null) return;
    _kyzTimer?.cancel();
    _kyzTimer = Timer.periodic(const Duration(minutes: 2), (_) => _importKyz());
    _importKyz();
  }

  Future<void> _importKyz() async {
    final source = widget.kyzSource;
    final repository = _repository;
    if (source == null || repository == null || _kyzRunning) return;
    if (!mounted || _loading || _isEditing || _transactions.isEmpty) return;
    _kyzRunning = true;
    try {
      // First take in what the other computer has entered or deleted.
      await _runSync();
      await _flagOldKyzRows(repository);
      final visits = await source.read(kyzStartDate);
      await _pendingWrite;
      final deleted = await repository.deletedTransactionIds();
      if (!mounted || _loading || _isEditing) return;
      _applyKyzPlan(
        planKyzImport(
          entries: kyzEntries(visits),
          existing: _transactions,
          deletedIds: deleted,
          since: kyzStartDate,
        ),
      );
    } catch (error) {
      debugPrint('Patient payments not read: $error');
      // Said once: it is tried again every two minutes.
      if (mounted && !_kyzErrorShown) {
        _kyzErrorShown = true;
        _showMessage('Δεν διαβάστηκαν οι πληρωμές του ιατρείου: $error');
      }
    } finally {
      _kyzRunning = false;
    }
  }

  Future<void> _flagOldKyzRows(FinanceRepository repository) async {
    if (await repository.kyzRowsFlagged()) return;
    if (!mounted || _loading || _isEditing) return;
    setState(() {
      _mutateTransactions((list) {
        for (var index = 0; index < list.length; index++) {
          final item = list[index];
          if (item.flag.isEmpty && (item.bankRef ?? '').startsWith('kyz:')) {
            list[index] = item.copyWith(flag: kyzFlag);
          }
        }
      });
    });
    await _pendingWrite;
    await repository.markKyzRowsFlagged();
  }

  void _applyKyzPlan(KyzPlan plan) {
    final (:added, :updated, :removed) = plan;
    if (added.isEmpty && updated.isEmpty && removed.isEmpty) return;
    final gone = {for (final item in removed) item.id};
    setState(() {
      _mutateTransactions((list) {
        list.removeWhere((item) => gone.contains(item.id));
        for (var index = 0; index < list.length; index++) {
          list[index] = updated[list[index]] ?? list[index];
        }
        list.addAll(added);
      });
      _selectedTransactions.removeWhere(
        (item) => gone.contains(item.id) || updated.containsKey(item),
      );
    });
    final repository = _repository;
    if (repository != null && gone.isNotEmpty) {
      _enqueueWrite(() => repository.markRemovedByKyz(gone));
    }
    // Payments, not rows: the loan pharmacy's is three of them.
    int payments(Iterable<Transaction> rows) =>
        rows.where((item) => item.payee == 'Ασθενείς').length;
    _showMessage(
      [
        if (added.isNotEmpty) 'νέες εισπράξεις: ${payments(added)}',
        if (updated.isNotEmpty) 'διορθώθηκαν: ${payments(updated.keys)}',
        if (removed.isNotEmpty) 'αφαιρέθηκαν: ${payments(removed)}',
      ].join(' · ').replaceRange(0, 0, 'Ιατρείο — '),
    );
  }

  /// Back in the foreground (e.g. the phone app reopened after hours, while
  /// its timers were paused): fetch what changed meanwhile.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _runSync();
      _importKyz();
      _resumeUpdates();
    }
  }

  /// Pull-to-refresh on the phone list.
  Future<void> _refreshFromServer() async {
    final service = _syncService;
    if (service == null || !service.enabled) {
      _showMessage('Ο συγχρονισμός δεν είναι ενεργός.');
      return;
    }
    final result = await _runSync();
    if (!mounted) return;
    if (result == null && service.state == SyncState.error) {
      _showMessage(service.error ?? 'Αποτυχία συγχρονισμού.');
    }
  }

  void _onSyncEnabled() {
    if (!(_syncService?.enabled ?? false)) return;
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(minutes: 2), (_) => _runSync());
    _runSync();
  }

  /// Syncs a few seconds after a change, so a burst of edits goes together.
  void _scheduleSync() {
    if (!(_syncService?.enabled ?? false)) return;
    _syncSoon?.cancel();
    _syncSoon = Timer(const Duration(seconds: 3), _runSync);
  }

  Future<SyncResult?> _runSync() async {
    final service = _syncService;
    if (service == null || !service.enabled) return null;
    if (!await (_joining ??= _ensureJoined(
      service,
    ).whenComplete(() => _joining = null))) {
      return null;
    }
    await _pendingWrite;
    final result = await service.sync();
    if (result != null && result.pulled > 0) await _reloadFromDatabase();
    return result;
  }

  bool _joined = false;
  Future<bool>? _joining;

  /// Before this device's first sync: if both it and the server have data,
  /// asks whether to take the server's copy (a new device whose local data
  /// is only the bundled seed) or to merge.
  Future<bool> _ensureJoined(SyncService service) async {
    if (_joined) return true;
    final repository = _repository!;
    if (_transactions.isEmpty ||
        await repository.getMeta(FinanceRepository.syncStartedKey) != null) {
      return _joined = true;
    }
    final bool serverHasData;
    try {
      serverHasData = await service.serverHasData();
    } catch (error) {
      debugPrint('Sync check failed: $error');
      return false;
    }
    if (!serverHasData) return _joined = true;
    if (!mounted) return false;
    final choice = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Υπάρχουν ήδη δεδομένα στο διακομιστή'),
        content: const Text(
          'Ο διακομιστής έχει δεδομένα από άλλη συσκευή και αυτή η συσκευή '
          'έχει δικά της.\n\n'
          'Αντικατάσταση: τα δεδομένα αυτής της συσκευής διαγράφονται και '
          'κατεβαίνουν του διακομιστή. Η σωστή επιλογή για νέα συσκευή.\n\n'
          'Συγχώνευση: στέλνονται και τα δεδομένα αυτής της συσκευής· όπου '
          'διαφέρουν, κρατιέται η πιο πρόσφατη αλλαγή.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Άκυρο'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Συγχώνευση'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Αντικατάσταση'),
          ),
        ],
      ),
    );
    if (choice == null) {
      // No choice, no sync: sign out rather than ask again every time.
      _syncTimer?.cancel();
      await service.signOut();
      return false;
    }
    if (choice) {
      await _pendingWrite;
      await repository.clearForServerCopy();
      await _reloadFromDatabase();
    }
    return _joined = true;
  }

  Future<void> _openSyncDialog() async {
    final service = _syncService;
    if (service == null) return;
    if (!service.enabled) {
      if (await _showSignInDialog(service)) _onSyncEnabled();
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final lastSync = service.lastSync;
          return AlertDialog(
            title: const Text('Συγχρονισμός'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Λογαριασμός: ${service.email ?? '—'}'),
                const SizedBox(height: 6),
                Text(
                  lastSync == null
                      ? 'Δεν έχει γίνει συγχρονισμός σε αυτή τη συνεδρία.'
                      : 'Τελευταίος συγχρονισμός: '
                            '${DateFormat('dd/MM/yyyy HH:mm').format(lastSync)}',
                ),
                if (service.state == SyncState.error) ...[
                  const SizedBox(height: 6),
                  Text(
                    service.error ?? '',
                    style: const TextStyle(color: Color(0xFFB54708)),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, 'sign-out'),
                child: const Text('Αποσύνδεση'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Κλείσιμο'),
              ),
              FilledButton(
                onPressed: service.state == SyncState.syncing
                    ? null
                    : () => Navigator.pop(dialogContext, 'sync'),
                child: const Text('Συγχρονισμός τώρα'),
              ),
            ],
          );
        },
      ),
    );
    if (action == 'sign-out') {
      _syncTimer?.cancel();
      _syncSoon?.cancel();
      await service.signOut();
      _joined = false;
    } else if (action == 'sync') {
      final result = await _runSync();
      if (result != null && mounted) {
        _showMessage(
          'Στάλθηκαν ${result.pushed} και ελήφθησαν ${result.pulled} αλλαγές.',
        );
      } else if (service.state == SyncState.error && mounted) {
        _showMessage(service.error ?? 'Αποτυχία συγχρονισμού.');
      }
    }
  }

  /// Supabase sign-in. Returns true when signed in.
  Future<bool> _showSignInDialog(SyncService service) async {
    final saved = await service.savedProject();
    if (!mounted) return false;
    final url = TextEditingController(text: saved.url);
    final key = TextEditingController(text: saved.key);
    final email = TextEditingController();
    final password = TextEditingController();
    var busy = false;
    String? error;
    final signedIn = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> submit() async {
            setDialogState(() {
              busy = true;
              error = null;
            });
            try {
              await service.signIn(
                url: url.text.trim(),
                key: key.text.trim(),
                email: email.text.trim(),
                password: password.text,
              );
              if (dialogContext.mounted) Navigator.pop(dialogContext, true);
            } catch (e) {
              setDialogState(() {
                busy = false;
                error = SyncService.describeError(e);
              });
            }
          }

          return AlertDialog(
            title: const Text('Σύνδεση στο Supabase'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: url,
                    decoration: const InputDecoration(
                      labelText: 'Project URL',
                      hintText: 'https://xxxx.supabase.co',
                    ),
                  ),
                  TextField(
                    controller: key,
                    decoration: const InputDecoration(
                      labelText: 'Publishable (anon) key',
                    ),
                  ),
                  TextField(
                    controller: email,
                    decoration: const InputDecoration(labelText: 'Email'),
                  ),
                  TextField(
                    controller: password,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Κωδικός'),
                    onSubmitted: busy ? null : (_) => submit(),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      error!,
                      style: const TextStyle(color: Color(0xFFB42318)),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(dialogContext),
                child: const Text('Άκυρο'),
              ),
              FilledButton(
                onPressed: busy ? null : submit,
                child: Text(busy ? 'Σύνδεση…' : 'Σύνδεση'),
              ),
            ],
          );
        },
      ),
    );
    // The controllers are not disposed here: the closing dialog still
    // shows them for a few frames.
    return signedIn ?? false;
  }

  /// Shows what the database holds after changes from other devices.
  Future<void> _reloadFromDatabase() async {
    final repository = _repository;
    if (repository == null || !mounted) return;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (_isEditing) {
        _reloadPending = true;
        return;
      }
      await _pendingWrite;
      final revision = _dataRevision;
      final budgetRevision = _budgetRevision;
      final transactions = await repository.loadTransactions();
      final images = await repository.loadImages();
      final scheduled = await repository.loadScheduled();
      final categories = await repository.loadCategories();
      final assigned = await repository.loadBudget();
      final targets = await repository.loadTargets();
      final settings = await repository.loadInvestmentSettings();
      if (!mounted) return;
      _sharedSettings = settings;
      // A local change made meanwhile may be missing from what was read.
      if (revision != _dataRevision || budgetRevision != _budgetRevision) {
        continue;
      }
      if (_isEditing) {
        _reloadPending = true;
        return;
      }
      setState(() {
        final selected = transactions
            .where(_selectedTransactions.contains)
            .toList();
        _selectedTransactions
          ..clear()
          ..addAll(selected);
        _transactionImages.clear();
        for (final transaction in transactions) {
          final bytes = images[transaction.id];
          if (bytes != null) _transactionImages[transaction] = bytes;
        }
        // Not a local edit, so not through _mutateTransactions: these rows
        // are already in the database.
        _assigned = assigned;
        _targets = targets;
        _budgetRevision++;
        _storedCategories = categories;
        _transactions = transactions;
        _scheduled = List.unmodifiable(scheduled);
      });
      return;
    }
  }

  Future<void> _loadInitialRegister() async {
    try {
      SharedPreferences? preferences;
      try {
        preferences = await SharedPreferences.getInstance();
      } catch (_) {
        // Native persistence is unavailable in widget tests and web fallback.
      }
      final previousImport = preferences?.getString('imported-register-csv');
      if (previousImport == null && !widget.loadSeed) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final text =
          previousImport ??
          await rootBundle.loadString('data/private/register.csv');
      final transactions = parseRegister(text);
      final repository = _repository;
      if (repository != null) {
        await repository.replaceAll(
          transactions,
          exportDate: previousImport == null
              ? seedExportDate
              : preferences?.getString('imported-export-date'),
        );
        // The database now holds the import; drop the old copy.
        await preferences?.remove('imported-register-csv');
      }
      if (!mounted) return;
      setState(() {
        _transactions = transactions;
        _selectedAccount = _firstAccount(transactions);
        _section = 1;
        _loading = false;
      });
    } catch (error) {
      debugPrint('Initial register load failed: $error');
      // The private seed is intentionally optional for other machines.
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Writes the difference between two versions of the transaction list.
  void _persistChanges(List<Transaction> before, List<Transaction> after) {
    final repository = _repository;
    if (repository == null) return;
    final previous = {
      for (final transaction in before) transaction.id: transaction,
    };
    final upserts = <Transaction>[];
    for (final transaction in after) {
      final old = previous.remove(transaction.id);
      if (old == null || !old.hasSameValues(transaction)) {
        upserts.add(transaction);
      }
    }
    final deletedIds = previous.keys.toList();
    if (upserts.isEmpty && deletedIds.isEmpty) return;
    _enqueueWrite(
      () => repository.saveChanges(upserts: upserts, deletedIds: deletedIds),
    );
  }

  /// Runs database writes one after another, in the order they were made.
  void _enqueueWrite(Future<void> Function() write) {
    _pendingWrite = _pendingWrite.then((_) => write()).catchError((
      Object error,
    ) {
      debugPrint('Save failed: $error');
      if (mounted) _showMessage('Αποτυχία αποθήκευσης: $error');
    });
    _scheduleSync();
  }

  String? _firstAccount(List<Transaction> transactions) {
    final accounts = transactions.map((t) => t.account).toSet().toList()
      ..sort((first, second) {
        final firstGroup = accountTypeOrder.indexOf(classifyAccount(first));
        final secondGroup = accountTypeOrder.indexOf(classifyAccount(second));
        if (firstGroup != secondGroup) return firstGroup.compareTo(secondGroup);
        return _compareAccounts(first, second);
      });
    return accounts.isEmpty ? null : accounts.first;
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    final compact = width < _compactWidth;
    return Scaffold(
      floatingActionButton: compact && _section == 1 && _transactions.isNotEmpty
          ? FloatingActionButton(
              tooltip: 'Νέα συναλλαγή',
              onPressed: () => _openMobileEditor(null),
              child: const Icon(Icons.add),
            )
          : null,
      appBar: wide ? null : AppBar(title: const Text('Financial App')),
      drawer: wide
          ? null
          : Drawer(
              child: _Navigation(
                selected: _section,
                selectedAccount: _selectedAccount,
                balances: _groupedBalances,
                staleAccounts: _staleBankAccounts,
                collapsedGroups: _collapsedGroups,
                sidebarWidth: _sidebarWidth,
                onSelect: _selectSection,
                onAccountSelect: _selectAccount,
                onAllAccountsSelect: _selectAllAccounts,
                onToggleGroup: (type, collapsed) =>
                    _setGroupCollapsed(type, collapsed),
                onWidthChanged: _setSidebarWidth,
                sync: _syncService,
                onSyncTap: _openSyncDialog,
                onQuit:
                    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
                    ? _quitApp
                    : null,
                scheduledDue: _scheduledDueCount,
              ),
            ),
      body: Row(
        children: [
          if (wide)
            _Navigation(
              selected: _section,
              selectedAccount: _selectedAccount,
              balances: _groupedBalances,
              staleAccounts: _staleBankAccounts,
              collapsedGroups: _collapsedGroups,
              sidebarWidth: _sidebarWidth,
              onSelect: _selectSection,
              onAccountSelect: _selectAccount,
              onAllAccountsSelect: _selectAllAccounts,
              onToggleGroup: (type, collapsed) =>
                  _setGroupCollapsed(type, collapsed),
              onWidthChanged: _setSidebarWidth,
              sync: _syncService,
              onSyncTap: _openSyncDialog,
              onQuit: !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
                  ? _quitApp
                  : null,
              scheduledDue: _scheduledDueCount,
            ),
          Expanded(
            child: Stack(
              children: [
                _buildContent(wide),
                if (!compact && _section == 4 && _categoryWindow != null)
                  _buildCategoryWindow(_categoryWindow!),
                // Floats over the bottom of the list while rows are selected.
                if (!compact &&
                    _section == 1 &&
                    _selectedTransactions.isNotEmpty)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 20,
                    child: _SelectionActionBar(
                      count: _countTransactions(_selectedTransactions),
                      onClear: _clearSelection,
                      onMenu: _showSelectionMenu,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              // The phone's bar has no investments yet.
              selectedIndex: _section > 4 ? 0 : _section,
              onDestinationSelected: _selectSection,
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  selectedIcon: Icon(Icons.dashboard),
                  label: 'Επισκόπηση',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.receipt_long_outlined),
                  selectedIcon: Icon(Icons.receipt_long),
                  label: 'Συναλλαγές',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.insights_outlined),
                  selectedIcon: Icon(Icons.insights),
                  label: 'Reports',
                ),
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: _scheduledDueCount > 0,
                    label: Text('$_scheduledDueCount'),
                    child: const Icon(Icons.event_repeat_outlined),
                  ),
                  selectedIcon: const Icon(Icons.event_repeat),
                  label: 'Προγραμμ.',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.savings_outlined),
                  selectedIcon: Icon(Icons.savings),
                  label: 'Προϋπολ.',
                ),
              ],
            ),
    );
  }

  void _selectSection(int index) {
    Navigator.maybePop(context);
    if (_categoryWindow != null) _closeCategoryWindow();
    setState(() => _section = index);
  }

  void _selectAllAccounts() {
    Navigator.maybePop(context);
    setState(() {
      _categoryWindow = null;
      _section = 1;
      _selectedAccount = null;
      _searchController.clear();
    });
  }

  void _selectAccount(String account) {
    Navigator.maybePop(context);
    setState(() {
      _categoryWindow = null;
      _section = 1;
      _selectedAccount = account;
      _searchController.clear();
    });
  }

  /// The status button of a row. A split is one transaction to the bank, so
  /// the button on it, or on any of its parts, changes all of them.
  void _toggleTransactionCleared(Transaction transaction) {
    // The split's own row is made up by the grid, with the key as its id.
    final key = transaction.id.startsWith('split:')
        ? transaction.id.substring('split:'.length)
        : _splitKeyOf(transaction);
    final parts = key != null && _splitKeys.contains(key)
        ? [
            for (final item in _transactions)
              if (_splitKeyOf(item) == key) item,
          ]
        : [transaction];
    final open = parts.where(
      (part) => part.cleared.toLowerCase() != 'reconciled',
    );
    _setClearedFor(
      parts,
      !open.every((part) => part.cleared.toLowerCase() == 'cleared'),
    );
  }

  /// Asks for the bank statement balance and marks the account's cleared
  /// transactions as reconciled, adding an adjustment for any difference.
  Future<void> _reconcileAccount(String account) async {
    final statement = await showDialog<int>(
      context: context,
      builder: (context) => _ReconcileDialog(
        account: account,
        clearedCents: clearedBalanceCents(_transactions, account),
        currency: _currency,
      ),
    );
    if (statement == null || !mounted) return;
    setState(() {
      _mutateTransactions((list) {
        final reconciled = reconcileAccount(
          list,
          account,
          statement,
          DateTime.now(),
        );
        list
          ..clear()
          ..addAll(reconciled);
      });
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('Ο λογαριασμός «$account» συμφωνήθηκε.')),
      );
  }

  /// Mirrors [source]'s shared fields onto its linked transfer in [list].
  void _syncTransferMetadata(List<Transaction> list, Transaction source) {
    final linkId = source.transferLinkId;
    if (linkId == null) return;
    for (var index = 0; index < list.length; index++) {
      final item = list[index];
      if (item.transferLinkId == linkId && item != source) {
        list[index] = item.copyWith(
          date: source.date,
          memo: source.memo,
          // The other account's statement is its own: keep it reconciled.
          cleared: item.cleared.toLowerCase() == 'reconciled'
              ? item.cleared
              : source.cleared,
          outflowCents: source.inflowCents,
          inflowCents: source.outflowCents,
        );
      }
    }
  }

  Widget _buildContent(bool wide) {
    final compact = MediaQuery.sizeOf(context).width < _compactWidth;
    if (compact && _section == 1) {
      return RefreshIndicator(
        onRefresh: _refreshFromServer,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverMainAxisGroup(slivers: _buildMobileTransactionSlivers()),
          ],
        ),
      );
    }
    // The ZIP import lives on the overview only.
    final showHeader = !compact && _section == 0;
    final horizontalPadding = wide ? 38.0 : 18.0;
    if (_section == 4) {
      return _buildBudget(
        EdgeInsets.fromLTRB(horizontalPadding, 24, horizontalPadding, 32),
      );
    }
    Widget scrollView() => CustomScrollView(
      slivers: [
        if (showHeader)
          SliverToBoxAdapter(
            child: _Header(onImport: _importRegister, loading: _loading),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            24,
            horizontalPadding,
            32,
          ),
          sliver: _section == 1
              ? SliverMainAxisGroup(slivers: _buildTransactionSlivers())
              : SliverToBoxAdapter(
                  child: switch (_section) {
                    0 => _buildDashboard(),
                    3 => _buildScheduled(),
                    5 => _buildInvestments(),
                    _ => _buildReports(),
                  },
                ),
        ),
      ],
    );
    if (_section != 1) return scrollView();
    // The grid's columns are fitted to the window, so none is cut off.
    return LayoutBuilder(
      builder: (context, constraints) {
        // Less the page's padding and the grid's border.
        _gridRoom = constraints.maxWidth - horizontalPadding * 2 - 2;
        return scrollView();
      },
    );
  }

  /// In the all-accounts list a transfer's two rows show as one.
  Map<String, Transaction> get _transferMerges => _selectedAccount != null
      ? const {}
      : _memo(
          '_transferMerges',
          [_filteredTransactions],
          () => pairTransfers(
            _filteredTransactions,
            canHide: (t) {
              final key = _splitKeyOf(t);
              return key == null || !_splitKeys.contains(key);
            },
          ),
        );

  bool _futureExpanded = false;

  /// Row to scroll to after Go To Other Side (read while building).
  String? _revealId;
  final _futureListKey = GlobalKey();
  final _pastListKey = GlobalKey();
  final _expandedSplits = <String>{};

  List<_MobileEntry> get _mobileEntriesList => _memo(
    '_mobileEntries',
    [
      _filteredTransactions,
      _futureExpanded,
      _scheduled,
      _searchController.text,
      _selectedAccount,
      ..._dataDeps,
    ],
    () => _mobileEntries(
      _filteredTransactions,
      _splitKeys,
      futureExpanded: _futureExpanded,
      scheduled: _upcomingScheduledRows().rows,
    ),
  );

  /// The transaction list on a phone (see mobile.dart).
  List<Widget> _buildMobileTransactionSlivers() {
    if (_transactions.isEmpty) {
      return [
        SliverPadding(
          padding: const EdgeInsets.all(18),
          sliver: SliverToBoxAdapter(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Δεν υπάρχουν δεδομένα ακόμη. Συνδεθείτε στον '
                        'συγχρονισμό από το μενού (☰).',
                      ),
                    ),
                  ),
          ),
        ),
      ];
    }
    final account = _selectedAccount;
    var clearedCents = 0;
    var workingCents = 0;
    if (account != null) {
      final now = DateTime.now();
      for (final transaction in _transactions) {
        if (transaction.account != account || transaction.date.isAfter(now)) {
          continue;
        }
        workingCents += transaction.netCents;
        final status = transaction.cleared.toLowerCase();
        if (status == 'cleared' || status == 'reconciled') {
          clearedCents += transaction.netCents;
        }
      }
    }
    final entries = _mobileEntriesList;
    final repeatLabels = _upcomingScheduledRows().labels;
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        sliver: SliverToBoxAdapter(
          child: Column(
            children: [
              _MobileAccountHeader(
                account: account,
                accounts: _accounts,
                currency: _currency,
                clearedCents: clearedCents,
                workingCents: workingCents,
                onAccountChanged: (value) => setState(() {
                  _selectedAccount = value;
                }),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _searchController,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Αναζήτηση...',
                  isDense: true,
                  suffixIcon: _searchController.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () =>
                              setState(() => _searchController.clear()),
                        ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                _ErrorBanner(message: _error!),
              ],
            ],
          ),
        ),
      ),
      if (entries.isEmpty)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(30),
            child: Center(child: Text('Δεν βρέθηκαν συναλλαγές.')),
          ),
        ),
      SliverList.builder(
        itemCount: entries.length,
        itemBuilder: (context, index) => switch (entries[index]) {
          final _MobileFutureHeader header => _MobileFutureHeaderRow(
            header: header,
            currency: _currency,
            onTap: _toggleMobileFuture,
          ),
          final _MobileDayHeader header => _MobileDayHeaderRow(
            header: header,
            currency: _currency,
          ),
          final _MobileTransactionEntry entry => _MobileTransactionTile(
            entry: entry,
            currency: _currency,
            showAccount: account == null,
            hasImage: _transactionImages.containsKey(entry.transaction),
            expanded: _expandedSplits.contains(_splitKeyOf(entry.transaction)),
            onToggleExpand: () => setState(() {
              final key = _splitKeyOf(entry.transaction);
              if (key != null && !_expandedSplits.remove(key)) {
                _expandedSplits.add(key);
              }
            }),
            repeatLabel: repeatLabels[entry.transaction.id],
            onTap: () => _isScheduledRow(entry.transaction)
                ? _mobileScheduledMenu(entry)
                : entry.splitParts == null
                ? _openMobileEditor(entry.transaction)
                : _openMobileSplit(entry.splitParts!),
            onLongPress: () => _isScheduledRow(entry.transaction)
                ? _mobileScheduledMenu(entry)
                : _mobileRowMenu(entry),
            // Of a split, all the parts.
            onClearedTap: () => _toggleTransactionCleared(entry.transaction),
          ),
        },
      ),
      // Room for the floating button over the last row.
      const SliverToBoxAdapter(child: SizedBox(height: 88)),
    ];
  }

  /// Adds ([transaction] null) or edits a transaction in a full-screen form.
  /// Saving goes through the inline-edit logic, so transfers get their
  /// counterpart as on the desktop.
  Future<void> _openMobileEditor(Transaction? transaction) async {
    final isNew = transaction == null;
    final initial =
        transaction ??
        Transaction(
          account: _selectedAccount ?? _firstAccount(_transactions) ?? '',
          flag: '',
          date: DateUtils.dateOnly(DateTime.now()),
          payee: '',
          category: '',
          categoryGroup: '',
          memo: '',
          outflowCents: 0,
          inflowCents: 0,
          cleared: 'Uncleared',
        );
    final result = await Navigator.of(context).push<_MobileEditResult>(
      MaterialPageRoute(
        fullscreenDialog: isNew,
        builder: (context) => _MobileTransactionEditor(
          initial: initial,
          isNew: isNew,
          accounts: _activeAccounts(initial.account),
          payees: _payees,
          categories: _categories,
          onCreateCategory: _createCategory,
          image: isNew ? null : _transactionImages[initial],
          onPickImage: isNew
              ? null
              : () async {
                  await _pickTransactionImage(initial);
                  return _transactionImages[initial];
                },
          onRemoveImage: isNew ? null : () => _removeTransactionImage(initial),
        ),
      ),
    );
    if (result == null || !mounted) return;
    switch (result) {
      case _MobileDeleted():
        await _deleteTransaction(initial, null);
      case _MobileDuplicate():
        await _duplicateTransaction(initial, null);
      case _MobileSaved(:final transaction):
        setState(() {
          _resetEditingState();
          _isCreatingTransaction = isNew;
          _editingOriginal = initial;
          _editingDraft = transaction;
        });
        _saveInlineEdit();
        setState(_selectedTransactions.clear);
    }
  }

  Future<void> _openMobileSplit(List<Transaction> parts) async {
    final action = await showModalBottomSheet<_MobileRowAction>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => _MobileSplitSheet(
        parts: parts,
        currency: _currency,
        onEnterNow: _canEnterNow(parts)
            ? () => Navigator.pop(sheetContext, _MobileRowAction.enterNow)
            : null,
        onDuplicate: () =>
            Navigator.pop(sheetContext, _MobileRowAction.duplicate),
        onMakeRepeating: () =>
            Navigator.pop(sheetContext, _MobileRowAction.makeRepeating),
        onDelete: () => Navigator.pop(sheetContext, _MobileRowAction.delete),
      ),
    );
    if (action == null || !mounted) return;
    await _mobileRowAction(action, parts.first, parts);
  }

  Future<void> _mobileRowMenu(_MobileTransactionEntry entry) async {
    final parts = entry.splitParts ?? [entry.transaction];
    final action = await _showMobileRowMenu(
      context,
      canEnterNow: _canEnterNow(parts),
    );
    if (action == null || !mounted) return;
    await _mobileRowAction(action, entry.transaction, entry.splitParts);
  }

  Future<void> _mobileScheduledMenu(_MobileTransactionEntry entry) async {
    final item = _scheduledOf(entry.transaction);
    if (item == null) return;
    final action = await _showMobileScheduledMenu(
      context,
      title:
          '${entry.transaction.payee} · '
          '${_dateFormat.format(item.nextDate)}',
      once: item.frequency == Frequency.once,
    );
    if (action == null || !mounted) return;
    switch (action) {
      case _MobileScheduledAction.enter:
        _enterScheduled(item);
      case _MobileScheduledAction.skip:
        await _skipScheduled(item);
      case _MobileScheduledAction.edit:
        entry.splitParts == null
            ? await _editScheduled(item)
            : await _editScheduledGroup(item);
      case _MobileScheduledAction.delete:
        await _deleteScheduled(item);
    }
  }

  Future<void> _mobileRowAction(
    _MobileRowAction action,
    Transaction transaction,
    List<Transaction>? splitParts,
  ) async => switch (action) {
    _MobileRowAction.enterNow => _enterNow(splitParts ?? [transaction]),
    _MobileRowAction.makeRepeating => await _makeRepeating(transaction),
    _MobileRowAction.duplicate => await _duplicateTransaction(
      transaction,
      splitParts,
    ),
    _MobileRowAction.delete => await _deleteTransaction(
      transaction,
      splitParts,
    ),
  };

  Widget _buildDashboard() {
    if (_transactions.isEmpty) return _EmptyState(onImport: _importRegister);
    final groupedBalances = _groupedBalances;
    final accountCount = _accountBalances.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PageTitle(
          title: 'Επισκόπηση',
          subtitle: 'Η συνολική εικόνα των οικονομικών σου.',
        ),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth > 800 ? 3 : 1;
            return GridView.count(
              crossAxisCount: columns,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
              childAspectRatio: columns == 1 ? 3.6 : 1.65,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _MetricCard(
                  horizontal: columns == 1,
                  label: 'Καθαρή μεταβολή',
                  value: _currency.format(_netChange),
                  icon: Icons.account_balance_wallet_outlined,
                  color: const Color(0xFF159A9C),
                ),
                _MetricCard(
                  horizontal: columns == 1,
                  label: 'Συνολικές εισροές',
                  value: _currency.format(_totalInflow),
                  icon: Icons.arrow_downward_rounded,
                  color: const Color(0xFF2D8A5F),
                ),
                _MetricCard(
                  horizontal: columns == 1,
                  label: 'Συνολικές εκροές',
                  value: _currency.format(_totalOutflow),
                  icon: Icons.arrow_upward_rounded,
                  color: const Color(0xFFD45D4C),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 28),
        _SectionHeading(
          title: 'Οικονομικές κατηγορίες',
          action: '$accountCount λογαριασμοί',
        ),
        const SizedBox(height: 12),
        ...accountTypeOrder
            .where((type) => groupedBalances[type]?.isNotEmpty ?? false)
            .map(
              (type) => Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: _AccountGroupCard(
                  type: type,
                  entries: groupedBalances[type]!,
                  collapsed: _collapsedGroups.contains(type),
                  onToggle: (collapsed) => _setGroupCollapsed(type, collapsed),
                ),
              ),
            ),
      ],
    );
  }

  List<Widget> _buildTransactionSlivers() {
    if (_selectedAccount != null) return _buildAccountSlivers();
    final now = DateTime.now();
    final transactions = _view.apply(_filteredTransactions, now);
    final upcoming = _upcomingScheduledRows();
    final futureTransactions = _withUpcomingRows(
      transactions
          .where((transaction) => transaction.date.isAfter(now))
          .toList(),
      _shownScheduledRows(upcoming.rows),
    );
    final hidden = _hiddenColumns;
    final pastTransactions = transactions
        .where((transaction) => !transaction.date.isAfter(DateTime.now()))
        .toList();
    return [
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _PageTitle(
              title: 'Όλοι οι λογαριασμοί',
              subtitle: 'Αναζήτηση και έλεγχος του ιστορικού σου.',
            ),
            const SizedBox(height: 20),
            _buildBalanceCard(_transactions),
            const SizedBox(height: 14),
            _buildListToolbar(null),
            const SizedBox(height: 14),
            if (_error != null) _ErrorBanner(message: _error!),
            const SizedBox(height: 10),
          ],
        ),
      ),
      if (transactions.isEmpty)
        const SliverToBoxAdapter(
          child: Card(
            child: Padding(
              padding: EdgeInsets.all(30),
              child: Center(child: Text('Δεν βρέθηκαν συναλλαγές.')),
            ),
          ),
        ),
      if (futureTransactions.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: _TransactionGroupHeader(
            title: _futureTitle(futureTransactions),
            count: _countTransactions(futureTransactions, _transferMerges),
            collapsed: _futureTransactionsCollapsed,
            onToggle: () =>
                _setFutureTransactionsCollapsed(!_futureTransactionsCollapsed),
          ),
        ),
        if (!_futureTransactionsCollapsed)
          _TransactionTable(
            transactions: futureTransactions,
            listKey: _futureListKey,
            revealId: _revealId,
            repeatLabels: upcoming.labels,
            transferMerges: _transferMerges,
            hiddenColumns: hidden,
            showAccount: true,
            currency: _currency,
            dateFormat: _dateFormat,
            onStatusChanged: _toggleTransactionCleared,
            columnWidths: _shownColumnWidths,
            onColumnWidthChanged: _setColumnWidth,
            sortColumnIndex: _transactionSortColumn,
            sortAscending: _transactionSortAscending,
            onSort: _sortTransactions,
            selectedTransactions: _selectedTransactions,
            onTransactionSelected: _setTransactionSelected,
            onSplitSelected: _setSplitSelected,
            onFlagPressed: _cycleFlag,
            collapsedSplits: _collapsedSplits,
            onSplitToggled: _setSplitCollapsed,
            scheduled: true,
            transactionImages: _transactionImages,
            onImageDoubleTap: _pickTransactionImage,
            onImageDelete: _removeTransactionImage,
            onContextMenu: _showTransactionMenu,
            editingTransaction: _editingDraft,
            onEdit: _requestInlineEdit,
            editingSplitKey: _editingSplitKey,
            editingSplitDraft: _editingSplitDraft,
            onEditChanged: _updateInlineEdit,
            onEditSave: _commitAndSave,
            onEditCancel: _cancelInlineEdit,
            highlightEditing: false,
            availableCategories: _categories,
            onCreateCategory: _createCategory,
            availablePayees: _payees,
            onEditSplitAmount: _updateInlineSplitAmount,
            onEditAddSplit: _addInlineSplit,
            onNewDatePressed: _pickNewDate,
            editVersion: _editVersion,
            editingDirty: _isEditDirty,
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
      ],
      if (pastTransactions.isNotEmpty || _isCreatingTransaction)
        _TransactionTable(
          transactions: pastTransactions,
          listKey: _pastListKey,
          revealId: _revealId,
          transferMerges: _transferMerges,
          hiddenColumns: hidden,
          showAccount: true,
          currency: _currency,
          dateFormat: _dateFormat,
          onStatusChanged: _toggleTransactionCleared,
          columnWidths: _shownColumnWidths,
          onColumnWidthChanged: _setColumnWidth,
          sortColumnIndex: _transactionSortColumn,
          sortAscending: _transactionSortAscending,
          onSort: _sortTransactions,
          selectedTransactions: _selectedTransactions,
          onTransactionSelected: _setTransactionSelected,
          onSplitSelected: _setSplitSelected,
          onFlagPressed: _cycleFlag,
          collapsedSplits: _collapsedSplits,
          onSplitToggled: _setSplitCollapsed,
          scheduled: false,
          transactionImages: _transactionImages,
          onImageDoubleTap: _pickTransactionImage,
          onImageDelete: _removeTransactionImage,
          onContextMenu: _showTransactionMenu,
          editingTransaction: _editingDraft,
          onEdit: _requestInlineEdit,
          editingSplitKey: _editingSplitKey,
          editingSplitDraft: _editingSplitDraft,
          onEditChanged: _updateInlineEdit,
          onEditSave: _commitAndSave,
          onEditCancel: _cancelInlineEdit,
          highlightEditing: false,
          availableCategories: _categories,
          onCreateCategory: _createCategory,
          availablePayees: _payees,
          onEditSplitAmount: _updateInlineSplitAmount,
          onEditAddSplit: _addInlineSplit,
          onNewDatePressed: _pickNewDate,
          editVersion: _editVersion,
          editingDirty: _isEditDirty,
          showNewTransaction: true,
          onNewCategoryPressed: _chooseNewCategory,
        ),
      if (transactions.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              '${_countTransactions(transactions, _transferMerges)} από '
              '${_countTransactions(_transactions, _transferMerges)} συναλλαγών',
              style: TextStyle(color: Colors.blueGrey.shade600),
            ),
          ),
        ),
    ];
  }

  /// Cleared, uncleared and working balance of [transactions] up to today.
  Widget _buildBalanceCard(Iterable<Transaction> transactions) {
    final now = DateTime.now();
    var clearedCents = 0;
    var workingCents = 0;
    for (final item in transactions) {
      if (item.date.isAfter(now)) continue;
      workingCents += item.netCents;
      final status = item.cleared.toLowerCase();
      if (status == 'cleared' || status == 'reconciled') {
        clearedCents += item.netCents;
      }
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _AccountBalanceMetric(
                label: 'Cleared Balance',
                value: _currency.format(fromCents(clearedCents)),
              ),
              const _BalanceOperator(operator: '+'),
              _AccountBalanceMetric(
                label: 'Uncleared Balance',
                value: _currency.format(fromCents(workingCents - clearedCents)),
              ),
              const _BalanceOperator(operator: '='),
              _AccountBalanceMetric(
                label: 'Working Balance',
                value: _currency.format(fromCents(workingCents)),
                emphasized: true,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The controls above the list, of one account or (null) of all of them.
  Widget _buildListToolbar(String? account) {
    final allCollapsed =
        _splitKeys.isNotEmpty && _splitKeys.every(_collapsedSplits.contains);
    return Row(
      children: [
        // View and search stay at the right edge.
        Expanded(
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: _beginAddTransaction,
                icon: const Icon(Icons.add),
                label: const Text('Προσθήκη συναλλαγής'),
              ),
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
                OutlinedButton.icon(
                  onPressed: _importBankFile,
                  icon: const Icon(Icons.account_balance),
                  label: const Text('Import Τράπεζας'),
                ),
              TextButton.icon(
                onPressed: null,
                icon: const Icon(Icons.undo),
                label: const Text('Undo'),
              ),
              TextButton.icon(
                onPressed: null,
                icon: const Icon(Icons.redo),
                label: const Text('Redo'),
              ),
              OutlinedButton.icon(
                onPressed: _splitKeys.isEmpty ? null : _toggleAllSplits,
                icon: Icon(
                  allCollapsed ? Icons.unfold_more : Icons.unfold_less,
                ),
                label: Text(allCollapsed ? 'Expand splits' : 'Collapse splits'),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        OutlinedButton.icon(
          onPressed: () => _openViewOptions(account),
          icon: const Icon(Icons.arrow_drop_down),
          iconAlignment: IconAlignment.end,
          label: Text(_viewButtonLabel(_view)),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 250,
          child: TextField(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Αναζήτηση',
              isDense: true,
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildAccountSlivers() {
    final account = _selectedAccount!;
    final now = DateTime.now();
    final transactions = _view.apply(_filteredTransactions, now);
    final current = transactions
        .where((transaction) => !transaction.date.isAfter(now))
        .toList();
    final upcoming = _upcomingScheduledRows();
    final future = _withUpcomingRows(
      transactions
          .where((transaction) => transaction.date.isAfter(now))
          .toList(),
      _shownScheduledRows(upcoming.rows),
    );
    final hidden = _hiddenColumns;
    final balances = _runningBalances;
    return [
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            account,
                            style: const TextStyle(
                              fontSize: 25,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF102A43),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.star_border,
                            color: Colors.blueGrey.shade400,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        accountTypeLabel(classifyAccount(account)),
                        style: TextStyle(color: Colors.blueGrey.shade600),
                      ),
                      if (_staleBankAccounts.containsKey(account)) ...[
                        const SizedBox(height: 6),
                        Chip(
                          avatar: const Icon(
                            Icons.update,
                            size: 18,
                            color: _kPendingColor,
                          ),
                          backgroundColor: const Color(0xFFFFF1E0),
                          label: Text(
                            _staleBankText(
                              _staleBankAccounts[account],
                              _dateFormat,
                            ),
                            style: const TextStyle(
                              color: _kPendingColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () {},
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Επεξεργασία'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => _reconcileAccount(account),
                  child: const Text('Reconcile'),
                ),
              ],
            ),
            const SizedBox(height: 20),
            // The balances are the account's, whatever the list shows.
            _buildBalanceCard(
              _transactions.where((item) => item.account == account),
            ),
            const SizedBox(height: 14),
            _buildListToolbar(account),
            const SizedBox(height: 16),
            if (_error != null) _ErrorBanner(message: _error!),
          ],
        ),
      ),
      if (future.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: _TransactionGroupHeader(
            title: _futureTitle(future),
            count: _countTransactions(future),
            collapsed: _futureTransactionsCollapsed,
            onToggle: () =>
                _setFutureTransactionsCollapsed(!_futureTransactionsCollapsed),
          ),
        ),
        if (!_futureTransactionsCollapsed)
          _TransactionTable(
            transactions: future,
            listKey: _futureListKey,
            revealId: _revealId,
            repeatLabels: upcoming.labels,
            hiddenColumns: hidden,
            balances: balances,
            currency: _currency,
            dateFormat: _dateFormat,
            onStatusChanged: _toggleTransactionCleared,
            columnWidths: _shownColumnWidths,
            onColumnWidthChanged: _setColumnWidth,
            sortColumnIndex: _transactionSortColumn,
            sortAscending: _transactionSortAscending,
            onSort: _sortTransactions,
            selectedTransactions: _selectedTransactions,
            onTransactionSelected: _setTransactionSelected,
            onSplitSelected: _setSplitSelected,
            onFlagPressed: _cycleFlag,
            collapsedSplits: _collapsedSplits,
            onSplitToggled: _setSplitCollapsed,
            scheduled: true,
            transactionImages: _transactionImages,
            onImageDoubleTap: _pickTransactionImage,
            onImageDelete: _removeTransactionImage,
            onContextMenu: _showTransactionMenu,
            editingTransaction: _editingDraft,
            onEdit: _requestInlineEdit,
            editingSplitKey: _editingSplitKey,
            editingSplitDraft: _editingSplitDraft,
            onEditChanged: _updateInlineEdit,
            onEditSave: _commitAndSave,
            onEditCancel: _cancelInlineEdit,
            highlightEditing: false,
            availableCategories: _categories,
            onCreateCategory: _createCategory,
            availablePayees: _payees,
            onEditSplitAmount: _updateInlineSplitAmount,
            onEditAddSplit: _addInlineSplit,
            onNewDatePressed: _pickNewDate,
            editVersion: _editVersion,
            editingDirty: _isEditDirty,
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
      ],
      if (current.isEmpty && !_isCreatingTransaction)
        const SliverToBoxAdapter(
          child: Card(
            child: Padding(
              padding: EdgeInsets.all(30),
              child: Center(child: Text('Δεν βρέθηκαν συναλλαγές.')),
            ),
          ),
        )
      else
        _TransactionTable(
          transactions: current,
          listKey: _pastListKey,
          revealId: _revealId,
          hiddenColumns: hidden,
          balances: balances,
          currency: _currency,
          dateFormat: _dateFormat,
          onStatusChanged: _toggleTransactionCleared,
          columnWidths: _shownColumnWidths,
          onColumnWidthChanged: _setColumnWidth,
          sortColumnIndex: _transactionSortColumn,
          sortAscending: _transactionSortAscending,
          onSort: _sortTransactions,
          selectedTransactions: _selectedTransactions,
          onTransactionSelected: _setTransactionSelected,
          onSplitSelected: _setSplitSelected,
          onFlagPressed: _cycleFlag,
          collapsedSplits: _collapsedSplits,
          onSplitToggled: _setSplitCollapsed,
          scheduled: false,
          transactionImages: _transactionImages,
          onImageDoubleTap: _pickTransactionImage,
          onImageDelete: _removeTransactionImage,
          onContextMenu: _showTransactionMenu,
          editingTransaction: _editingDraft,
          onEdit: _requestInlineEdit,
          editingSplitKey: _editingSplitKey,
          editingSplitDraft: _editingSplitDraft,
          onEditChanged: _updateInlineEdit,
          onEditSave: _commitAndSave,
          onEditCancel: _cancelInlineEdit,
          highlightEditing: false,
          availableCategories: _categories,
          onCreateCategory: _createCategory,
          availablePayees: _payees,
          onEditSplitAmount: _updateInlineSplitAmount,
          onEditAddSplit: _addInlineSplit,
          showNewTransaction: true,
          onNewDatePressed: _pickNewDate,
          editVersion: _editVersion,
          editingDirty: _isEditDirty,
          onNewCategoryPressed: _chooseNewCategory,
        ),
    ];
  }

  Future<void> _loadCollapsedBudgetGroups() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final groups = preferences.getStringList('budget-collapsed-groups');
      if (!mounted || groups == null) return;
      setState(() => _collapsedBudgetGroups.addAll(groups));
    } catch (_) {}
  }

  Future<void> _toggleBudgetGroup(String group) async {
    setState(() {
      if (!_collapsedBudgetGroups.remove(group)) {
        _collapsedBudgetGroups.add(group);
      }
    });
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setStringList(
        'budget-collapsed-groups',
        _collapsedBudgetGroups.toList(),
      );
    } catch (_) {}
  }

  /// Gives categories the amounts of [amounts] in [month].
  void _assign(DateTime month, Map<String, int> amounts) {
    if (!mounted || amounts.isEmpty) return;
    setState(() {
      _assigned = {
        ..._assigned,
        month: {...?_assigned[month], ...amounts},
      };
      _budgetRevision++;
    });
    final repository = _repository;
    if (repository != null) {
      _enqueueWrite(() => repository.saveAssigned(month, amounts));
    }
  }

  Widget _buildInvestments() {
    final repository = _repository;
    if (repository == null) return _EmptyState(onImport: _importRegister);
    return _InvestmentsPage(
      repository: repository,
      revision: _budgetRevision,
      write: (write) => _enqueueWrite(write),
      fetch: widget.fetchQuotes,
      currency: _currency,
      tableMissing: _syncService?.investmentTablesMissing ?? false,
      accounts: _accounts,
      applyValue: _applyInvestmentValue,
    );
  }

  /// Brings [account] to [targetCents] with the day's adjustment; a large
  /// change is confirmed first. False when the user refused.
  Future<bool> _applyInvestmentValue(String account, int targetCents) async {
    if (_loading || _isEditing || !_accounts.contains(account)) return true;
    final plan = planValueAdjustment(
      transactions: _transactions,
      account: account,
      targetCents: targetCents,
      day: DateTime.now(),
    );
    final (:adjustment, :remove, :needsConfirmation, :differenceCents) = plan;
    if (adjustment == null && remove == null) return true;
    if (needsConfirmation) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Μεγάλη αλλαγή στην αξία'),
          content: Text(
            'Ο λογαριασμός «$account» θα αλλάξει κατά '
            '${_currency.format(fromCents(differenceCents))}, ώστε να '
            'γίνει ${_currency.format(fromCents(targetCents))}. '
            'Έλεγξε ότι οι τιμές είναι σωστές.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Όχι'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Ενημέρωση'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return false;
    }
    if (_isEditing) return true;
    setState(() {
      _mutateTransactions((list) {
        if (remove != null) list.removeWhere((item) => item.id == remove.id);
        if (adjustment != null) {
          final index = list.indexWhere((item) => item.id == adjustment.id);
          if (index >= 0) {
            list[index] = adjustment;
          } else {
            list.add(adjustment);
          }
        }
      });
    });
    return true;
  }

  /// Sets or removes (null) the target of a category.
  void _setTarget(String label, CategoryTarget? target) {
    if (!mounted || _targets[label] == target) return;
    setState(() {
      final targets = {..._targets};
      if (target == null) {
        targets.remove(label);
      } else {
        targets[label] = target;
      }
      _targets = targets;
      _budgetRevision++;
    });
    final repository = _repository;
    if (repository != null) {
      _enqueueWrite(() => repository.saveTarget(label, target));
    }
  }

  /// The budget page scrolls itself, so that its side panel stays in place.
  Widget _buildBudget(EdgeInsets padding) {
    if (_transactions.isEmpty) {
      return SingleChildScrollView(
        padding: padding,
        child: _EmptyState(onImport: _importRegister),
      );
    }
    final today = DateTime.now();
    final current = monthOf(today);
    final month =
        _budgetMonth ?? (current.isBefore(budgetStart) ? budgetStart : current);
    final snapshot = _memo(
      '_budget',
      [..._dataDeps, _budgetRevision, month],
      () => computeBudget(
        _transactions,
        month: month,
        today: today,
        assigned: _assigned,
      ),
    );
    final entries = _memo(
      '_budgetTransactions',
      [..._dataDeps, month],
      () => budgetTransactions(_transactions, month: month, today: today),
    );
    return _BudgetPage(
      padding: padding,
      assigned: _assigned,
      targets: _targets,
      onTarget: _setTarget,
      recompute: (amounts) => computeBudget(
        _transactions,
        month: month,
        today: today,
        assigned: {
          ..._assigned,
          month: {...?_assigned[month], ...amounts},
        },
      ),
      transactions: entries,
      onAssign: (amounts) => _assign(month, amounts),
      tableMissing: _syncService?.budgetTableMissing ?? false,
      month: month,
      today: today,
      snapshot: snapshot,
      categories: _categories,
      collapsed: _collapsedBudgetGroups,
      currency: _currency,
      onMonth: (value) => setState(() => _budgetMonth = value),
      onToggleGroup: _toggleBudgetGroup,
      shown: _shownBudgetRows[month] ?? const {},
      onShow: (label) =>
          setState(() => (_shownBudgetRows[month] ??= {}).add(label)),
      onNewCategory: _storeCategory,
      onShowTransactions: _openCategoryWindow,
    );
  }

  /// The category (`Group: Name`) whose transactions window is open.
  String? _categoryWindow;

  /// The account that was open before it, put back when it closes.
  String? _accountBeforeWindow;
  Rect? _categoryWindowRect;
  List<double> _categoryColumnWidths = _defaultColumnWidths;

  static const _windowRectKey = 'category-window';
  static const _windowWidthsKey = 'category-window-column-widths';

  Future<void> _loadCategoryWindow() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final rect = preferences.getStringList(_windowRectKey);
      final widths = preferences.getStringList(_windowWidthsKey);
      if (!mounted) return;
      setState(() {
        if (rect != null && rect.length == 4) {
          final [left, top, width, height] = rect.map(double.parse).toList();
          _categoryWindowRect = Rect.fromLTWH(left, top, width, height);
        }
        if (widths != null && widths.length == _defaultColumnWidths.length) {
          _categoryColumnWidths = widths.map(double.parse).toList();
        }
      });
    } catch (_) {}
  }

  Future<void> _saveCategoryWindowRect(Rect rect) async {
    _categoryWindowRect = rect;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(_windowRectKey, [
      for (final value in [rect.left, rect.top, rect.width, rect.height])
        '$value',
    ]);
  }

  void _openCategoryWindow(String label) {
    setState(() {
      if (_categoryWindow == null) _accountBeforeWindow = _selectedAccount;
      // As in the list of all the accounts, without filters.
      _selectedAccount = null;
      _searchController.clear();
      _categoryWindow = label;
    });
  }

  void _closeCategoryWindow() {
    setState(() {
      _selectedAccount = _accountBeforeWindow;
      _categoryWindow = null;
    });
  }

  /// The transactions of [label], as on an account's page but without the
  /// category column, and only to look at.
  Widget _buildCategoryWindow(String label) {
    final now = DateTime.now();
    final position = {
      for (final (index, item) in _transactions.indexed) item.id: index,
    };
    final transactions = categoryTransactions(_transactions, label);
    _sortAsChosen(transactions, position);
    final upcoming = _upcomingScheduledRows();
    final future = _withUpcomingRows(
      transactions.where((item) => item.date.isAfter(now)).toList(),
      [
        for (final row in upcoming.rows)
          if (categoryLabel(row) == label) row,
      ],
    );
    final past = transactions.where((item) => !item.date.isAfter(now)).toList();
    return _FloatingWindow(
      key: ValueKey('category-window:$label'),
      title: label.substring(label.indexOf(':') + 1).trim(),
      initial: _categoryWindowRect,
      onRect: _saveCategoryWindowRect,
      onClose: _closeCategoryWindow,
      builder: (width) {
        // The category is the window's title.
        const hidden = {4};
        const skipped = {4, _kAccountColumn};
        List<double> fitted(List<double> widths, {int? keep}) {
          var rest = _gridWidth(widths, hidden: hidden);
          for (var index = 0; index < widths.length; index++) {
            if (!skipped.contains(index)) rest -= widths[index];
          }
          // Less the window's padding and the grid's border.
          return fitColumns(
            widths,
            width - 26 - rest,
            skipped: skipped,
            keep: keep,
          );
        }

        final widths = fitted(_categoryColumnWidths);
        Future<void> resize(int index, double value) async {
          final changed = [...widths];
          changed[index] = value.clamp(index < 2 ? 34.0 : 80.0, 420);
          final stored = fitted(changed, keep: index);
          setState(() => _categoryColumnWidths = stored);
          final preferences = await SharedPreferences.getInstance();
          await preferences.setStringList(_windowWidthsKey, [
            for (final item in stored) '$item',
          ]);
        }

        Widget table(List<Transaction> rows, {required bool scheduled}) =>
            _TransactionTable(
              readOnly: true,
              transactions: rows,
              repeatLabels: scheduled ? upcoming.labels : const {},
              hiddenColumns: hidden,
              currency: _currency,
              dateFormat: _dateFormat,
              columnWidths: widths,
              onColumnWidthChanged: resize,
              sortColumnIndex: _transactionSortColumn,
              sortAscending: _transactionSortAscending,
              onSort: _sortTransactions,
              collapsedSplits: _collapsedSplits,
              onSplitToggled: _setSplitCollapsed,
              scheduled: scheduled,
              transactionImages: _transactionImages,
              selectedTransactions: const {},
              editingTransaction: null,
              editingSplitKey: null,
              editingSplitDraft: null,
              highlightEditing: false,
              availableCategories: const [],
              // Never called while read only.
              onStatusChanged: (_) {},
              onTransactionSelected: (_, _) {},
              onSplitSelected: (_, _) {},
              onFlagPressed: (_) {},
              onImageDoubleTap: (_) {},
              onImageDelete: (_) async => false,
              onContextMenu: (_, _, _) {},
              onEdit: (_, [_]) {},
              onEditChanged: (_) {},
              onEditSave: () {},
              onEditCancel: () {},
              onCreateCategory: (_, _) async => null,
              onEditSplitAmount: (_, _) {},
              onEditAddSplit: () {},
            );

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(12),
              sliver: SliverMainAxisGroup(
                slivers: [
                  if (future.isEmpty && past.isEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.all(30),
                        child: Center(child: Text('Δεν βρέθηκαν συναλλαγές.')),
                      ),
                    ),
                  if (future.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: _TransactionGroupHeader(
                        title: _futureTitle(future),
                        count: _countTransactions(future),
                        collapsed: _futureTransactionsCollapsed,
                        onToggle: () => _setFutureTransactionsCollapsed(
                          !_futureTransactionsCollapsed,
                        ),
                      ),
                    ),
                    if (!_futureTransactionsCollapsed)
                      table(future, scheduled: true),
                    const SliverToBoxAdapter(child: SizedBox(height: 12)),
                  ],
                  if (past.isNotEmpty) table(past, scheduled: false),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildReports() {
    if (_transactions.isEmpty) return _EmptyState(onImport: _importRegister);
    if (_reportMode == 1) return _buildNetWorthReport();
    final categories = _categoryOutflows.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final max = categories.isEmpty ? 1.0 : categories.first.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PageTitle(
          title: 'Reports',
          subtitle: 'Πού κατευθύνθηκαν τα χρήματά σου.',
        ),
        const SizedBox(height: 18),
        _ReportSwitcher(
          selected: _reportMode,
          onChanged: (value) => setState(() => _reportMode = value),
        ),
        const SizedBox(height: 20),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Εκροές ανά ομάδα κατηγορίας',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 20),
                ...categories
                    .take(15)
                    .map(
                      (entry) => Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: _CategoryBar(
                          name: entry.key,
                          amount: entry.value,
                          maximum: max,
                          currency: _currency,
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNetWorthReport() {
    final points = _netWorthPoints;
    if (points.isEmpty) return const SizedBox.shrink();
    final selectedIndex =
        _hoveredNetWorthIndex != null && _hoveredNetWorthIndex! < points.length
        ? _hoveredNetWorthIndex!
        : points.length - 1;
    final selectedPoint = points[selectedIndex];
    final previous = selectedIndex > 0
        ? points[selectedIndex - 1]
        : selectedPoint;
    final change = selectedPoint.netWorth - previous.netWorth;
    final ratio = selectedPoint.assets == 0
        ? 0.0
        : selectedPoint.debts / selectedPoint.assets * 100;
    final range =
        '${DateFormat('MMMM yyyy', 'el_GR').format(points.first.month)} - '
        '${DateFormat('MMMM yyyy', 'el_GR').format(points.last.month)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PageTitle(
          title: 'Net Worth',
          subtitle: 'Η εξέλιξη της καθαρής θέσης σου στον χρόνο.',
        ),
        const SizedBox(height: 18),
        _ReportSwitcher(
          selected: _reportMode,
          onChanged: (value) => setState(() => _reportMode = value),
        ),
        const SizedBox(height: 14),
        Text(range, style: TextStyle(color: Colors.blueGrey.shade600)),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 150,
              child: Text(
                DateFormat('MMMM yyyy', 'en_US').format(selectedPoint.month),
                style: const TextStyle(color: Color(0xFF6B7280), fontSize: 14),
              ),
            ),
            _NetWorthSummary(
              point: selectedPoint,
              change: change,
              debtRatio: ratio,
              currency: _currency,
            ),
          ],
        ),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 18, 18, 12),
            child: SizedBox(
              height: math.max(520, MediaQuery.sizeOf(context).height - 360),
              width: double.infinity,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final chartWidth = constraints.maxWidth;
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: chartWidth,
                      child: MouseRegion(
                        onHover: (event) {
                          final plotWidth = chartWidth - 58;
                          final rawIndex =
                              ((event.localPosition.dx - 58) /
                                      math.max(1, plotWidth) *
                                      math.max(1, points.length - 1))
                                  .round()
                                  .clamp(0, points.length - 1);
                          final index = rawIndex.toInt();
                          if (_hoveredNetWorthIndex != index) {
                            setState(() => _hoveredNetWorthIndex = index);
                          }
                        },
                        onExit: (_) =>
                            setState(() => _hoveredNetWorthIndex = null),
                        child: CustomPaint(
                          painter: _NetWorthChartPainter(
                            points,
                            hoveredIndex: _hoveredNetWorthIndex,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
