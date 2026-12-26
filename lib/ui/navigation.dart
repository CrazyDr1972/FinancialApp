part of '../main.dart';

class _Navigation extends StatelessWidget {
  const _Navigation({
    required this.selected,
    required this.selectedAccount,
    required this.balances,
    required this.collapsedGroups,
    this.staleAccounts = const {},
    required this.sidebarWidth,
    required this.onSelect,
    required this.onAccountSelect,
    required this.onAllAccountsSelect,
    required this.onToggleGroup,
    required this.onWidthChanged,
    this.sync,
    this.onSyncTap,
    this.onQuit,
    this.scheduledDue = 0,
  });
  final int selected;
  final int scheduledDue;

  /// Accounts with no bank data for long (see [staleBankAccounts]).
  final Map<String, DateTime?> staleAccounts;
  final String? selectedAccount;
  final Map<AccountType, List<MapEntry<String, double>>> balances;
  final Set<AccountType> collapsedGroups;
  final double sidebarWidth;
  final ValueChanged<int> onSelect;
  final ValueChanged<String> onAccountSelect;
  final VoidCallback onAllAccountsSelect;
  final void Function(AccountType, bool) onToggleGroup;
  final ValueChanged<double> onWidthChanged;
  final SyncService? sync;
  final VoidCallback? onSyncTap;

  /// Ends the program (Windows, where closing the window only hides it).
  final VoidCallback? onQuit;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: sidebarWidth,
      child: Stack(
        children: [
          Container(
            color: const Color(0xFF102A43),
            padding: const EdgeInsets.fromLTRB(18, 28, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(left: 10, bottom: 38),
                  child: Row(
                    children: [
                      Icon(
                        Icons.account_balance_wallet,
                        color: Color(0xFF7FE0D4),
                        size: 28,
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Financial App',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                _NavItem(
                  icon: Icons.dashboard_outlined,
                  label: 'Επισκόπηση',
                  selected: selected == 0,
                  onTap: () => onSelect(0),
                ),
                _NavItem(
                  icon: Icons.receipt_long_outlined,
                  label: 'Συναλλαγές',
                  selected: selected == 1,
                  onTap: () => onSelect(1),
                ),
                _NavItem(
                  icon: Icons.savings_outlined,
                  label: 'Προϋπολογισμός',
                  selected: selected == 4,
                  onTap: () => onSelect(4),
                ),
                _NavItem(
                  icon: Icons.trending_up,
                  label: 'Επενδύσεις',
                  selected: selected == 5,
                  onTap: () => onSelect(5),
                ),
                _NavItem(
                  icon: Icons.insights_outlined,
                  label: 'Reports',
                  selected: selected == 2,
                  onTap: () => onSelect(2),
                ),
                _NavItem(
                  icon: Icons.event_repeat_outlined,
                  label: 'Προγραμματισμένες',
                  selected: selected == 3,
                  badge: scheduledDue,
                  onTap: () => onSelect(3),
                ),
                const Divider(color: Color(0x335E7792), height: 26),
                _NavItem(
                  icon: Icons.account_balance_wallet_outlined,
                  label: 'ΟΛΟΙ ΟΙ ΛΟΓΑΡΙΑΣΜΟΙ',
                  selected: selected == 1 && selectedAccount == null,
                  onTap: onAllAccountsSelect,
                ),
                Expanded(
                  child: _NavAccountList(
                    children: accountTypeOrder
                        .where((type) => balances[type]?.isNotEmpty ?? false)
                        .map(
                          (type) => _NavAccountGroup(
                            type: type,
                            entries: balances[type]!,
                            staleAccounts: staleAccounts,
                            collapsed: collapsedGroups.contains(type),
                            selectedAccount: selectedAccount,
                            onAccountSelect: onAccountSelect,
                            onToggle: (collapsed) =>
                                onToggleGroup(type, collapsed),
                          ),
                        )
                        .toList(),
                  ),
                ),
                if (sync != null) ...[
                  const Divider(color: Color(0x335E7792), height: 18),
                  _SyncStatusTile(sync: sync!, onTap: onSyncTap),
                ],
                if (onQuit != null)
                  TextButton.icon(
                    onPressed: onQuit,
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFB8C7D8),
                    ),
                    icon: const Icon(Icons.power_settings_new, size: 20),
                    label: const Text('Έξοδος'),
                  ),
              ],
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (details) =>
                    onWidthChanged(sidebarWidth + details.delta.dx),
                child: const SizedBox(width: 8),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The scrolling list of accounts, with a scrollbar that is always shown
/// while there is more than fits.
class _NavAccountList extends StatefulWidget {
  const _NavAccountList({required this.children});

  final List<Widget> children;

  @override
  State<_NavAccountList> createState() => _NavAccountListState();
}

class _NavAccountListState extends State<_NavAccountList> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawScrollbar(
    controller: _controller,
    thumbVisibility: true,
    thickness: 6,
    radius: const Radius.circular(3),
    thumbColor: const Color(0xFF5E7792),
    // Desktop would add a second scrollbar of its own.
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: SingleChildScrollView(
        controller: _controller,
        // Keeps the balances clear of the scrollbar.
        padding: const EdgeInsets.only(right: 12),
        child: Column(children: widget.children),
      ),
    ),
  );
}

class _NavAccountGroup extends StatelessWidget {
  const _NavAccountGroup({
    required this.type,
    required this.entries,
    required this.collapsed,
    required this.selectedAccount,
    required this.onAccountSelect,
    required this.onToggle,
    required this.staleAccounts,
  });

  final Map<String, DateTime?> staleAccounts;
  final AccountType type;
  final List<MapEntry<String, double>> entries;
  final bool collapsed;
  final String? selectedAccount;
  final ValueChanged<String> onAccountSelect;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final color = accountTypeColor(type);
    final total = entries.fold<double>(0, (sum, entry) => sum + entry.value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => onToggle(!collapsed),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 4, 5),
            child: Row(
              children: [
                Icon(
                  collapsed ? Icons.chevron_right : Icons.expand_more,
                  size: 17,
                  color: const Color(0xFF9FB3C8),
                ),
                Expanded(
                  child: Text(
                    uppercaseWithoutGreekTones(accountTypeLabel(type)),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF9FB3C8),
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: .6,
                    ),
                  ),
                ),
                Text(
                  NumberFormat.currency(
                    locale: 'el_GR',
                    symbol: '€',
                  ).format(total),
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!collapsed)
          ...entries.map(
            (entry) => _NavAccountItem(
              name: entry.key,
              balance: entry.value,
              stale: staleAccounts.containsKey(entry.key)
                  ? _staleBankText(
                      staleAccounts[entry.key],
                      DateFormat('d/M/yyyy'),
                    )
                  : null,
              selected: selectedAccount == entry.key,
              onTap: () => onAccountSelect(entry.key),
            ),
          ),
      ],
    );
  }
}

