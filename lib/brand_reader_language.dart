part of 'brand_reader.dart';

/// Keep language examples isolated from invoices, variants and images. Include
/// corrected fields only after a reviewer explicitly approves the result.
String _languageId(_Row row) =>
    sha256.convert(utf8.encode(_key(row))).toString();

String _jsDate(Object? stamp) {
  final date = DateTime.tryParse(_norm(stamp));
  return DateTime.fromMillisecondsSinceEpoch(
    date?.millisecondsSinceEpoch ?? 0,
    isUtc: true,
  ).toIso8601String();
}

const _outputs = ['en', 'mn', 'mnName'];

void approveBrandTranslation(
  List<Map<String, dynamic>> records,
  Map<String, dynamic> row, {
  Map<String, dynamic>? generated,
}) {
  final key = _key(row);
  final prior = _reviewed(records)[key];
  final id = prior?['id'] ?? _languageId(row);
  final date = _jsDate(row['approved']);
  final history = [...?prior?['corrections'] as List?];
  final changes = <_Row>[];
  final original = generated ?? prior;
  if (original != null) {
    for (final field in _outputs) {
      final before = _norm(original[field]);
      if (before.isNotEmpty && before != _norm(row[field])) {
        changes.add({
          'field': field,
          'before': original[field],
          'after': row[field],
        });
      }
    }
  }
  if (changes.isNotEmpty) {
    history.insert(0, {
      'id': id,
      'title': row['title'],
      'revision': history.length + 1,
      'approved': true,
      'date': date,
      'changes': changes,
    });
  }
  records.removeWhere((r) => _key(r) == key);
  records.insert(0, {
    ...row,
    'approved': date,
    'id': id,
    'corrections': history,
  });
}

List<_Row> _languageRecords(Iterable<_Row> rows) => [
  for (final row in _reviewed(rows).values)
    {
      'id': row['id'] ?? _languageId(row),
      'approved': _jsDate(row['approved']),
      for (final k in [..._fields, ..._outputs]) k: row[k] ?? '',
      if (row['corrections'] is List) 'corrections': row['corrections'],
    },
];

class BrandLanguagePreview {
  final List<Map<String, dynamic>> records, terms;
  final int corrections, skipped;
  const BrandLanguagePreview(
    this.records,
    this.terms,
    this.corrections,
    this.skipped,
  );
  bool get empty => records.isEmpty && terms.isEmpty;
}

Future<BrandLanguagePreview> previewBrandLanguage(
  String text,
  List<Map<String, dynamic>> records,
  List<Map<String, dynamic>> terms,
) async {
  if (utf8.encode(text).length > 16000000) {
    throw const FormatException('Choose a language file up to 16 MB.');
  }
  dynamic file;
  try {
    file = jsonDecode(text);
  } on FormatException {
    throw const FormatException(
      'Select a valid Warehouse AI language JSON file.',
    );
  }
  final result = await _invoke('worker.mjs', {
    'action': 'languagePreview',
    'file': file,
    'records': _languageRecords(records),
    'terms': terms,
  });
  return BrandLanguagePreview(
    (result['records'] as List).cast<_Row>(),
    (result['terms'] as List).cast<_Row>(),
    result['corrections'],
    result['skipped'],
  );
}

/// The original importer works on JSON. A system file chooser supplies only
/// the selected local path. Neither file names nor product text become commands.
Future<String?> pickBrandLanguage() async {
  if (!brandSearchAvailable) throw const FormatException(_unsupported);
  final windows = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  final answer = await Process.run(
    '$windows/System32/WindowsPowerShell/v1.0/powershell.exe',
    [
      '-NoProfile',
      '-STA',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      r'''
      $ErrorActionPreference='Stop'
      Add-Type -AssemblyName System.Windows.Forms
      [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
      $picker=[Windows.Forms.OpenFileDialog]::new()
      try {
        $picker.Title='Import Warehouse AI language'
        $picker.Filter='Warehouse AI language (*.json)|*.json'
        $picker.CheckFileExists=$true
        if($picker.ShowDialog() -eq [Windows.Forms.DialogResult]::OK){
          [Console]::Out.Write($picker.FileName)
        }
      } finally { $picker.Dispose() }
    ''',
    ],
    stdoutEncoding: utf8,
  );
  if (answer.exitCode != 0) {
    throw const FormatException('Unable to open the file chooser.');
  }
  final path = answer.stdout as String;
  if (path.isEmpty) return null;
  final file = File(path);
  if (!path.toLowerCase().endsWith('.json') || await file.length() > 16000000) {
    throw const FormatException('Choose a language JSON file up to 16 MB.');
  }
  return file.readAsString();
}

Future<String> brandLanguageFile(
  List<Map<String, dynamic>> records,
  List<Map<String, dynamic>> terms,
) async {
  final result = await _invoke('worker.mjs', {
    'action': 'languageExport',
    'records': _languageRecords(records),
    'terms': terms,
  });
  return jsonEncode(result['file']);
}

Future<String> exportBrandLanguage(
  List<Map<String, dynamic>> records,
  List<Map<String, dynamic>> terms,
) async {
  final content = await brandLanguageFile(records, terms);
  final profile = Platform.environment['USERPROFILE'];
  if (profile == null || !RegExp(r'^[A-Za-z]:[\\/]').hasMatch(profile)) {
    throw const FormatException('The local Documents folder is unavailable.');
  }
  final folder = await Directory('$profile/Documents/Oyudent/Language')
      .create(recursive: true);
  final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
  final output = File('${folder.path}/Oyudent-Language-$stamp.json');
  await output.create(exclusive: true);
  await output.writeAsString(content, flush: true);
  return output.path;
}
