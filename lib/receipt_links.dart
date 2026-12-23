/// Stock details link to their invoice through flat or nested fields.
const receiptDocuments = ['in_invoice', 'inInvoice', 'invoice'];
const receiptIdFields = [
  'in_invoice_id',
  'inInvoiceId',
  'inInvoiceID',
  'invoice_id',
  'invoiceId',
  'invoiceID',
];

Set<String> receiptLinks(Map row) {
  final links = <String>{};
  void add(Object? value) {
    if (value is! String && value is! num) return;
    final id = value.toString().trim();
    if (!const {
      '',
      'null',
      '00000000-0000-0000-0000-000000000000',
    }.contains(id)) {
      links.add(id);
    }
  }

  for (final key in receiptIdFields) {
    add(row[key]);
  }
  for (final key in receiptDocuments) {
    final invoice = row[key];
    if (invoice is Map) {
      add(invoice['id']);
      for (final alias in receiptIdFields) {
        add(invoice[alias]);
      }
    }
  }
  return links;
}

bool incompleteReceipt(Map source) => [
  'partial',
  'is_partial',
  'isPartial',
  'truncated',
].any((key) => const {true, 1, '1', 'true'}.contains(source[key]));
