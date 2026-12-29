import 'dart:math' as math;

import 'stock.dart';

typedef ForecastRow = Map<String, dynamic>;

DateTime _day(DateTime date) => DateTime.utc(date.year, date.month, date.day);

class SalesWindow {
  SalesWindow(this.start, this.end);
  final DateTime start, end;
  final units = <String, num>{};
  int get days => end.difference(start).inDays;
  bool contains(DateTime date) =>
      !_day(date).isBefore(start) && _day(date).isBefore(end);

  // Use completed calendar days. Partial sales today would skew demand.
  factory SalesWindow.demo(
    StockBook book,
    Branch branch,
    DateTime now,
    int days,
  ) {
    final period = SalesWindow(
      _day(now).subtract(Duration(days: days)),
      _day(now),
    );
    final variants = {
      for (final row in book.items)
        if (row.branch == branch) row.id: row.spec.id,
    };
    for (final event in book.movements) {
      final key = variants[event.itemId];
      if (event.branch == branch &&
          key != null &&
          event.type == ActionType.issue &&
          event.delta < 0 &&
          period.contains(event.time)) {
        period.units[key] = (period.units[key] ?? 0) - event.delta;
      }
    }
    return period;
  }

  factory SalesWindow.server(
    String branchId,
    DateTime now,
    int days,
    List<ForecastRow> orders,
    List<ForecastRow> lines,
  ) {
    final period = SalesWindow(
      _day(now).subtract(Duration(days: days)),
      _day(now),
    );
    final eligible = <String>{},
        known = <String>{},
        seen = <String>{},
        lineIds = <String>{};
    final internal = RegExp(
      r'oyudent|оюудент|оюдент|centech|sentech|сэнтех|центех',
      caseSensitive: false,
    );
    for (final order in orders) {
      if (order['branch_id']?.toString() != branchId) {
        throw const FormatException('scope');
      }
      final id = (order['id'] ?? order['order_id'] ?? '').toString();
      if (id.isEmpty || !known.add(id)) throw const FormatException('order');
      final status = (order['status_code'] ?? order['status'] ?? '')
          .toString()
          .toUpperCase()
          .replaceFirst('ORDER_STATUS_', '');
      if (const {
        'PENDING',
        'PROCESSING',
        'RETURNED',
        'CANCELLED',
        'CANCELED',
        'DELETED',
        'DRAFT',
      }.contains(status)) {
        continue;
      }
      if (order['deleted_at'] != null ||
          order['is_transfer'] == true ||
          internal.hasMatch((order['company_name'] ?? '').toString()) ||
          (order['invoice_number'] ?? '').toString().toUpperCase().startsWith(
            'TR-',
          )) {
        continue;
      }
      final stamp = DateTime.tryParse(
        (order['invoice_date'] ?? order['created_at'] ?? '').toString(),
      );
      if (stamp == null) throw const FormatException('date');
      if (!period.contains(stamp.toLocal())) continue;
      if (status != 'SHIPPING' && status != 'DELIVERED') {
        throw const FormatException('status');
      }
      eligible.add(id);
    }
    for (final line in lines) {
      if (line['branch_id']?.toString() != branchId) {
        throw const FormatException('scope');
      }
      final id = (line['order_id'] ?? '').toString();
      if (!known.contains(id)) {
        final when = DateTime.tryParse((line['invoice_date'] ?? '').toString());
        if (when == null || period.contains(when.toLocal())) {
          throw const FormatException('unlinked');
        }
        continue;
      }
      if (!eligible.contains(id)) continue;
      final uid = (line['id'] ?? '').toString();
      final variant = (line['product_variant_id'] ?? line['variant_id'] ?? '')
          .toString();
      final qty = num.tryParse(line['quantity'].toString());
      if (uid.isEmpty ||
          !lineIds.add(uid) ||
          variant.isEmpty ||
          qty == null ||
          !qty.isFinite ||
          qty <= 0) {
        throw const FormatException('line');
      }
      seen.add(id);
      period.units[variant] = (period.units[variant] ?? 0) + qty;
    }
    if (!seen.containsAll(eligible)) throw const FormatException('incomplete');
    return period;
  }
}

class StockOutlook {
  const StockOutlook(
    this.item,
    this.onHand,
    this.sold,
    this.inbound,
    this.cover,
    this.reorder,
    this.expiryRisk,
    this.slow,
  );
  final Item item;
  final int onHand, inbound, reorder, expiryRisk;
  final num sold;
  final double? cover;
  final bool slow;

  static List<StockOutlook> project({
    required Iterable<Item> items,
    required SalesWindow sales,
    required int targetDays,
    required Map<String, int> inbound,
    required String Function(Variant) variantId,
  }) {
    final groups = <String, List<Item>>{};
    for (final row in items) {
      final id = variantId(row.spec);
      if (id.isNotEmpty) (groups[id] ??= []).add(row);
    }
    final rows = <StockOutlook>[];
    for (final entry in groups.entries) {
      final lots = entry.value;
      final sold = sales.units[entry.key] ?? 0;
      final daily = sold / sales.days;
      final due = inbound[lots.first.spec.id] ?? 0;
      final available = lots.fold<int>(0, (sum, l) => sum + l.qty);
      if (available == 0 && sold == 0 && due == 0) continue;
      // First expiry first out. A day's projected demand is used only once,
      // even if several lots expire on that date.
      final dated = lots.where((i) => i.qty > 0 && i.expiry != null).toList()
        ..sort((a, b) => a.expiry!.compareTo(b.expiry!));
      var atRisk = 0, allocated = 0;
      for (final lot in dated) {
        final remaining = _day(lot.expiry!).difference(sales.end).inDays + 1;
        if (remaining > targetDays) break;
        final capacity = math.max(
          0,
          (remaining * sold / sales.days).floor() - allocated,
        );
        final used = math.min(capacity, lot.qty);
        allocated += used;
        atRisk += lot.qty - used;
      }
      final usable = available - atRisk;
      final cover = daily > 0 ? math.max(0, usable) / daily : null;
      final order = math.max(
        0,
        (targetDays * sold / sales.days).ceil() - available + atRisk - due,
      );
      rows.add(
        StockOutlook(
          lots.first,
          available,
          sold,
          due,
          cover,
          order,
          atRisk,
          usable > 0 && (cover == null || cover >= 90),
        ),
      );
    }
    rows.sort((a, b) {
      final urgency = b.reorder.compareTo(a.reorder);
      if (urgency != 0) return urgency;
      final expiry = b.expiryRisk.compareTo(a.expiryRisk);
      return expiry == 0 ? a.item.name.compareTo(b.item.name) : expiry;
    });
    return rows;
  }
}
