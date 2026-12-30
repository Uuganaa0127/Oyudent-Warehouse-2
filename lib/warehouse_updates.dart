import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'qwen_download.dart' show downloadAiAsset, fetchWeight;

const _repository = 'Uuganaa0127/Oyudent-Warehouse-2';
final _latest = Uri.https(
  'api.github.com',
  '/repos/$_repository/releases/latest',
);
const _assetHosts = {
  'github.com',
  'release-assets.githubusercontent.com',
  'objects.githubusercontent.com',
};

/// Compare the three published components numerically. Build numbers are
/// internal. A published tag and installer must never be replaced in place.
List<int> _version(String text) {
  if (!RegExp(r'^(0|[1-9]\d{0,4})(\.(0|[1-9]\d{0,4})){2}$').hasMatch(text)) {
    throw const FormatException('version');
  }
  return text.split('.').map(int.parse).toList();
}

bool newerVersion(String candidate, String current) {
  final next = _version(candidate);
  final local = _version(current);
  for (var i = 0; i < next.length; ++i) {
    if (next[i] != local[i]) return next[i] > local[i];
  }
  return false;
}

class WarehouseRelease {
  const WarehouseRelease._(this.version, this.size, this.digest);
  final String version;
  final int size;
  final String digest;
  String get fileName => 'Oyudent-Warehouse-$version-Setup-x64.exe';
  Uri get url => Uri.https(
    'github.com',
    '/$_repository/releases/download/v$version/$fileName',
  );

  static WarehouseRelease? parse(Object? data, String current) {
    if (data is! Map || data['draft'] != false || data['prerelease'] != false) {
      throw const FormatException('release');
    }
    final tag = data['tag_name'];
    if (tag is! String || !tag.startsWith('v')) {
      throw const FormatException('tag');
    }
    final version = tag.substring(1);
    if (!newerVersion(version, current)) return null;
    final assets = data['assets'];
    if (assets is! List) throw const FormatException('assets');
    final asset = assets
        .whereType<Map>()
        .where((a) => a['name'] == 'Oyudent-Warehouse-$version-Setup-x64.exe')
        .singleOrNull;
    final size = asset?['size'];
    final digest = asset?['digest'];
    if (asset == null ||
        asset['state'] != 'uploaded' ||
        size is! int ||
        size <= 0 ||
        size > 250000000 ||
        digest is! String ||
        !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(digest)) {
      throw const FormatException('installer');
    }
    final release = WarehouseRelease._(version, size, digest.substring(7));
    if (asset['browser_download_url'] != release.url.toString()) {
      throw const FormatException('repository');
    }
    return release;
  }
}

Future<WarehouseRelease?> _readRelease(
  http.Client client,
  String current,
) async {
  // No Warehouse client, headers, cookies or account data enter these requests.
  final request = http.Request('GET', _latest)
    ..followRedirects = false
    ..headers.addAll({
      'accept': 'application/vnd.github+json',
      'user-agent': 'Oyudent-Warehouse/$current',
    });
  final response = await client.send(request);
  if (response.statusCode != 200) throw const HttpException('release');
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response.stream) {
    if (bytes.length + chunk.length > 1024 * 1024) {
      throw const FormatException('response');
    }
    bytes.add(chunk);
  }
  return WarehouseRelease.parse(
    jsonDecode(utf8.decode(bytes.takeBytes())),
    current,
  );
}

Future<void> _startSetup(File setup) async {
  if (!Platform.isWindows) throw UnsupportedError('Windows only');
  // Inno waits for this process. No forced close of this or another session.
  await Process.start(
    setup.absolute.path,
    [
      '/SP-',
      '/SILENT',
      '/NORESTART',
      '/NOCLOSEAPPLICATIONS',
      '/NORESTARTAPPLICATIONS',
      '/RELAUNCH=1',
      '/WAITPID=$pid',
    ],
    mode: ProcessStartMode.detached,
    workingDirectory: setup.parent.path,
  );
}

enum UpdatePhase {
  idle,
  checking,
  current,
  available,
  offline,
  downloading,
  verifying,
  blocked,
  invalid,
  failed,
  restarting,
}

/// One instance per app, shared between sign-in and all branches.
class WarehouseUpdates extends ChangeNotifier {
  WarehouseUpdates(
    this.version, {
    http.Client Function()? client,
    Future<void> Function(File)? start,
  }) : _client = client ?? http.Client.new,
       _start = start ?? _startSetup;

  static bool get supported =>
      const bool.fromEnvironment('dart.library.io') && Platform.isWindows;

  final String version;
  final http.Client Function() _client;
  final Future<void> Function(File) _start;
  WarehouseRelease? release;
  UpdatePhase phase = UpdatePhase.idle;
  http.Client? _active;
  bool _closed = false, _cancelled = false;
  int received = 0;

  bool get busy => _active != null || phase == UpdatePhase.restarting;

  void _set(UpdatePhase next) {
    phase = next;
    if (!_closed) notifyListeners();
  }

  Future<void> check() async {
    if (busy || _closed) return;
    final client = _active = _client();
    _set(UpdatePhase.checking);
    var result = UpdatePhase.offline;
    try {
      release = await _readRelease(
        client,
        version,
      ).timeout(const Duration(seconds: 12));
      result = release == null ? UpdatePhase.current : UpdatePhase.available;
    } on FormatException {
      result = UpdatePhase.invalid;
    } on Exception {
      // A failed background check must never block login or offline work.
    } finally {
      client.close();
      _active = null;
      _set(result);
    }
  }

  void cancel() {
    if (phase != UpdatePhase.downloading) return;
    _cancelled = true;
    _active?.close();
  }

  /// Invoked only by the user's explicit "Update and restart" action.
  Future<bool> install(Future<bool> Function() saveBeforeExit) async {
    final next = release;
    if (busy || _closed || next == null) return false;
    final client = _active = _client();
    received = 0;
    _cancelled = false;
    _set(UpdatePhase.downloading);
    Directory? folder;
    var result = UpdatePhase.failed;
    try {
      folder = await Directory.systemTemp.createTemp('Oyudent-Warehouse-');
      final installer = File('${folder.path}/${next.fileName}');
      await fetchWeight(
        file: installer,
        digest: next.digest,
        cancelled: () => _cancelled,
        load: () async => downloadAiAsset(
          client: client,
          uri: next.url,
          maxBytes: next.size,
          allowedHosts: _assetHosts,
          cancelled: () => _cancelled,
          progress: (count) {
            if (_closed || _cancelled) return;
            received = count;
            notifyListeners();
          },
        ),
      );
      if (_closed || _cancelled) return false;
      _set(UpdatePhase.verifying);
      if (await installer.length() != next.size) {
        throw const FormatException('size');
      }
      if (!await saveBeforeExit() || _closed) {
        result = UpdatePhase.blocked;
        return false;
      }
      await _start(installer);
      result = UpdatePhase.restarting;
      return true;
    } on FormatException {
      result = UpdatePhase.invalid;
      return false;
    } on Exception {
      return false;
    } finally {
      client.close();
      if (folder != null && result != UpdatePhase.restarting) {
        try {
          await folder.delete(recursive: true);
        } on FileSystemException {
          // Windows may temporarily have a lock on a quarantined download.
        }
      }
      _active = null;
      _set(_cancelled ? UpdatePhase.available : result);
    }
  }

  @override
  void dispose() {
    _closed = _cancelled = true;
    _active?.close();
    super.dispose();
  }
}
