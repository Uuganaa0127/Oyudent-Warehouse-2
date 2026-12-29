import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'invoices.dart';
import 'stock.dart';

const _incoming = Color(0xFF2459DC);
const _outgoing = Color(0xFF099C91);
const _baseLabel = TextStyle(
  fontSize: 11,
  height: 1,
  fontWeight: FontWeight.w500,
  color: Color(0xFF586C82),
);

class MovementChart extends StatefulWidget {
  const MovementChart({super.key, required this.movements, required this.mn})
    : receipts = null,
      transfers = const [];

  const MovementChart.documents({
    super.key,
    required this.receipts,
    required this.transfers,
    required this.mn,
  }) : movements = const [];

  final List<Movement> movements;
  final List<WarehouseInvoice>? receipts;
  final List<WarehouseInvoice> transfers;
  final bool mn;

  @override
  State<MovementChart> createState() => _MovementChartState();
}

class _Day {
  _Day(this.date);

  final DateTime date;
  int received = 0;
  int issued = 0;
}

class _MovementChartState extends State<MovementChart> {
  Color get _ink => Theme.of(context).colorScheme.onSurface;
  TextStyle get _label => _baseLabel.copyWith(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  );
  int _days = 7;
  final _number = NumberFormat.decimalPattern('en_US');

  bool get _documents => widget.receipts != null;
  String get _received => _documents
      ? (widget.mn ? 'Орлогын падаан' : 'Receipt invoices')
      : (widget.mn ? 'Орлого' : 'Received');
  String get _issued => _documents
      ? (widget.mn ? 'Шилжүүлгийн захиалга' : 'Transfer orders')
      : (widget.mn ? 'Зарлага' : 'Issued');
  String _period(int n) => widget.mn ? '$n хоног' : '$n days';

  List<_Day> _series() {
    final today = DateUtils.dateOnly(DateTime.now());
    final days = <DateTime, _Day>{};
    for (int i = _days - 1; i >= 0; i--) {
      final date = DateUtils.addDaysToDate(today, -i);
      days[date] = _Day(date);
    }
    // A receipt can be linked to a transfer and shelf changes can be internal.
    // Count documents in separate series without estimating stock deltas.
    if (_documents) {
      for (final list in [widget.receipts!, widget.transfers]) {
        for (final invoice in list) {
          if (invoice.missingDate) continue;
          final day = days[DateUtils.dateOnly(invoice.time)];
          if (day == null) continue;
          if (invoice.showIncoming) {
            day.received++;
          } else {
            day.issued++;
          }
        }
      }
      return days.values.toList();
    }
    for (final move in widget.movements) {
      // A count corrects the balance but does not move stock.
      if (move.type == ActionType.count) continue;
      final day = days[DateUtils.dateOnly(move.time.toLocal())];
      if (day == null) continue;
      if (move.delta > 0) {
        day.received += move.delta;
      } else {
        day.issued -= move.delta;
      }
    }
    return days.values.toList();
  }

