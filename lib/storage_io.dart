import 'dart:io';

File _file(String name) {
  final env = Platform.environment;
  final base = Platform.isWindows
      ? env['APPDATA']!
      : Platform.isAndroid
      ? '${Directory.systemTemp.parent.path}/files'
      : Platform.isIOS
      ? '${Directory.systemTemp.parent.path}/Library/Application Support'
      : env['HOME']!;
  return File('$base/Oyudent/WarehouseDemo/$name');
}

Future<String?> readSnapshot() async {
  // Never overwrite a snapshot that an earlier release still uses.
  for (final name in [
    'v47.json',
    'v46.json',
    'v45.json',
    'v44.json',
    'v43.json',
    'v42.json',
    'v41.json',
    'v4.json',
    'v2.json',
    'v1.json',
  ]) {
    final file = _file(name);
    if (await file.exists()) return file.readAsString();
  }
  return null;
}

Future<void> writeSnapshot(String value) async {
  await _write(_file('v47.json'), value);
}

Future<String?> readAccountNotes(String id) async {
  final current = _file('accounts-v47/$id.json');
  if (await current.exists()) return current.readAsString();
  final f = _file('accounts/$id.json');
  if (!await f.exists()) return null;
  return f.readAsString();
}

Future<void> writeAccountNotes(String id, String value) =>
    _write(_file('accounts-v47/$id.json'), value);
Future<void> _write(File f, String value) async {
  await f.parent.create(recursive: true);
  final pending = File('${f.path}.tmp');
  await pending.writeAsString(value, flush: true);
  await pending.rename(f.path);
}
