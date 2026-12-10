part of '../main.dart';

class _ReportSwitcher extends StatelessWidget {
  const _ReportSwitcher({required this.selected, required this.onChanged});
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => SegmentedButton<int>(
    segments: const [
      ButtonSegment(value: 0, label: Text('Εκροές ανά κατηγορία')),
      ButtonSegment(value: 1, label: Text('Net Worth')),
    ],
    selected: {selected},
    onSelectionChanged: (values) => onChanged(values.first),
  );
}

class _NetWorthSummary extends StatelessWidget {
  const _NetWorthSummary({
    required this.point,
    required this.change,
    required this.debtRatio,
    required this.currency,
  });
  final NetWorthPoint point;
  final double change;
  final double debtRatio;
  final NumberFormat currency;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 0,
    runSpacing: 10,
    children: [
      _SummaryMetric(
        label: 'Debts',
        value: currency.format(point.debts),
        color: const Color(0xFFF36C5A),
      ),
      _SummaryMetric(
        label: 'Assets',
        value: currency.format(point.assets),
        color: const Color(0xFF83CDE3),
      ),
      _SummaryMetric(
        label: 'Debt Ratio',
        value: '${debtRatio.toStringAsFixed(0)}%',
        color: const Color(0xFF102A43),
      ),
      _SummaryMetric(
        label: 'Net Worth',
        value: currency.format(point.netWorth),
        color: const Color(0xFF72AFE4),
      ),
      _SummaryMetric(
        label: 'Change',
        value: currency.format(change),
        color: const Color(0xFF72AFE4),
      ),
    ],
  );
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.label,
    required this.value,
    required this.color,
  });
  final String label;
  final String value;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    width: 150,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    decoration: const BoxDecoration(
      border: Border(left: BorderSide(color: Color(0xFFE0E0E0))),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(width: 16, height: 4, color: color),
            const SizedBox(width: 7),
            Text(label, style: const TextStyle(fontSize: 13)),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          value,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}

class _NetWorthChartPainter extends CustomPainter {
  _NetWorthChartPainter(this.points, {this.hoveredIndex});
  final List<NetWorthPoint> points;
  final int? hoveredIndex;
  static const assetsColor = Color(0xFF83CDE3);
  static const debtsColor = Color(0xFFF36C5A);
  static const lineColor = Color(0xFF72AFE4);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    const left = 58.0;
    const top = 22.0;
    const bottom = 68.0;
    final chartWidth = size.width - left;
    final chartHeight = size.height - top - bottom;
    final maximum = points
        .fold<double>(
          0,
          (max, point) => math.max(max, math.max(point.assets, point.debts)),
        )
        .clamp(1, double.infinity);
    final netMax = points
        .fold<double>(0, (max, point) => math.max(max, point.netWorth.abs()))
        .clamp(1, double.infinity);
    final scaleMax = math.max(maximum, netMax);
    final gridPaint = Paint()
      ..color = const Color(0xFFE0E0E0)
      ..strokeWidth = 1;
    final assetsPaint = Paint()
      ..color = assetsColor
      ..strokeWidth = 1.5;
    final debtsPaint = Paint()
      ..color = debtsColor
      ..strokeWidth = 1.5;
    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    double xFor(int index) =>
        left + (index / math.max(1, points.length - 1)) * chartWidth;
    double yFor(double value) =>
        top + chartHeight - (value / scaleMax) * chartHeight;
    final textStyle = const TextStyle(color: Color(0xFF4F5965), fontSize: 10);
    for (var i = 0; i <= 6; i++) {
      final y = top + chartHeight * i / 6;
      canvas.drawLine(Offset(left, y), Offset(size.width, y), gridPaint);
      _drawText(
        canvas,
        '€${(scaleMax * (6 - i) / 6 / 1000).toStringAsFixed(0)}k',
        Offset(0, y - 6),
        textStyle,
      );
    }
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final point = points[i];
      final x = xFor(i);
      final barWidth = math.max(1.0, chartWidth / points.length * .28);
      canvas.drawLine(
        Offset(x - barWidth, yFor(point.debts)),
        Offset(x - barWidth, top + chartHeight),
        debtsPaint,
      );
      canvas.drawLine(
        Offset(x + barWidth, yFor(point.assets)),
        Offset(x + barWidth, top + chartHeight),
        assetsPaint,
      );
      final linePoint = Offset(x, yFor(point.netWorth));
      if (i == 0) {
        path.moveTo(linePoint.dx, linePoint.dy);
      } else {
        path.lineTo(linePoint.dx, linePoint.dy);
      }
      final labelInterval = points.length > 60 ? 6 : 3;
      if (i % labelInterval == 0 || i == points.length - 1) {
        canvas.save();
        canvas.translate(x - 4, top + chartHeight + 18);
        canvas.rotate(-math.pi / 4);
        _drawText(
          canvas,
          DateFormat('MMM yy', 'en_US').format(point.month),
          Offset.zero,
          textStyle,
        );
        canvas.restore();
      }
    }
    canvas.drawPath(path, linePaint);
    for (var i = 0; i < points.length; i++) {
      canvas.drawCircle(
        Offset(xFor(i), yFor(points[i].netWorth)),
        2.5,
        Paint()..color = lineColor,
      );
    }
    if (hoveredIndex != null && hoveredIndex! < points.length) {
      final x = xFor(hoveredIndex!);
      final y = yFor(points[hoveredIndex!].netWorth);
      final hoverPaint = Paint()
        ..color = const Color(0xFF607D8B)
        ..strokeWidth = 1;
      canvas.drawLine(Offset(x, top), Offset(x, top + chartHeight), hoverPaint);
      canvas.drawCircle(Offset(x, y), 4.5, Paint()..color = lineColor);
      canvas.drawCircle(Offset(x, y), 2, Paint()..color = Colors.white);
    }
  }

  void _drawText(Canvas canvas, String text, Offset offset, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _NetWorthChartPainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.hoveredIndex != hoveredIndex;
}
