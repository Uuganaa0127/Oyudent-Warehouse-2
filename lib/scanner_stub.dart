import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

bool get cameraSupported => Platform.isWindows;

/// A one-use loopback page runs the same offline ZXing reader as the web app.
/// Only an opaque session URL is passed to the browser. No account, stock,
/// camera frames, or other warehouse data are shared with the page.
class ProductCamera {
  ProductCamera({
    Future<void> Function(Uri)? launch,
    this.timeout = const Duration(minutes: 2),
  }) : _launch = launch ?? _openBrowser;

  final Duration timeout;
  final Future<void> Function(Uri) _launch;
  final _result = Completer<String?>();
  bool _submitted = false;

  static Future<void> _openBrowser(Uri url) async {
    if (!Platform.isWindows) throw UnsupportedError('Use a USB reader');
    final windows = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    await Process.start('$windows\\explorer.exe', [
      url.toString(),
    ], mode: ProcessStartMode.detached);
  }

  void cancel() {
    if (!_result.isCompleted) _result.complete(null);
  }

  static const _assets = {
    'desktop_scan.html': 'text/html',
    'desktop_scan.js': 'text/javascript',
    'camera.js': 'text/javascript',
    'camera.css': 'text/css',
    'vendor/zxing/library-0.21.3.min.js': 'text/javascript',
  };

  Future<String?> read({required bool mn}) async {
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(24, (_) => random.nextInt(256)),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      if (_result.isCompleted) return null;
      final url = Uri(
        scheme: 'http',
        host: server.address.address,
        port: server.port,
        path: '/$token/desktop_scan.html',
        queryParameters: {'lang': mn ? 'mn' : 'en'},
      );
      server.listen(
        (request) => unawaited(_serve(request, url, token)),
        onError: (Object error) {
          if (!_result.isCompleted) _result.completeError(error);
        },
      );
      unawaited(
        _launch(url).catchError((Object error) {
          if (!_result.isCompleted) _result.completeError(error);
        }),
      );
      return await _result.future.timeout(timeout);
    } finally {
      cancel();
      await server.close(force: true);
    }
  }

  Future<void> _serve(HttpRequest request, Uri url, String token) async {
    final response = request.response;
    String? submitted;
    try {
      response.statusCode = HttpStatus.badRequest;
      response.headers
        ..set('Cache-Control', 'no-store')
        ..set('Referrer-Policy', 'same-origin')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Permissions-Policy', 'camera=(self), microphone=()')
        ..set(
          'Content-Security-Policy',
          "default-src 'none'; script-src 'self'; style-src 'self'; media-src 'self' blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
        );
      final path = request.uri.path;
      final prefix = '/$token/';
      if (_result.isCompleted ||
          request.headers.value('host') != url.authority ||
          !path.startsWith(prefix)) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final name = path.substring(prefix.length);
      final mime = _assets[name];
      if (request.method == 'GET' && mime != null) {
        final data = await rootBundle.load('web/$name');
        response.statusCode = HttpStatus.ok;
        response.headers.set('Content-Type', '$mime; charset=utf-8');
        response.add(Uint8List.sublistView(data));
      } else if (request.method == 'HEAD' && name == 'pending') {
        response.statusCode = HttpStatus.noContent;
      } else if (request.method == 'POST' && name == 'result') {
        if (request.headers.value('origin') != url.origin ||
            request.headers.contentType?.mimeType != 'text/plain' ||
            request.contentLength < 0 ||
            request.contentLength > 4096) {
          response.statusCode = HttpStatus.badRequest;
          return;
        }
        final text = (await utf8.decoder.bind(request).join()).trim();
        if (_result.isCompleted || _submitted) return;
        _submitted = true;
        submitted = text;
        response.statusCode = HttpStatus.noContent;
      } else {
        response.statusCode = HttpStatus.notFound;
      }
    } on FormatException {
      // Invalid UTF-8 or request headers leave the default 400 response.
    } on IOException {
      // The browser can disconnect at any point, e.g. closing the tab.
    } catch (error) {
      if (!_result.isCompleted) _result.completeError(error);
    } finally {
      try {
        await response.close();
      } on IOException {
        // The app may already have cancelled the scan and closed the server.
      }
      if (submitted != null && !_result.isCompleted) {
        _result.complete(submitted.isEmpty ? null : submitted);
      }
    }
  }
}
