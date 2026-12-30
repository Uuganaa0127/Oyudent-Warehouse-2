import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_updates.dart';

const _bytes = [77, 90, 12, 34, 56];
const _name = 'Oyudent-Warehouse-0.5.4-Setup-x64.exe';
const _url =
    'https://github.com/Uuganaa0127/Oyudent-Warehouse-2/releases/download/v0.5.4/$_name';
const _api =
    'https://api.github.com/repos/Uuganaa0127/Oyudent-Warehouse-2/releases/latest';

Map<String, dynamic> _metadata({Map<String, dynamic>? asset}) => {
  'tag_name': 'v0.5.4',
  'draft': false,
  'prerelease': false,
  'assets': [
    {
      'name': _name,
      'browser_download_url': _url,
      'digest': 'sha256:${sha256.convert(_bytes)}',
      'size': _bytes.length,
      'state': 'uploaded',
      ...?asset,
    },
  ],
};

void main() {
  test('compare Windows releases numerically and never downgrade', () {
    expect(newerVersion('0.10.0', '0.9.20'), isTrue);
    expect(newerVersion('1.0.0', '0.12.9'), isTrue);
    expect(newerVersion('0.5.10', '0.5.9'), isTrue);
    expect(WarehouseRelease.parse(_metadata(), '0.5.4'), isNull);
    expect(WarehouseRelease.parse(_metadata(), '0.5.5'), isNull);
    for (final bad in ['0.5.4-beta', '../0.5.4', '0.5.4+9', 'v5', '0.05.4']) {
      expect(() => newerVersion(bad, '0.5.3'), throwsFormatException);
    }
  });

  test('app, installer and runner agree on the release version', () async {
    final spec = await File('pubspec.yaml').readAsString();
    expect(spec, contains('version: $demoVersion+'));
    final runner = await File('windows/runner/main.cpp').readAsString();
    expect(runner, contains('Warehouse  |  $demoVersion'));
    final installer = await File('tools/windows/Warehouse.iss').readAsString();
    expect(
      installer,
      contains('Oyudent-Warehouse-{#WarehouseVersion}-Setup-x64'),
    );
  });

  test('never offer an untrusted, incomplete or non-stable installer', () {
    for (final bad in [
      _metadata()..['draft'] = true,
      _metadata()..['prerelease'] = true,
      _metadata()..['assets'] = [],
      _metadata()..['assets'].add(_metadata()['assets'][0]),
      _metadata(asset: {'browser_download_url': 'https://example.org/$_name'}),
      _metadata(asset: {'name': 'wrong.exe'}),
      _metadata(asset: {'state': 'pending'}),
      _metadata(asset: {'size': 250000001}),
      _metadata(asset: {'digest': null}),
      _metadata(asset: {'digest': 'sha256:0000'}),
    ]) {
      expect(() => WarehouseRelease.parse(bad, '0.5.3'), throwsFormatException);
    }
  });

  test(
    'check only fetches metadata, explicit upgrade verifies before launch',
    () async {
      final urls = <String>[];
      final actions = <String>[];
      final updates = WarehouseUpdates(
        '0.5.3',
        client: () => MockClient((request) async {
          expect(request.headers.containsKey('authorization'), isFalse);
          expect(request.headers.containsKey('cookie'), isFalse);
          expect(request.followRedirects, isFalse);
          urls.add(request.url.toString());
          if (urls.length == 1) {
            return http.Response(jsonEncode(_metadata()), 200);
          }
          if (urls.length == 2) {
            return http.Response(
              '',
              302,
              headers: {
                'location': 'https://release-assets.githubusercontent.com/fake',
              },
            );
          }
          return http.Response.bytes(_bytes, 200);
        }),
        start: (file) async {
          expect(file.uri.pathSegments.last, _name);
          expect(await file.readAsBytes(), _bytes);
          actions.add('launch');
          addTearDown(() => file.parent.delete(recursive: true));
        },
      );
      await updates.check();
      expect(updates.phase, UpdatePhase.available);
      expect(urls, [_api]);
      expect(actions, isEmpty);
      final started = await updates.install(() async {
        actions.add('save');
        return true;
      });
      expect(started, isTrue);
      expect(actions, ['save', 'launch']);
      expect(urls, [
        _api,
        _url,
        'https://release-assets.githubusercontent.com/fake',
      ]);
      expect(updates.phase, UpdatePhase.restarting);
      expect(await updates.install(() async => true), isFalse);
    },
  );

  test(
    'wrong hash, truncated body and unapproved redirects all fail closed',
    () async {
      for (final response in [
        http.Response.bytes([77, 90, 0, 1, 2], 200),
        http.Response.bytes([77, 90], 200),
        http.Response(
          '',
          302,
          headers: {'location': 'https://example.org/untrusted'},
        ),
        http.Response('', 302, headers: {'location': 'http://github.com/file'}),
        http.Response(
          '',
          302,
          headers: {'location': 'https://github.com:8080/file'},
        ),
      ]) {
        final updates = WarehouseUpdates(
          '0.5.3',
          client: () => MockClient((r) async {
            if (r.url.toString() == _api) {
              return http.Response(jsonEncode(_metadata()), 200);
            }
            expect(r.url.toString(), _url);
            return response;
          }),
          start: (_) async => fail('should not launch'),
        );
        await updates.check();
        expect(await updates.install(() async => true), isFalse);
        expect(updates.phase, UpdatePhase.invalid);
      }
    },
  );

  test(
    'a cancelled download can retry and a failed save prevents restart',
    () async {
      final begin = Completer<void>();
      final body = Completer<http.Response>();
      final updates = WarehouseUpdates(
        '0.5.3',
        client: () => MockClient((r) async {
          if (r.url.toString() == _api) {
            return http.Response(jsonEncode(_metadata()), 200);
          }
          if (!begin.isCompleted) begin.complete();
          return body.future;
        }),
        start: (_) async => fail('should not launch'),
      );
      await updates.check();
      final action = updates.install(() async => true);
      await begin.future;
      updates.cancel();
      body.complete(http.Response.bytes(_bytes, 200));
      expect(await action, isFalse);
      expect(updates.phase, UpdatePhase.available);
      expect(await updates.install(() async => false), isFalse);
      expect(updates.phase, UpdatePhase.blocked);
    },
  );

  test(
    'flush local drafts and block restart during work or save failure',
    () async {
      final saves = <String>[];
      final w = Workspace(StockBook.demo(), save: (s) async => saves.add(s));
      w.saveDraft('update-test', {'draft': 'pending text'});
      expect(await w.prepareForUpdate(), isTrue);
      expect(saves.single, contains('pending text'));
      w.sending = true;
      expect(await w.prepareForUpdate(), isFalse);
      w.sending = false;
      w.invoicesBusy = true;
      expect(await w.prepareForUpdate(), isFalse);
      final broken = Workspace(
        StockBook.demo(),
        save: (_) async => throw const FileSystemException(),
      );
      broken.saveDraft('update-test', {'draft': 'test'});
      expect(await broken.prepareForUpdate(), isFalse);
      expect(broken.saveFailed, isTrue);
    },
  );

  test('offline and rate limited checks are recoverable', () async {
    var tries = 0;
    final updates = WarehouseUpdates(
      '0.5.4',
      client: () => MockClient((request) async {
        tries++;
        if (tries == 1) throw const SocketException('offline');
        if (tries == 2) return http.Response('', 403);
        return http.Response(jsonEncode(_metadata()), 200);
      }),
    );
    await updates.check();
    expect(updates.phase, UpdatePhase.offline);
    await updates.check();
    expect(updates.phase, UpdatePhase.offline);
    await updates.check();
    expect(updates.phase, UpdatePhase.current);
  });

  for (final login in [true, false]) {
    testWidgets(
      'show update and postpone on ${login ? "sign-in" : "sidebar"}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = login
            ? const Size(340, 680)
            : const Size(1280, 860);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final updates = WarehouseUpdates(
          '0.5.3',
          client: () => MockClient((r) async {
            expect(r.url.toString(), _api);
            return http.Response(jsonEncode(_metadata()), 200);
          }),
        );
        final w = Workspace(
          StockBook.demo(),
          showLogin: login,
          updates: updates,
        );
        await tester.pumpWidget(WarehouseApp(model: w));
        await tester.pumpAndSettle();
        final button = find.byKey(const ValueKey('warehouse-update'));
        expect(button, findsOneWidget);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text('Update and restart'), findsOneWidget);
        await tester.tap(find.text('Later'));
        await tester.pumpAndSettle();
        expect(updates.phase, UpdatePhase.available);
        expect(find.text('Update and restart'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
