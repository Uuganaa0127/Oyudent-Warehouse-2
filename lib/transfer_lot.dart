import 'dart:convert';

/// An order line is tied to a stock row, not just to its parent invoice.
/// Older order detail responses retain only note, so keep a versioned copy
/// there. This is the requested lot, never proof of what was received.
class TransferLot {
  const TransferLot({
    required this.stockId,
    required this.receiptId,
    required this.batch,
    required this.expiry,
  });

  final String stockId, receiptId, batch, expiry;

  Map<String, String> get fields => {
    'stockId': stockId,
    'inInvoiceId': receiptId,
    'batchNumber': batch,
    'expirationDate': expiry,
  };

  static const prefix = '[WH2:';
  static final _tag = RegExp(r'(?:^|\n)\[WH2:1:([A-Za-z0-9_-]+)\]$');

  String get note {
    final payload = base64Url
        .encode(utf8.encode(jsonEncode(fields)))
        .replaceAll('=', '');
    return '[WH2:1:$payload]';
  }

  static bool marked(Object? value) =>
      value is String && value.contains(prefix);

  static TransferLot? parse(Object? note) {
    if (note is! String ||
        note.length > 512 ||
        !marked(note) ||
        note.indexOf(prefix) != note.lastIndexOf(prefix)) {
      return null;
    }
    final token = _tag.firstMatch(note)?[1];
    if (token == null) return null;
    try {
      final raw = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(token))),
      );
      if (raw is! Map<String, dynamic> ||
          raw.length != 4 ||
          raw['stockId'] is! String ||
          raw['inInvoiceId'] is! String ||
          raw['batchNumber'] is! String ||
          raw['expirationDate'] is! String) {
        return null;
      }
      final result = TransferLot(
        stockId: raw['stockId'],
        receiptId: raw['inInvoiceId'],
        batch: raw['batchNumber'],
        expiry: raw['expirationDate'],
      );
      if ([result.stockId, result.receiptId].any(
            (id) =>
                id.trim().isEmpty ||
                id == '00000000-0000-0000-0000-000000000000',
          ) ||
          result.fields.values.any(
            (s) => s != s.trim() || s.contains(RegExp(r'[\x00-\x1f\x7f]')),
          )) {
        return null;
      }
      if (result.expiry.isNotEmpty) {
        final date = DateTime.tryParse(result.expiry);
        if (date == null ||
            date.year <= 1 ||
            date.toIso8601String().split('T').first != result.expiry) {
          return null;
        }
      }
      return result;
    } on FormatException {
      return null;
    }
  }
}
