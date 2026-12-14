part of '../main.dart';

/// The entry of a category list that adds a new category.
const _newCategoryOption = '\u0000new-category';

const _newCategoryLabel = 'Νέα κατηγορία';

/// YNAB's group of hidden categories; no list offers them.
const _hiddenCategoryGroup = 'Hidden Categories';

bool _isHiddenCategory(String label) =>
    label.startsWith('$_hiddenCategoryGroup:');

/// The group of a `Group: Name` label (empty without one).
String _groupOfLabel(String label) =>
    label.contains(':') ? label.substring(0, label.indexOf(':')).trim() : '';

/// Stores a new category after asking for it, and returns its `Group: Name`
/// label (null when cancelled). [name] and [group] are offered in the dialog.
typedef _CreateCategory = Future<String?> Function(String name, String group);

class _NewCategoryDialog extends StatefulWidget {
  const _NewCategoryDialog({
    required this.groups,
    required this.name,
    required this.group,
  });

  final List<String> groups;
  final String name;
  final String group;

  @override
  State<_NewCategoryDialog> createState() => _NewCategoryDialogState();
}

class _NewCategoryDialogState extends State<_NewCategoryDialog> {
  late final _name = TextEditingController(text: widget.name);
  late String _group = widget.groups.contains(widget.group)
      ? widget.group
      : widget.groups.first;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// A colon separates the group from the name in labels.
  bool get _valid => _name.text.trim().isNotEmpty && !_name.text.contains(':');

  void _save() {
    if (_valid) Navigator.pop(context, '$_group: ${_name.text.trim()}');
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text(_newCategoryLabel),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Όνομα κατηγορίας',
              errorText: _name.text.contains(':')
                  ? 'Χωρίς τον χαρακτήρα «:»'
                  : null,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _group,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Ομάδα'),
            items: [
              for (final group in widget.groups)
                DropdownMenuItem(value: group, child: Text(group)),
            ],
            onChanged: (value) {
              if (value != null) _group = value;
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Άκυρο'),
      ),
      FilledButton(
        onPressed: _valid ? _save : null,
        child: const Text('Αποθήκευση'),
      ),
    ],
  );
}

/// The suggestions under a category field, with "new category" pinned on top.
/// It is the last of [options], so that Enter picks a matching category first.
class _CategoryOptions extends StatelessWidget {
  const _CategoryOptions({required this.options, required this.onSelected});

  final List<String> options;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final highlighted = AutocompleteHighlightedOption.of(context);
    Widget tile(int index) => Builder(
      builder: (context) {
        final isNew = options[index] == _newCategoryOption;
        if (index == highlighted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) Scrollable.ensureVisible(context);
          });
        }
        return InkWell(
          onTap: () => onSelected(options[index]),
          child: Container(
            color: index == highlighted ? Theme.of(context).focusColor : null,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: isNew
                ? Row(
                    children: [
                      Icon(
                        Icons.add_circle,
                        size: 18,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _newCategoryLabel,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  )
                : Text(options[index]),
          ),
        );
      },
    );
    return Align(
      alignment: Alignment.topLeft,
      child: Material(
        elevation: 4,
        color: Colors.white,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280, maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              tile(options.length - 1),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < options.length - 1; i++) tile(i),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
