import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Run the packaged functions in Windows PowerShell, as the desktop app does,
/// with a disposable profile and a synthetic entry point. Never launch a model.
Future<Map<String, dynamic>> worker(
  String path,
  Directory profile,
  String commands, {
  Map<String, String> options = const {},
}) async {
  final script = await File(path).readAsString();
  final entry = script.lastIndexOf('\ntry {');
  expect(entry, greaterThan(0));
  final program = '${script.substring(0, entry)}\n$commands';
  expect(program.length, lessThan(31000));
  final result = await Process.run(
    '${Platform.environment['SystemRoot']}/System32/WindowsPowerShell/v1.0/powershell.exe',
    [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      program,
    ],
    environment: {
      'USERPROFILE': profile.path,
      'OYUDENT_READER_MODEL': 'qwen',
      'OYUDENT_BRAND_GGUF': '',
      'OYUDENT_BRAND_LLAMA_SERVER': '',
      'OYUDENT_WAREHOUSE_AI': '',
      'OYUDENT_BRAND_PROBE': '1',
      'OYUDENT_BRAND_GPU': '',
      ...options,
    },
    stdoutEncoding: utf8,
  );
  expect(result.exitCode, 0, reason: result.stderr.toString());
  return jsonDecode(result.stdout as String) as Map<String, dynamic>;
}

const invoice = 'assistant/invoice.ps1';
const translator = 'assistant/brand/translate.ps1';

void main() {
  late Directory profile;
  setUp(() async {
    profile = await Directory.systemTemp.createTemp('local AI setup ');
  });
  tearDown(() => profile.delete(recursive: true));

  test(
    'A clean PC and the translator select the same paired model and GPU',
    () async {
      const probes = r'''
function Get-ReaderDevices {
    'NVIDIA GeForce RTX 3050, 8192, 7600, GPU-unavailable'
    'NVIDIA GeForce RTX 3060, 6144, 5912, GPU-selected'
    'NVIDIA GeForce RTX 4080, 16384, 1380, GPU-busy'
}
# Test the search order with tiny stand-ins, without creating real weights.
function Test-ReaderWeight($file, $minimum) { return $true }
function Test-TextModel($path, [switch]$Projector) { return $true }
$p = Get-ReaderProfile
Complete-Request @{ model=$p.model; adapter=$p.projector; ready=$p.ready
    gpu=$env:CUDA_VISIBLE_DEVICES; eligible=$p.eligible; runtime=$p.runtime }
''';
      final empty = await worker(invoice, profile, probes);
      expect(empty['eligible'], true);
      expect(empty['gpu'], 'GPU-selected');
      expect(empty['runtime'], false);
      expect(empty['ready'], false);
      expect(empty['model'], null);

      final root = Directory('${profile.path}/Oyudent-AI/Models');
      final folder = Directory('${root.path}/Qwen3-VL-4B');
      await folder.create(recursive: true);
      const legacyName = 'Qwen3-VL-4B-Other-Q4.gguf';
      const model = 'Qwen3VL-4B-Instruct-Q4_K_M.gguf';
      const projector = 'mmproj-Qwen3VL-4B-Instruct-Q8_0.gguf';
      for (final name in [legacyName, model, projector, 'mmproj-old.gguf']) {
        await File('${folder.path}/$name').writeAsString('test');
      }
      await File('${root.path}/$legacyName').writeAsString('test');
      final reader = await worker(invoice, profile, probes);
      final translation = await worker(translator, profile, probes);
      expect(reader['model'], endsWith(model));
      expect(reader['adapter'], endsWith(projector));
      expect(translation['model'], reader['model']);
      expect(translation['gpu'], 'GPU-selected');
      expect(translation['ready'], false);
    },
    skip: !Platform.isWindows,
  );

  test(
    'Setup tests structured text and a synthetic image before activation',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <Map<String, dynamic>>[];
      final answers = [
        '{"value":"OK"}',
        'red',
        '{"value":"OK"}',
        'blue',
        '{"value":"wrong"}',
      ];
      server.listen((request) async {
        expect(request.uri.path, '/v1/chat/completions');
        expect(request.method, 'POST');
        final content = await utf8.decoder.bind(request).join();
        final data = jsonDecode(content) as Map<String, dynamic>;
        requests.add(data);
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': answers.removeAt(0)},
              },
            ],
          }),
        );
        await request.response.close();
      });
      final reply = await worker(
        invoice,
        profile,
        r'''
Add-Type -AssemblyName System.Net.Http
$handler = [Net.Http.HttpClientHandler]::new()
$handler.UseProxy = $false
$handler.AllowAutoRedirect = $false
$client = [Net.Http.HttpClient]::new($handler)
$client.Timeout = [TimeSpan]::FromSeconds(5)
try {
    $url = 'http://127.0.0.1:' + $env:FIXTURE_PORT
    $pass = Test-ReaderInference $client $url
    $visionFail = Test-ReaderInference $client $url
    $textFail = Test-ReaderInference $client $url
    Complete-Request @{ pass=$pass; visionFail=$visionFail; textFail=$textFail }
} finally { $client.Dispose() }
''',
        options: {'FIXTURE_PORT': server.port.toString()},
      );
      expect(reply, {'pass': true, 'visionFail': false, 'textFail': false});
      expect(requests, hasLength(5));
      expect(requests.first['response_format']['type'], 'json_object');
      final image =
          requests[1]['messages'][0]['content'][1]['image_url']['url']
              as String;
      expect(image, startsWith('data:image/png;base64,'));
      final bytes = base64Decode(image.split(',').last);
      expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(bytes.sublist(16, 24), [0, 0, 0, 128, 0, 0, 0, 128]);
    },
    skip: !Platform.isWindows,
  );
}
