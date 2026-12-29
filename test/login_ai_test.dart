import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/local_ai_setup.dart';
import 'package:oyudent_warehouse/local_runtime.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

import 'connected_home_test.dart' show fixture, user;

LocalAiStatus _status({
  bool installed = false,
  bool started = false,
  bool managed = false,
  bool eligible = true,
  String model = 'qwen',
  int free = 9500,
  int disk = 40000,
}) => LocalAiStatus.fromProbe({
  'eligible': eligible,
  'gpu': 'NVIDIA GeForce RTX 3060',
  'cpu': 'Intel Core i7',
  'ramMiB': 32768,
  'totalMiB': 12288,
  'freeMiB': free,
  'diskMiB': disk,
  'modelId': model,
  'runtime': installed || managed,
  'managed': managed,
  'cuda': installed,
  'model': installed,
  'started': started,
});

class _Setup implements LocalAiSetup {
  _Setup(this.info);
  LocalAiStatus info;
  final actions = <String>[];
  String? fail;
  Completer<void>? download;
  Completer<void>? loading;
  Completer<LocalAiStatus>? waiting;

  @override
  Future<LocalAiStatus> probe() async {
    actions.add('probe');
    if (fail == 'probe') throw const FormatException('probe');
    return waiting == null ? info : await waiting!.future;
  }

  @override
  Future<LocalAiStatus> start() async {
    actions.add('start');
    await loading?.future;
    if (fail == 'start') throw const FormatException('start');
    return _status(installed: true, started: true, model: info.modelId);
  }

  @override
  Future<LocalAiStatus> install(
    LocalAiProgress progress, {
    required LocalAiStatus approved,
  }) async {
    actions.add('install');
    expect(approved, same(info));
    progress('model', 18 * 1048576);
    await download?.future;
    if (fail == 'download') throw const FormatException('download');
    return info = _status(installed: true);
  }

  @override
  void cancel() {
    actions.add('cancel');
    download?.completeError(const FormatException('cancelled'));
  }
}

Finder _key(String value) => find.byKey(ValueKey(value));
Future<void> _tap(WidgetTester t, Finder target, {bool settle = true}) async {
  await t.ensureVisible(target);
  await t.pump();
  await t.tap(target);
  await t.pump();
  if (settle) await t.pumpAndSettle();
}

