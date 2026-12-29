import 'stock.dart';

/// Keep source amounts as decimal strings. A foreign price is never silently
/// accepted as MNT. The original, editable value survives a pricing toggle.
String invoiceCurrency(String raw) {
  final code = raw.trim().toUpperCase();
  return switch (code) {
    '₮' || 'ТӨГРӨГ' || '496' => 'MNT',
    r'$' || r'US$' => 'USD',
    '€' => 'EUR',
    '£' => 'GBP',
    '₩' => 'KRW',
    _ => code,
  };
}

final _currencyToken = RegExp(
  r'^(US\$|[A-Z]{3}|[₮$€£₩¥])\s*|\s*(US\$|[A-Z]{3}|[₮$€£₩¥])$',
  caseSensitive: false,
);

String priceCurrency(String raw) {
  final match = _currencyToken.firstMatch(raw.trim());
  return invoiceCurrency(match?.group(0) ?? '');
}

String invoiceAmount(String raw) {
  final text = raw.trim().replaceFirst(_currencyToken, '').trim();
  if (RegExp(r'^\d{1,3}(?:[ ,\u00a0\u202f]\d{3})+(?:\.\d+)?$').hasMatch(text)) {
    return text.replaceAll(RegExp(r'[ ,\u00a0\u202f]'), '');
  }
  if (RegExp(r'^\d+,\d{1,2}$').hasMatch(text)) {
    return text.replaceFirst(',', '.');
  }
  return text;
}

class PricingIssue implements Exception {
  const PricingIssue(this.en, this.mn);
  final String en, mn;
}

typedef CalculatedPrice = ({int unit, int total, int allocated});
typedef PriceInput = ({String quantity, String price});

class InvoiceQuote {
  const InvoiceQuote(this.goods, this.extras, this.lines);
  final int goods, extras;
  final List<CalculatedPrice> lines;
}

final _scale = BigInt.from(1000000);
BigInt _round(BigInt n, BigInt d) => (n + (d >> 1)) ~/ d;
BigInt? _fixed(String value) {
  if (!RegExp(r'^\d{1,12}(?:\.\d{1,6})?$').hasMatch(value)) return null;
  final parts = value.split('.');
  return BigInt.parse(parts.first) * _scale +
      (parts.length == 1
          ? BigInt.zero
          : BigInt.parse(parts.last.padRight(6, '0')));
}

class InvoicePricing {
  InvoicePricing();
  bool enabled = false;
  String currency = 'MNT', rate = '';
  final charges = List.filled(4, '');

  InvoicePricing.fromJson(Map data) {
    enabled = data['enabled'] == true;
    currency = invoiceCurrency((data['currency'] ?? 'MNT').toString());
    rate = (data['rate'] ?? '').toString();
    final saved = data['charges'];
    if (saved is List) {
      for (final (index, value) in saved.take(4).indexed) {
        charges[index] = value.toString();
      }
    }
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'currency': currency,
    'rate': rate,
    'charges': charges.toList(),
  };

  /// Allocate whole MNT by largest remainder. The four fees are included
  /// exactly once even when quantities do not divide the total evenly.
  InvoiceQuote calculate(List<PriceInput> rows) {
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw const PricingIssue(
        'Check the three-letter invoice currency.',
        'Падааны валютын гурван үсэгтэй кодыг шалгана уу.',
      );
    }
    final fx = currency == 'MNT' ? _scale : _fixed(rate);
    if (fx == null || fx <= BigInt.zero) {
      throw PricingIssue(
        'Enter the MNT rate for 1 $currency.',
        '1 $currency хэдэн төгрөг болохыг оруулна уу.',
      );
    }
    final fees = charges.map((s) => s.isEmpty ? '0' : s);
    if (fees.any((s) => !RegExp(r'^\d{1,12}$').hasMatch(s))) {
      throw const PricingIssue(
        'Enter each charge as whole MNT.',
        'Нэмэлт зардлыг бүтэн төгрөгөөр оруулна уу.',
      );
    }
    final extras = fees.fold<int>(0, (total, s) => total + int.parse(s));
    final weights = <BigInt>[], qty = <BigInt>[];
    for (final (i, row) in rows.indexed) {
      final quantity = int.tryParse(row.quantity);
      final price = _fixed(row.price);
      if (quantity == null ||
          quantity <= 0 ||
          quantity > StockBook.maxQuantity ||
          price == null) {
        throw PricingIssue(
          'Check quantity and invoice unit price on line ${i + 1}.',
          '${i + 1}-р мөрийн тоо, падааны нэгж үнийг шалгана уу.',
        );
      }
      final count = BigInt.from(quantity);
      qty.add(count);
      weights.add(price * count);
    }
    final denominator = weights.fold(BigInt.zero, (a, b) => a + b);
    if (rows.isEmpty || (denominator == BigInt.zero && extras > 0)) {
      throw const PricingIssue(
        'Enter invoice prices before sharing charges by value.',
        'Зардлыг үнийн дүнгээр хуваарилахын өмнө падааны үнийг оруулна уу.',
      );
    }
    final divisor = denominator == BigInt.zero ? BigInt.one : denominator;
    List<int> distribute(int amount) {
      final portions = weights.map((n) => n * BigInt.from(amount)).toList();
      final split = portions.map((n) => (n ~/ divisor).toInt()).toList();
      final remaining = amount - split.fold<int>(0, (a, b) => a + b);
      if (remaining > 0) {
        final order = List<int>.generate(rows.length, (i) => i)
          ..sort((a, b) {
            final cmp = (portions[b] % divisor).compareTo(
              portions[a] % divisor,
            );
            return cmp == 0 ? a.compareTo(b) : cmp;
          });
        for (final i in order.take(remaining)) {
          split[i]++;
        }
      }
      return split;
    }

    final goods = _round(denominator * fx, _scale * _scale);
    if (goods > BigInt.from(9000000000000000 - extras)) {
      throw const PricingIssue(
        'Invoice amount too large.',
        'Падааны дүн хэт их байна.',
      );
    }
    final purchase = distribute(goods.toInt());
    final split = distribute(extras);
    final lines = <CalculatedPrice>[];
    for (final (i, base) in purchase.indexed) {
      final total = base + split[i];
      final unit = _round(BigInt.from(total), qty[i]);
      if (BigInt.from(total) > BigInt.from(StockBook.maxPrice) * qty[i]) {
        throw PricingIssue(
          'Price too high on line ${i + 1}. Check the rate and currency.',
          '${i + 1}-р мөрийн үнэ хэт өндөр байна. Ханш, валютыг шалгана уу.',
        );
      }
      lines.add((unit: unit.toInt(), total: total, allocated: split[i]));
    }
    return InvoiceQuote(goods.toInt(), extras, lines);
  }
}
