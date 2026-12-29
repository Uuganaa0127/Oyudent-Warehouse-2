const vatPercent = 10;
int withVat(int net) => (net * (100 + vatPercent) + 50) ~/ 100;
int withoutVat(int gross) =>
    (gross * 100 + (100 + vatPercent) ~/ 2) ~/ (100 + vatPercent);

/// Parses whole MNT amounts and grouped API values. Never remove an unknown
/// currency code, since doing that would silently relabel a foreign amount.
num? mntValue(String raw) {
  final value = raw
      .trim()
      .replaceFirst(RegExp(r'^(?:MNT|₮)\s*', caseSensitive: false), '')
      .replaceFirst(RegExp(r'\s*(?:MNT|₮)$', caseSensitive: false), '');
  if (!RegExp(r'^-?(?:\d+|\d{1,3}(?:[ ,\u00a0\u202f]\d{3})+)(?:\.\d+)?$')
      .hasMatch(value)) {
    return null;
  }
  final n = num.tryParse(value.replaceAll(RegExp(r'[ ,\u00a0\u202f]'), ''));
  return n != null && n.isFinite ? n : null;
}

String mntInput(String raw) {
  final value = mntValue(raw);
  if (value == null || value < 0 || value != value.truncate()) return '';
  return value.toInt().toString();
}