Future<Workspace> _open(
  WidgetTester t,
  _Setup setup, {
  bool mn = false,
  bool alreadyOn = false,
  Workspace? workspace,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = mn ? const Size(320, 640) : const Size(1280, 860);
  addTearDown(t.view.reset);
  final w = (workspace ?? Workspace(StockBook.demo(), showLogin: true))
    ..mn = mn
    ..productAI = alreadyOn
    ..productModel = alreadyOn ? 'cpu:qwen4b' : 'auto';
  await t.pumpWidget(
    MaterialApp(
      theme: appTheme(),
      home: Builder(
        builder: (c) => Scaffold(
          body: TextButton(
            onPressed: () => showDialog<void>(
              context: c,
              builder: (_) => LocalAiDialog(w, setup: setup),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await _tap(t, find.text('Open'), settle: setup.loading == null);
  if (setup.loading != null) await t.pump(const Duration(milliseconds: 400));
  return w;
}

void main() {
  testWidgets('Start AI and product tools are available before signing in', (
    t,
  ) async {
    final w = Workspace(StockBook.demo(), showLogin: true);
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    expect(_key('login-start-ai'), findsOneWidget);
    expect(find.text('Start AI'), findsOneWidget);
    expect(_key('login-ai'), findsOneWidget);
    expect(_key('login-submit'), findsOneWidget);
    expect(w.session, isNull);
  });

  for (final mn in [false, true]) {
    testWidgets(
      'Fresh Windows PC can install and start from login in one tap mn=$mn',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = mn ? const Size(320, 640) : const Size(1280, 860);
        addTearDown(t.view.reset);
        final helper = _Setup(_status());
        String? saved;
        final w = Workspace(
          StockBook.demo(),
          showLogin: true,
          aiSetup: helper,
          save: (value) async {
            saved = value;
          },
        )..mn = mn;
        await t.pumpWidget(WarehouseApp(model: w));
        await w.refreshHardware(findRuntime: () async => null);
        await t.pumpAndSettle();
        expect(helper.actions, ['probe']);
        expect(find.textContaining('3.5 GiB'), findsOneWidget);
        expect(find.textContaining('Hugging Face'), findsOneWidget);
        expect(find.textContaining('GitHub'), findsOneWidget);
        await _tap(t, _key('login-start-ai'));
        expect(helper.actions, ['probe', 'install', 'start']);
        expect(w.session, isNull);
        expect(w.readerActive, isTrue);
        expect(w.productAI, isTrue);
        expect(w.learning.enabled, isFalse);
        expect(w.readerModel, 'qwen');
        expect(w.productModel, 'qwen');
        expect(jsonDecode(saved!)['deviceAI'], 'qwen');
        await _tap(t, _key('local-ai-close'));
        expect(
          find.text(mn ? 'Дотоод AI тохиргоо' : 'Local AI settings'),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'No installation on passive launch or when a working model exists',
    (t) async {
      final helper = _Setup(_status(installed: true, model: 'gemma'));
      final w = Workspace(StockBook.empty(), showLogin: true, aiSetup: helper);
      await t.pumpWidget(WarehouseApp(model: w));
      await w.refreshHardware(findRuntime: () async => null);
      await t.pumpAndSettle();
      expect(helper.actions, ['probe']);
      expect(w.localAI, isFalse);
      expect(find.textContaining('Install and start'), findsNothing);
      await _tap(t, _key('login-start-ai'));
      expect(helper.actions.where((a) => a == 'start'), hasLength(1));
      expect(helper.actions, isNot(contains('install')));
      expect(w.readerModel, 'gemma');
      expect(w.productModel, 'gemma');
    },
  );

  testWidgets(
    'Opening product setup after login reuses Gemma without the Qwen installer',
    (t) async {
      final helper = _Setup(_status(installed: true, model: 'gemma'));
      final w = Workspace(StockBook.empty(), showLogin: true, aiSetup: helper);
      await t.pumpWidget(WarehouseApp(model: w));
      await w.refreshHardware(findRuntime: () async => null);
      await t.pumpAndSettle();
      await _tap(t, _key('login-start-ai'));
      await _tap(t, _key('local-ai-close'));
      await _tap(t, _key('login-ai'));
      expect(_key('qwen-setup'), findsOneWidget);
      expect(_key('local-ai-cpu'), findsNothing);
      expect(find.textContaining('Gemma 4 E2B · Invoices'), findsOneWidget);
      expect(find.textContaining('Install and start'), findsNothing);
      await _tap(t, _key('qwen-setup'));
      expect(_key('local-ai-install'), findsNothing);
      expect(helper.actions, isNot(contains('install')));
      expect(w.productModel, 'gemma');
      expect(w.readerModel, 'gemma');
      expect(t.takeException(), isNull);
    },
    skip: !Platform.isWindows,
  );

  testWidgets('A CPU setup survives login without a second GPU download', (
    t,
  ) async {
    final helper = _Setup(_status());
    final engine = LocalRuntime(Directory('fixture'), cpu: true);
    final client = MockClient((r) async => fixture(r));
    addTearDown(client.close);
    addTearDown(() => LocalRuntime.active = null);
    final w = Workspace(
      StockBook.empty(),
      showLogin: true,
      aiSetup: helper,
      apiClient: client,
    );
    await t.pumpWidget(WarehouseApp(model: w));
    await w.refreshHardware(findRuntime: () async => engine);
    await t.pumpAndSettle();
    expect(
      find.textContaining('Qwen3-VL 4B · CPU · Installed'),
      findsOneWidget,
    );
    expect(find.textContaining('Install and start'), findsNothing);
    w.enableLocalAi(engine);
    await t.pumpAndSettle();
    await _tap(t, _key('login-start-ai'));
    expect(find.text('Check and enable'), findsOneWidget);
    await _tap(t, find.text('Close'));
    w.enter(account: user('test'));
    await t.pumpAndSettle();
    expect(w.readerModel, 'qwen');
    expect(w.productModel, 'cpu:qwen');
    expect(w.readerActive, isTrue);
    expect(w.productAI, isTrue);
    expect(helper.actions, ['probe']);
    w.signOut();
  });

  testWidgets('A stale probe cannot turn off a verified GPU', (t) async {
    final helper = _Setup(_status())..waiting = Completer<LocalAiStatus>();
    final w = Workspace(StockBook.empty(), aiSetup: helper);
    final pending = w.refreshHardware(findRuntime: () async => null);
    expect(w.checking, isTrue);
    w.enableDeviceAI(_status(installed: true, started: true));
    helper.waiting!.complete(_status(eligible: false));
    await pending;
    expect(w.checking, isFalse);
    expect(w.readerActive, isTrue);
    expect(w.deviceAI?.started, isTrue);
    expect(w.productAI, isTrue);
  });

  testWidgets(
    'Saving preferences needs no invoice or catalog edit and preserves other accounts',
    (t) async {
      final profiles = <String, String>{};
      final client = MockClient((r) async => fixture(r));
      addTearDown(client.close);
      String? device;
      Workspace app() => Workspace(
        StockBook.empty(),
        showLogin: true,
        apiClient: client,
        readProfile: (id) async => profiles[id],
        saveProfile: (id, data) async {
          profiles[id] = data;
        },
        save: (data) async {
          device = data;
        },
      );
      final first = app();
      first.enableDeviceAI(_status(installed: true, started: true));
      first.enter(account: user('first'));
      await t.pumpAndSettle();
      await first.pending;
      expect(jsonDecode(profiles.values.single)['ai'], isTrue);
      expect(jsonDecode(profiles.values.single)['productAI'], isTrue);
      expect(first.preLoginModel, isNull);
      first.disableDeviceAI();
      await first.pending;
      first.signOut();
      final restored = app()..restore(device!);
      restored.enter(account: user('first'));
      await t.pumpAndSettle();
      expect(restored.localAI, isFalse);
      expect(restored.productAI, isFalse);
      restored.signOut();
      restored.enter(account: user('other'));
      await t.pumpAndSettle();
      expect(restored.localAI, isTrue);
      expect(restored.productAI, isTrue);
      expect(restored.readerModel, 'qwen');
      restored.signOut();
    },
  );

  testWidgets('One tap setup failure is safe and can be retried', (t) async {
    final helper = _Setup(_status())..fail = 'download';
    final w = Workspace(StockBook.empty(), showLogin: true, aiSetup: helper);
    await t.pumpWidget(WarehouseApp(model: w));
    await w.refreshHardware(findRuntime: () async => null);
    await t.pumpAndSettle();
    await _tap(t, _key('login-start-ai'));
    expect(helper.actions, ['probe', 'install']);
    expect(w.productAI, isFalse);
    expect(w.readerActive, isFalse);
    expect(
      find.textContaining('Download or verification failed'),
      findsOneWidget,
    );
    helper.fail = null;
    await _tap(t, _key('local-ai-install'));
    expect(w.readerActive, isTrue);
    expect(w.productAI, isTrue);
    expect(helper.actions, ['probe', 'install', 'install', 'start']);
  });

  for (final turnOff in [false, true]) {
    testWidgets(
      'The pre-login setting survives a saved profile (off=$turnOff)',
      (t) async {
        final client = MockClient((req) async => fixture(req));
        addTearDown(client.close);
        final account = Workspace(
          StockBook.demo(),
          showLogin: true,
          apiClient: client,
          readProfile: (_) async => jsonEncode({
            'branch': Branch.oyudent.name,
            'ai': turnOff,
            'productAI': turnOff,
            'productModel': 'cpu:qwen4b',
            'reader': 'gemma',
          }),
        );
        final w = await _open(
          t,
          _Setup(_status(installed: true)),
          workspace: account,
        );
        await _tap(t, _key(turnOff ? 'local-ai-off' : 'local-ai-close'));
        w.enter(account: user('test-ai'));
        await t.pumpAndSettle();
        expect(w.onlineError, isEmpty);
        expect(w.preLoginModel, isNull);
        expect(w.readerActive, !turnOff);
        expect(w.productAI, !turnOff);
        if (!turnOff) {
          expect(w.productModel, 'qwen');
          expect(w.readerModel, 'qwen');
        }
        w.signOut();
        expect(w.session, isNull);
        expect(w.readerActive, !turnOff);
      },
    );
  }

  testWidgets('Closing an ongoing model test preserves the original settings', (
    t,
  ) async {
    final setup = _Setup(_status(installed: true))..loading = Completer<void>();
    final w = await _open(t, setup);
    expect(setup.actions, ['probe', 'start']);
    await _tap(t, _key('local-ai-close'), settle: false);
    setup.loading!.complete();
    await t.pumpAndSettle();
    expect(w.preLoginModel, isNull);
    expect(w.readerActive, isFalse);
    expect(w.productAI, isFalse);
  });

  testWidgets('A working model is tested before enabling both local tools', (
    t,
  ) async {
    final setup = _Setup(_status(installed: true, model: 'gemma'));
    final w = await _open(t, setup);
    expect(setup.actions, ['probe', 'start']);
    expect(find.text('NVIDIA GeForce RTX 3060'), findsOneWidget);
    expect(find.text('Gemma 4 E2B'), findsOneWidget);
    expect(_key('local-ai-install'), findsNothing);
    expect(w.session, isNull);
    expect(w.showLogin, isTrue);
    expect(w.readerActive, isTrue);
    expect(w.productAI, isTrue);
    expect(w.productModel, 'gemma');
    expect(w.readerModel, 'gemma');
    expect(w.preLoginModel, 'gemma');
    await _tap(t, _key('local-ai-off'));
    expect(w.readerActive, isFalse);
    expect(w.productAI, isFalse);
    expect(w.preLoginModel, '');
  });

  testWidgets(
    'Opening settings does not replace the existing translation model',
    (t) async {
      final setup = _Setup(_status(installed: true));
      final w = await _open(t, setup, alreadyOn: true);
      expect(setup.actions, ['probe']);
      await _tap(t, _key('local-ai-close'));
      expect(w.productModel, 'cpu:qwen4b');
      expect(w.readerActive, isFalse);
      expect(w.preLoginModel, isNull);
    },
  );

  testWidgets(
    'Mongolian settings explain the install before the single opt-in',
    (t) async {
      final setup = _Setup(_status());
      final w = await _open(t, setup, mn: true);
      expect(find.text('Санал болгох загвар'), findsOneWidget);
      expect(find.text('Qwen3-VL 4B'), findsOneWidget);
      expect(find.textContaining('GitHub'), findsOneWidget);
      expect(find.textContaining('Hugging Face'), findsOneWidget);
      expect(setup.actions, ['probe']);
      expect(w.localAI, isFalse);
      await _tap(t, _key('local-ai-install'));
      expect(setup.actions, ['probe', 'install', 'start']);
      expect(w.readerActive, isTrue);
      expect(w.readerModel, 'qwen');
      expect(w.productModel, 'qwen');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('A cancelled download shows progress and never starts AI', (
    t,
  ) async {
    final setup = _Setup(_status())..download = Completer<void>();
    final w = await _open(t, setup);
    await _tap(t, _key('local-ai-install'), settle: false);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('18 MiB'), findsOneWidget);
    await _tap(t, _key('local-ai-cancel'));
    expect(setup.actions, ['probe', 'install', 'cancel']);
    expect(w.readerActive, isFalse);
    expect(w.productAI, isFalse);
    expect(find.text('Installation cancelled.'), findsOneWidget);
  });

  testWidgets(
    'A failed model launch leaves preferences off until a successful retry',
    (t) async {
      final setup = _Setup(_status(installed: true))..fail = 'start';
      final w = await _open(t, setup);
      expect(w.localAI, isFalse);
      expect(w.productAI, isFalse);
      expect(find.textContaining('could not start'), findsOneWidget);
      setup.fail = null;
      await _tap(t, _key('local-ai-start'));
      expect(w.readerActive, isTrue);
    },
  );

  testWidgets(
    'An unsuitable GPU, disk shortage or missing driver never offers a download',
    (t) async {
      final setup = _Setup(_status(eligible: false));
      final w = await _open(t, setup);
      expect(find.textContaining('Windows OCR'), findsOneWidget);
      expect(_key('local-ai-install'), findsNothing);
      setup.info = _status(disk: 512);
      await _tap(t, _key('local-ai-recheck'));
      expect(find.textContaining('free disk space'), findsOneWidget);
      expect(_key('local-ai-install'), findsNothing);
      setup.info = _status(managed: true);
      await _tap(t, _key('local-ai-recheck'));
      expect(find.textContaining('NVIDIA driver'), findsOneWidget);
      expect(_key('local-ai-install'), findsNothing);
      setup.info = _status(installed: true, free: 100);
      await _tap(t, _key('local-ai-recheck'));
      expect(find.textContaining('5,200 MiB'), findsOneWidget);
      expect(_key('local-ai-start'), findsNothing);
      expect(setup.actions, everyElement('probe'));
      expect(w.productAI, isFalse);
    },
  );
}