  Widget _periodPicker() => PopupMenuButton<int>(
    tooltip: widget.mn ? 'Хугацаа сонгох' : 'Select period',
    position: PopupMenuPosition.under,
    initialValue: _days,
    onSelected: (value) => setState(() => _days = value),
    itemBuilder: (_) => [
      for (final n in const [7, 14, 30])
        PopupMenuItem(value: n, child: Text(_period(n))),
    ],
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE2E6F0)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _period(_days),
            style: _label.copyWith(fontSize: 12, color: _ink),
          ),
          const SizedBox(width: 5),
          Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: _ink),
        ],
      ),
    ),
  );

  Widget _legend(Color color, String text, int total) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.circle, size: 9, color: color),
      const SizedBox(width: 6),
      Text(text, style: _label.copyWith(fontSize: 12)),
      const SizedBox(width: 5),
      Text(
        _number.format(total),
        key: ValueKey(color == _incoming ? 'period-received' : 'period-issued'),
        style: _label.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: _ink,
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final days = _series();
    final max = days.fold<int>(
      0,
      (peak, d) => math.max(peak, math.max(d.received, d.issued)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: Text(
                  _documents
                      ? (widget.mn ? 'Баримтын тоо' : 'Documents by date')
                      : (widget.mn ? 'Барааны хөдөлгөөн' : 'Stock movement'),
                  style: TextStyle(
                    fontSize: 17,
                    color: _ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _periodPicker(),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 20,
          runSpacing: 4,
          children: [
            _legend(
              _incoming,
              _received,
              days.fold<int>(0, (sum, d) => sum + d.received),
            ),
            _legend(
              _outgoing,
              _issued,
              days.fold<int>(0, (sum, d) => sum + d.issued),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Expanded(
          child: max == 0
              ? Center(
                  child: Text(
                    _documents
                        ? (widget.mn
                              ? 'Энэ хугацааны баримт алга'
                              : 'No dated documents loaded for this period')
                        : widget.mn
                        ? 'Энэ хугацаанд хөдөлгөөн гараагүй'
                        : 'No movement in this period',
                    style: _label.copyWith(fontSize: 13),
                  ),
                )
              : LayoutBuilder(
                  builder: (_, bounds) => _plot(days, max, bounds.biggest),
                ),
        ),
      ],
    );
  }

  String _dateLabel(DateTime date) {
    if (_days != 7) return '${date.month}/${date.day}';
    const mnDays = ['Да', 'Мя', 'Лх', 'Пү', 'Ба', 'Бя', 'Ня'];
    const enDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return (widget.mn ? mnDays : enDays)[date.weekday - 1];
  }

  String _tick(int value) {
    if (value < 10000) return _number.format(value);
    final millions = value >= 1000000;
    final unit = millions ? 1000000 : 1000;
    final short = value / unit;
    final suffix = widget.mn
        ? (millions ? ' сая' : ' мян')
        : (millions ? 'M' : 'K');
    return '${short.toStringAsFixed(value % unit == 0 ? 0 : 1)}$suffix';
  }

  Widget _plot(List<_Day> days, int peak, Size size) {
    // Keep four equal intervals with whole-unit tick labels.
    int scale = 1;
    while (peak > 40 * scale) {
      scale *= 10;
    }
    final step =
        [1, 2, 3, 4, 5, 6, 8, 10].firstWhere((n) => 4 * scale * n >= peak) *
        scale;
    final left = step * 4 >= 1000 ? 48.0 : 30.0;
    final width = size.width - left;
    final height = math.max(0.0, size.height - 32);
    final slot = width / _days;
    final labels = _days == 7 ? 7 : (width / 46).floor().clamp(3, _days);
    final labelWidth = math.min(38.0, width / labels);
    final gap = math.min(4.0, slot * .09);
    final barWidth = math.min(17.0, slot * (_days == 7 ? .25 : .35));

    Widget bar(int value, Color color) => SizedBox(
      width: barWidth,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        height: height * value / (step * 4),
        decoration: BoxDecoration(
          color: color,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
        ),
      ),
    );

    Widget group(_Day d) => Tooltip(
      triggerMode: TooltipTriggerMode.tap,
      waitDuration: const Duration(milliseconds: 120),
      preferBelow: false,
      message:
          '${d.date.year}/${d.date.month}/${d.date.day}\n'
          '$_received  ${_number.format(d.received)}\n'
          '$_issued  ${_number.format(d.issued)}',
      child: ColoredBox(
        color: Colors.transparent,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            bar(d.received, _incoming),
            SizedBox(width: gap),
            bar(d.issued, _outgoing),
          ],
        ),
      ),
    );

    return Stack(
      children: [
        for (int i = 0; i <= 4; i++)
          Positioned(
            left: 0,
            width: left - 8,
            height: 14,
            top: height * i / 4,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(_tick(step * (4 - i)), style: _label),
            ),
          ),
        Positioned(
          top: 7,
          left: left,
          width: width,
          height: height,
          child: CustomPaint(
            painter: const _Grid(),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final day in days) Expanded(child: group(day))],
            ),
          ),
        ),
        for (int i = 0; i < labels; i++)
          Builder(
            builder: (_) {
              final index = (i * (_days - 1) / (labels - 1)).round();
              final offset = ((index + .5) * slot - labelWidth / 2).clamp(
                0.0,
                width - labelWidth,
              );
              return Positioned(
                left: left + offset,
                width: labelWidth,
                height: 15,
                bottom: 0,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_dateLabel(days[index].date), style: _label),
                ),
              );
            },
          ),
      ],
    );
  }
}

class _Grid extends CustomPainter {
  const _Grid();

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()..color = const Color(0xFFE2E7F0);
    for (int i = 0; i < 4; i++) {
      final y = size.height * i / 4;
      for (double x = 0; x < size.width; x += 7) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 4, size.width), y),
          line,
        );
      }
    }
    canvas.drawLine(
      Offset(0, size.height),
      Offset(size.width, size.height),
      line,
    );
  }

  @override
  bool shouldRepaint(_Grid oldDelegate) => false;
}
