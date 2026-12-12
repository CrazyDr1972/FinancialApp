part of '../main.dart';

/// One line of a [_showContextMenu] menu: an action, a submenu, or a divider.
class _MenuEntry {
  const _MenuEntry({
    required this.label,
    this.icon,
    this.iconColor,
    this.onSelect,
    this.children,
    this.enabled = true,
  }) : divider = false;

  const _MenuEntry.divider()
    : label = '',
      icon = null,
      iconColor = null,
      onSelect = null,
      children = null,
      enabled = true,
      divider = true;

  final String label;
  final IconData? icon;
  final Color? iconColor;
  final VoidCallback? onSelect;
  final List<_MenuEntry>? children;
  final bool enabled;
  final bool divider;

  double get height => divider ? 9 : _menuRowHeight;
}

const double _menuRowHeight = 36;
const double _menuWidth = 240;

/// Shows a YNAB-style menu with cascading submenus at [position] (global) and
/// runs the chosen entry's `onSelect` once the menu has closed.
Future<void> _showContextMenu(
  BuildContext context,
  Offset position,
  List<_MenuEntry> entries,
) async {
  final chosen = await showGeneralDialog<VoidCallback>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Μενού',
    barrierColor: Colors.transparent,
    transitionDuration: Duration.zero,
    pageBuilder: (context, _, _) =>
        _ContextMenuLayer(position: position, entries: entries),
  );
  chosen?.call();
}

class _ContextMenuLayer extends StatefulWidget {
  const _ContextMenuLayer({required this.position, required this.entries});

  final Offset position;
  final List<_MenuEntry> entries;

  @override
  State<_ContextMenuLayer> createState() => _ContextMenuLayerState();
}

class _ContextMenuLayerState extends State<_ContextMenuLayer> {
  /// Index chosen at each depth; `_path[0]` is the open row of the root menu.
  final List<int> _path = [];

  void _open(int depth, int index) {
    setState(() {
      _path
        ..length = depth
        ..add(index);
    });
  }

  void _closeFrom(int depth) {
    if (_path.length > depth) setState(() => _path.length = depth);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final panels = <Widget>[];
    var entries = widget.entries;
    var left = widget.position.dx;
    var top = widget.position.dy;
    for (var depth = 0; depth <= _path.length; depth++) {
      final contentHeight =
          entries.fold<double>(0, (sum, entry) => sum + entry.height) + 12;
      final height = math.min(contentHeight, size.height - 16);
      final panelLeft = math.max(
        8.0,
        math.min(left, size.width - _menuWidth - 8),
      );
      final panelTop = math.max(8.0, math.min(top, size.height - height - 8));
      final openIndex = depth < _path.length ? _path[depth] : null;
      panels.add(
        Positioned(
          left: panelLeft,
          top: panelTop,
          width: _menuWidth,
          height: height,
          child: Material(
            elevation: 8,
            borderRadius: BorderRadius.circular(10),
            color: Colors.white,
            clipBehavior: Clip.antiAlias,
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 6),
              children: [
                for (var index = 0; index < entries.length; index++)
                  _row(depth, index, entries[index], openIndex == index),
              ],
            ),
          ),
        ),
      );
      if (openIndex == null) break;
      var offset = 6.0;
      for (var index = 0; index < openIndex; index++) {
        offset += entries[index].height;
      }
      final next = entries[openIndex].children;
      if (next == null) break;
      // Open to the right, or to the left when there is no room.
      left = panelLeft + _menuWidth + 4;
      if (left + _menuWidth > size.width - 8) {
        left = panelLeft - _menuWidth - 4;
      }
      top = panelTop + offset - 6;
      entries = next;
    }
    return Stack(children: panels);
  }

  Widget _row(int depth, int index, _MenuEntry entry, bool open) {
    if (entry.divider) {
      return const SizedBox(
        height: 9,
        child: Divider(height: 9, thickness: 1, indent: 12, endIndent: 12),
      );
    }
    final color = entry.enabled ? const Color(0xFF102A43) : Colors.black38;
    return SizedBox(
      height: _menuRowHeight,
      child: InkWell(
        hoverColor: const Color(0xFFEAF2F8),
        onHover: (hovering) {
          if (!hovering) return;
          if (entry.enabled && entry.children != null) {
            _open(depth, index);
          } else {
            _closeFrom(depth);
          }
        },
        onTap: !entry.enabled
            ? null
            : entry.children != null
            ? () => _open(depth, index)
            : () => Navigator.pop(context, entry.onSelect ?? () {}),
        child: Container(
          color: open ? const Color(0xFFEAF2F8) : null,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: entry.icon == null
                    ? null
                    : Icon(
                        entry.icon,
                        size: 18,
                        color: entry.enabled
                            ? (entry.iconColor ?? Colors.blueGrey.shade500)
                            : Colors.black26,
                      ),
              ),
              Expanded(
                child: Text(
                  entry.label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 14),
                ),
              ),
              if (entry.children != null)
                Icon(Icons.chevron_right, size: 18, color: color),
            ],
          ),
        ),
      ),
    );
  }
}
