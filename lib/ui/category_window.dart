part of '../main.dart';

const _categoryWindowMinimum = Size(560, 300);

/// A window inside the app, moved by its title bar and resized by its edges.
/// It opens where and how large it was left.
class _FloatingWindow extends StatefulWidget {
  const _FloatingWindow({
    super.key,
    required this.title,
    required this.initial,
    required this.onRect,
    required this.onClose,
    required this.builder,
  });

  final String title;

  /// Where it was left, or null the first time (centred).
  final Rect? initial;

  /// Called once a move or resize ends.
  final ValueChanged<Rect> onRect;
  final VoidCallback onClose;

  /// The content, for the window's inner width.
  final Widget Function(double width) builder;

  @override
  State<_FloatingWindow> createState() => _FloatingWindowState();
}

class _FloatingWindowState extends State<_FloatingWindow> {
  late Rect? _rect = widget.initial;

  /// [rect] no smaller than the minimum and wholly inside [area].
  static Rect _inside(Rect rect, Size area) {
    final width = math.min(
      math.max(rect.width, _categoryWindowMinimum.width),
      area.width,
    );
    final height = math.min(
      math.max(rect.height, _categoryWindowMinimum.height),
      area.height,
    );
    return Rect.fromLTWH(
      rect.left.clamp(0, area.width - width),
      rect.top.clamp(0, area.height - height),
      width,
      height,
    );
  }

  /// A drag surface that moves the edges named by the factors (-1 left or
  /// top, 1 right or bottom); with none it moves the window.
  Widget _handle(
    Size area,
    Rect rect, {
    required MouseCursor cursor,
    int horizontal = 0,
    int vertical = 0,
    Widget? child,
  }) => MouseRegion(
    cursor: cursor,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (details) {
        final delta = details.delta;
        final from = _inside(_rect ?? rect, area);
        setState(() {
          if (horizontal == 0 && vertical == 0) {
            _rect = _inside(from.shift(delta), area);
            return;
          }
          var Rect(:left, :top, :right, :bottom) = from;
          if (horizontal < 0) {
            left = (left + delta.dx).clamp(
              0,
              right - _categoryWindowMinimum.width,
            );
          }
          if (horizontal > 0) right = math.min(right + delta.dx, area.width);
          if (vertical < 0) {
            top = (top + delta.dy).clamp(
              0,
              bottom - _categoryWindowMinimum.height,
            );
          }
          if (vertical > 0) bottom = math.min(bottom + delta.dy, area.height);
          _rect = _inside(Rect.fromLTRB(left, top, right, bottom), area);
        });
      },
      onPanEnd: (_) {
        final left = _rect;
        if (left != null) widget.onRect(left);
      },
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final area = constraints.biggest;
      final rect = _inside(
        _rect ??
            Rect.fromCenter(
              center: area.center(Offset.zero),
              width: math.min(1100, area.width - 60),
              height: math.min(640, area.height - 60),
            ),
        area,
      );
      const edge = 6.0;
      const corner = 14.0;
      return Stack(
        children: [
          Positioned.fromRect(
            rect: rect,
            child: Material(
              key: const ValueKey('floating-window'),
              elevation: 16,
              color: const Color(0xFFF7F9FB),
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _handle(
                    area,
                    rect,
                    cursor: SystemMouseCursors.move,
                    child: Container(
                      color: const Color(0xFF102A43),
                      padding: const EdgeInsets.only(left: 16, right: 4),
                      height: 42,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.title,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Κλείσιμο',
                            onPressed: widget.onClose,
                            icon: const Icon(Icons.close, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, inner) =>
                          widget.builder(inner.maxWidth),
                    ),
                  ),
                ],
              ),
            ),
          ),
          for (final (h, v, cursor) in const [
            (-1, 0, SystemMouseCursors.resizeLeftRight),
            (1, 0, SystemMouseCursors.resizeLeftRight),
            (0, -1, SystemMouseCursors.resizeUpDown),
            (0, 1, SystemMouseCursors.resizeUpDown),
            (-1, -1, SystemMouseCursors.resizeUpLeftDownRight),
            (1, 1, SystemMouseCursors.resizeUpLeftDownRight),
            (1, -1, SystemMouseCursors.resizeUpRightDownLeft),
            (-1, 1, SystemMouseCursors.resizeUpRightDownLeft),
          ])
            Positioned(
              left: h < 0
                  ? rect.left
                  : h > 0
                  ? rect.right - (v == 0 ? edge : corner)
                  : rect.left + corner,
              top: v < 0
                  ? rect.top
                  : v > 0
                  ? rect.bottom - (h == 0 ? edge : corner)
                  : rect.top + corner,
              width: h == 0
                  ? rect.width - corner * 2
                  : v == 0
                  ? edge
                  : corner,
              height: v == 0
                  ? rect.height - corner * 2
                  : h == 0
                  ? edge
                  : corner,
              // The close button keeps the top right corner.
              child: h == 1 && v == -1
                  ? const SizedBox.shrink()
                  : _handle(
                      area,
                      rect,
                      cursor: cursor,
                      horizontal: h,
                      vertical: v,
                    ),
            ),
        ],
      );
    },
  );
}