String _staleBankText(DateTime? last, DateFormat format) => last == null
    ? 'Δεν έχει ενημερωθεί ποτέ από την τράπεζα'
    : 'Χωρίς ενημέρωση από την τράπεζα από ${format.format(last)}';

class _NavAccountItem extends StatelessWidget {
  const _NavAccountItem({
    required this.name,
    required this.balance,
    required this.selected,
    required this.onTap,
    this.stale,
  });

  /// Why the account is marked, if it is.
  final String? stale;
  final String name;
  final double balance;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(8),
    onTap: onTap,
    child: Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFF2C5870) : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: selected ? Colors.white : const Color(0xFFD0DCE7),
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          if (stale != null) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: stale!,
              child: const Icon(
                Icons.update,
                size: 16,
                color: Color(0xFFF5B971),
              ),
            ),
          ],
          const SizedBox(width: 8),
          Text(
            NumberFormat.currency(locale: 'el_GR', symbol: '€').format(balance),
            style: TextStyle(
              color: selected ? Colors.white : const Color(0xFFD0DCE7),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ),
  );
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge = 0,
  });
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// A count shown at the end of the row when above zero.
  final int badge;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: ListTile(
      leading: Icon(
        icon,
        color: selected ? const Color(0xFF7FE0D4) : const Color(0xFFB8C7D8),
      ),
      title: Text(
        label,
        style: TextStyle(
          color: selected ? Colors.white : const Color(0xFFB8C7D8),
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      trailing: badge > 0
          ? Badge(
              backgroundColor: const Color(0xFFF5B971),
              textColor: const Color(0xFF102A43),
              label: Text('$badge'),
            )
          : null,
      selected: selected,
      selectedTileColor: const Color(0xFF1E4B63),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onTap: onTap,
    ),
  );
}

/// Sync state at the foot of the sidebar; opens sign-in or sync details.
class _SyncStatusTile extends StatelessWidget {
  const _SyncStatusTile({required this.sync, this.onTap});
  final SyncService sync;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sync,
    builder: (context, _) {
      final lastSync = sync.lastSync;
      final (
        IconData icon,
        Color color,
        String title,
        String detail,
      ) = switch (sync.state) {
        SyncState.off => (
          Icons.cloud_off_outlined,
          const Color(0xFF8FA6BF),
          'Συγχρονισμός ανενεργός',
          'Πατήστε για σύνδεση',
        ),
        SyncState.syncing => (
          Icons.cloud_sync_outlined,
          const Color(0xFF7FE0D4),
          'Συγχρονισμός…',
          sync.email ?? '',
        ),
        SyncState.idle => (
          Icons.cloud_done_outlined,
          const Color(0xFF7FE0D4),
          'Συγχρονισμένο',
          lastSync == null
              ? sync.email ?? ''
              : 'στις ${DateFormat('HH:mm').format(lastSync)}',
        ),
        SyncState.error => (
          Icons.sync_problem_outlined,
          const Color(0xFFF5B971),
          'Σφάλμα συγχρονισμού',
          sync.error ?? '',
        ),
      };
      return InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (detail.isNotEmpty)
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF8FA6BF),
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
