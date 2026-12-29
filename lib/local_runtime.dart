import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'qwen_download.dart';

const runtimeDigests = {
  'cudart-llama-bin-win-cuda-12.4-x64.zip':
      '8c79a9b226de4b3cacfd1f83d24f962d0773be79f1e7b75c6af4ded7e32ae1d6',
  'llama-b13677-bin-win-cpu-x64.zip':
      '48b3f5df8b5c3e69e063340dc39cb83c2221e5d4af49626605092202c5d663f0',
  'llama-b13677-bin-win-cuda-12.4-x64.zip':
      '303ebca35c1d58a04d22d7038b3646123f23cee7ae35a33e9b52b4901bf61a81',
};

// Use the Windows ZIP reader to stream large CUDA libraries to disk. Only
// fixed, verified release archives reach this code. Never expand entry paths.
const _extract = r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($env:OYUDENT_ZIP)
try {
    $size = 0L
    foreach ($entry in $zip.Entries) {
        $name = [IO.Path]::GetFileName($entry.FullName)
        if ($name -notmatch '^(?:llama-server\.exe|[A-Za-z0-9_.+-]+\.dll|LICENSE[-.A-Za-z0-9_+]*)$') { continue }
        $size += $entry.Length
        if ($size -gt 4GB) { throw 'Archive is too large' }
        $dest = [IO.Path]::Combine($env:OYUDENT_BIN, $name)
        if ($name -like 'LICENSE*' -and [IO.File]::Exists($dest)) { continue }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $false)
    }
} finally {
    $zip.Dispose()
}
''';

Future<void> unpackRuntime(File archive, Directory destination) async {
  final win = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  final result = await Process.run(
    '$win/System32/WindowsPowerShell/v1.0/powershell.exe',
    ['-NoLogo', '-NoProfile', '-NonInteractive', '-Command', _extract],
    environment: {
      'OYUDENT_ZIP': archive.absolute.path,
      'OYUDENT_BIN': destination.absolute.path,
    },
  );
  if (result.exitCode != 0) throw const FormatException('unpack');
}

class LocalRuntime {
  const LocalRuntime(this.bin, {required this.cpu});
  final Directory bin;
  final bool cpu;
  static LocalRuntime? active;

  static Directory get home {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) throw const FormatException('profile');
    return Directory('$local/Oyudent/Warehouse/ai');
  }

  String get server => File('${bin.path}/llama-server.exe').absolute.uri.toFilePath();
  String get model => cpu ? 'cpu:qwen' : 'qwen';
  Map<String, String> get environment => {
    'OYUDENT_MANAGED_SERVER': server,
    'OYUDENT_INVOICE_CPU': cpu ? '1' : '0',
    // Include the bundled Visual C++ redistributable in child processes only.
    'PATH': '${File(Platform.resolvedExecutable).parent.path};${Platform.environment['PATH'] ?? ''}',
  };

  Future<bool> complete() async {
    for (final name in [
      'llama-server.exe',
      'llama.dll',
      'ggml.dll',
      'mtmd.dll',
      if (!cpu) 'ggml-cuda.dll',
    ]) {
      final file = File('${bin.path}/$name');
      if (!await file.exists() || await file.length() == 0) return false;
    }
    return true;
  }

  static Future<LocalRuntime?> installed(Directory root) async {
    try {
      final marker = File('${root.path}/active.json');
      if (!await marker.exists()) return null;
      final data = jsonDecode(await marker.readAsString());
      if (data is! Map || data['cpu'] is! bool || data['bin'] is! String) {
        return null;
      }
      final name = data['bin'] as String;
      if (!RegExp(r'^b13677-[A-Za-z0-9_-]+$').hasMatch(name)) return null;
      final engine = LocalRuntime(
        Directory('${root.path}/$name'),
        cpu: data['cpu'] as bool,
      );
      if (!await engine.complete()) return null;
      final digest = await sha256.bind(File(engine.server).openRead()).first;
      if (digest.toString() != data['sha256']) return null;
      return engine;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> activate() async {
    if (!await complete()) throw const FormatException('incomplete');
    final digest = await sha256.bind(File(server).openRead()).first;
    final receipt = File('${bin.path}/active.tmp');
    await receipt.writeAsString(
      jsonEncode({
        'bin': bin.uri.pathSegments.where((s) => s.isNotEmpty).last,
        'cpu': cpu,
        'sha256': digest.toString(),
      }),
      flush: true,
    );
    await receipt.rename('${bin.parent.path}/active.json');
  }
}

Future<LocalRuntime?> loadLocalAi() async {
  if (!canDownloadWeights) return null;
  try {
    for (final name in modelFiles.keys) {
      final file = File('${modelFolder.path}/$name');
      if (!await file.exists() || await file.length() == 0) return null;
    }
    return await LocalRuntime.installed(LocalRuntime.home);
  } on FormatException {
    return null;
  } on FileSystemException {
    return null;
  }
}
