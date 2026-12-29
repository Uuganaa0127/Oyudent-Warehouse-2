// Run the local-server client path with:
// flutter test --platform chrome --dart-define=WAREHOUSE_SERVER=true test/warehouse_server_mode_test.dart
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

const _branch = '10';
const _archive = [
  {
    'product': 'Шүдний материал',
    'detail': 'LOT-1',
    'expected': 3.5,
    'counted': 0,
    'at': '2026-12-29T01:02:03Z',
    'key': 'stock-1',
  },
];
const _submission = {
  'action': 'submit',
  'nonce': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  'photos': [
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
        '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  ],
  'fields': {'name': 'Материал', 'lot': 'LOT-1'},
};

WarehouseApi _api(List<http.Request> requests, List<Object> replies) {
  final client = MockClient((request) async {
    requests.add(request);
    final data = replies[requests.length - 1];
    return http.Response.bytes(
      utf8.encode(jsonEncode({'status': 'success', 'data': data})),
      200,
    );
  });
  addTearDown(client.close);
  return WarehouseApi('fixture', client: client);
}

void _checkRoute(List<http.Request> requests, String path) {
  for (final request in requests) {
    expect(request.url.origin, Uri.base.origin);
    expect(request.url.path, '/warehouse-api/$path');
    expect(request.url.queryParameters['branch_id'], _branch);
    expect(request.headers['Authorization'], 'Bearer fixture');
    expect(request.followRedirects, isFalse);
  }
}

void main() {
  if (!kIsWeb || !const bool.fromEnvironment('WAREHOUSE_SERVER')) {
    test('Direct mode cannot send archives or box photos to Admin', () async {
      final requests = <http.Request>[];
      final api = _api(requests, []);
      final unsupported = throwsA(isA<WarehouseApiException>());
      await expectLater(api.archiveCount(_branch, _archive), unsupported);
      await expectLater(api.archivedCounts(_branch), unsupported);
      await expectLater(
        api.boxRequests(_branch, payload: _submission),
        unsupported,
      );
      expect(requests, isEmpty);
    });
    return;
  }

  test(
    'Archive save, list and detail stay on the local counts route',
    () async {
      final requests = <http.Request>[];
      const headers = [
        {'id': 17, 'n': 1, 'saved': '2026-12-29T01:03:00Z'},
      ];
      final api = _api(requests, [
        {'id': 17},
        headers,
        _archive,
      ]);
      final saved = await api.archiveCount(_branch, _archive);
      expect(saved['data']['id'], 17);
      expect(await api.archivedCounts(_branch), headers);
      expect(await api.archivedCounts(_branch, id: '17'), _archive);
      _checkRoute(requests, 'counts');
      expect(requests.map((r) => r.method), ['POST', 'GET', 'GET']);
      expect(jsonDecode(utf8.decode(requests.first.bodyBytes)), _archive);
      expect(requests.last.url.queryParameters['id'], '17');
    },
  );

  test(
    'Box registration keeps the selected branch, request ID and photos',
    () async {
      final requests = <http.Request>[];
      const item = {'id': 7, 'branch': _branch, 'state': 'manual'};
      final api = _api(requests, [
        {'id': 7, 'state': 'manual'},
        {
          'admin': true,
          'requests': [item],
        },
        {...item, 'photos': _submission['photos']},
        {'id': 7},
        {'id': 7},
      ]);
      final created = await api.boxRequests(_branch, payload: _submission);
      expect(created['id'], 7);
      expect((await api.boxRequests(_branch))['requests'], [item]);
      final detail = await api.boxRequests(_branch, id: '7');
      expect(detail['photos'], _submission['photos']);
      for (final action in ['claim', 'complete']) {
        final result = await api.boxRequests(
          _branch,
          id: '7',
          payload: {'action': action},
        );
        expect(result['id'], 7);
      }
      _checkRoute(requests, 'box-requests');
      expect(requests.map((r) => r.method), [
        'POST',
        'GET',
        'GET',
        'POST',
        'POST',
      ]);
      expect(requests.map((r) => r.url.queryParameters['id']), [
        null,
        null,
        '7',
        '7',
        '7',
      ]);
      expect(
        requests
            .where((r) => r.method == 'POST')
            .map((r) => jsonDecode(utf8.decode(r.bodyBytes))),
        [
          {..._submission, 'branch': _branch},
          {'action': 'claim'},
          {'action': 'complete'},
        ],
      );
    },
  );
}
