import 'dart:convert';
import 'dart:math' as math;

part 'qr_label.dart';

sealed class LabelSymbol {
  String get value;
  int get modules;
  String get svg;
}

/// Code 128 symbol widths, alternating bar and space, starting with a bar.
/// Numbers 103-105 select the initial character set. 106 is the stop symbol.
const _symbols = [
  '212222',
  '222122',
  '222221',
  '121223',
  '121322',
  '131222',
  '122213',
  '122312',
  '132212',
  '221213',
  '221312',
  '231212',
  '112232',
  '122132',
  '122231',
  '113222',
  '123122',
  '123221',
  '223211',
  '221132',
  '221231',
  '213212',
  '223112',
  '312131',
  '311222',
  '321122',
  '321221',
  '312212',
  '322112',
  '322211',
  '212123',
  '212321',
  '232121',
  '111323',
  '131123',
  '131321',
  '112313',
  '132113',
  '132311',
  '211313',
  '231113',
  '231311',
  '112133',
  '112331',
  '132131',
  '113123',
  '113321',
  '133121',
  '313121',
  '211331',
  '231131',
  '213113',
  '213311',
  '213131',
  '311123',
  '311321',
  '331121',
  '312113',
  '312311',
  '332111',
  '314111',
  '221411',
  '431111',
  '111224',
  '111422',
  '121124',
  '121421',
  '141122',
  '141221',
  '112214',
  '112412',
  '122114',
  '122411',
  '142112',
  '142211',
  '241211',
  '221114',
  '413111',
  '241112',
  '134111',
  '111242',
  '121142',
  '121241',
  '114212',
  '124112',
  '124211',
  '411212',
  '421112',
  '421211',
  '212141',
  '214121',
  '412121',
  '111143',
  '111341',
  '131141',
  '114113',
  '114311',
  '411113',
  '411311',
  '113141',
  '114131',
  '311141',
  '411131',
  '211412',
  '211214',
  '211232',
  '2331112',
];

/// One physical pattern drives both the Flutter preview and vector printing.
class Barcode128 implements LabelSymbol {
  Barcode128(this.value) {
    if (!supports(value)) {
      throw const FormatException('Expected printable ASCII.');
    }
    final pairs = value.length.isEven && RegExp(r'^[0-9]+$').hasMatch(value);
    final codes = <int>[pairs ? 105 : 104];
    if (pairs) {
      for (int i = 0; i < value.length; i += 2) {
        codes.add(int.parse(value.substring(i, i + 2)));
      }
    } else {
      codes.addAll(value.codeUnits.map((c) => c - 32));
    }
    int sum = codes.first;
    for (int i = 1; i < codes.length; i++) {
      sum += i * codes[i];
    }
    codes.addAll([sum % 103, 106]);
    int x = quietZone;
    for (final code in codes) {
      final widths = _symbols[code];
      for (int j = 0; j < widths.length; j++) {
        final width = widths.codeUnitAt(j) - 48;
        if (j.isEven) bars.add((x, width));
        x += width;
      }
    }
    modules = x + quietZone;
  }
  static const quietZone = 12;
  static bool supports(String value) =>
      value.isNotEmpty && value.codeUnits.every((c) => c >= 32 && c <= 126);
  @override
  final String value;
  final bars = <(int, int)>[];
  @override
  late final int modules;

  @override
  String get svg {
    final path = bars.map((b) => 'M${b.$1} 0h${b.$2}v50h-${b.$2}z').join();
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $modules 50" preserveAspectRatio="none" role="img" aria-label="Code 128">'
        '<rect width="$modules" height="50" fill="white"/><path d="$path" fill="black"/></svg>';
  }
}

String labelFileName(String code, {required bool lot, bool qr = false}) {
  final safe = code.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '-');
  return 'Oyudent-${qr ? 'QR-' : ''}${lot
      ? 'LOT'
      : qr
      ? 'Variant'
      : 'Barcode'}-${safe.substring(0, math.min(65, safe.length))}.html';
}

/// Self-contained print document. Product data is only rendered as escaped
/// text. Printing always requires a user action in the local browser.
String barcodeDocument({
  required LabelSymbol symbol,
  required String product,
  required String variant,
  required String ref,
  required String details,
  required bool lot,
  required bool mn,
}) {
  final escape = const HtmlEscape().convert;
  final code = escape(symbol.value);
  final width = math.max(58, (symbol.modules * .31).ceil() + 6);
  final qr = symbol is QrLabel;
  final kind = lot
      ? (mn ? 'Цуврал' : 'LOT')
      : qr
      ? 'QR'
      : (mn ? 'Цувралын дугаар' : 'Lot number');
  final size = math.max(20, (symbol.modules * .5).ceil());
  final dimensions = qr
      ? 'width:${size}mm;max-width:100%;height:auto'
      : 'width:100%;height:15mm';
  final print = mn ? 'Хэвлэх / PDF хадгалах' : 'Print / Save PDF';
  return '''<!DOCTYPE html>
<html lang="${mn ? 'mn' : 'en'}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>Oyudent · $kind · $code</title>
<style>
body{margin:0;background:#f5f7fc;font:14px Arial,sans-serif;color:#19233c}main{margin:40px auto;width:${width}mm;max-width:100%}
button{border:none;background:#5148d5;border-radius:10px;color:white;padding:14px 16px;font:600 14px Arial;cursor:pointer;margin-bottom:16px}
article{background:white;padding:2mm;break-inside:avoid;color:black;text-align:center;line-height:1.2;overflow-wrap:anywhere}
header{display:flex;justify-content:space-between;gap:1mm;font-weight:bold;font-size:8pt}
h1{font-size:10pt;margin:1.6mm 0 .8mm}p{font-size:8pt;margin:.7mm 0}
svg{display:block;$dimensions;margin:1.8mm auto .8mm}
strong{font:600 10pt monospace;white-space:pre-wrap}
@page{margin:2mm}
@media print{body{background:white}main{margin:0}button{display:none}}
</style></head><body><main>
<button type="button" onclick="window.print()">$print</button>
<article><header><span>OYUDENT</span><span>REF ${escape(ref)}</span></header>
<h1>${escape(product)}</h1><p>${escape(variant)}</p>
${details.isEmpty ? '' : '<p>${escape(details)}</p>'}
${symbol.svg}
<strong>$kind  $code</strong>
</article></main></body></html>''';
}
