import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

bool get canExportLabel => true;

Future<bool> exportLabelDocument(
  String name,
  String document, {
  required bool preview,
}) async {
  final blob = web.Blob(
    [document.toJS].toJS,
    web.BlobPropertyBag(type: 'text/html;charset=utf-8'),
  );
  final url = web.URL.createObjectURL(blob);
  try {
    if (preview) {
      final window = web.window.open(url, '_blank');
      if (window == null) throw StateError('Print preview blocked.');
      window.opener = null;
    } else {
      final link = web.HTMLAnchorElement()
        ..href = url
        ..download = name;
      web.document.body!.appendChild(link);
      link.click();
      link.remove();
    }
  } finally {
    Timer(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
  }
  return true;
}
