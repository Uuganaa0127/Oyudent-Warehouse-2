import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute, listEquals;
import 'package:image/image.dart' as raster;

import 'pick_photos.dart';
import 'scan_camera.dart';
import 'scanner_stub.dart' if (dart.library.js_interop) 'scanner_web.dart';

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'storage_io.dart' if (dart.library.js_interop) 'storage_web.dart';
import 'stock.dart';
import 'stock_forecast.dart';
import 'barcode128.dart';
import 'label_export_io.dart'
    if (dart.library.js_interop) 'label_export_web.dart';
import 'catalog_options.dart';
import 'invoices.dart';
import 'money.dart' show vatPercent, withVat, withoutVat;
import 'receipt_revision.dart';
import 'receipt_links.dart';
import 'local_receipt_edit.dart';
import 'transfer_revision.dart';
import 'transfer_lot.dart';
import 'login_api.dart';

import 'package:crypto/crypto.dart' show sha256;

import 'warehouse_api.dart';
import 'warehouse_api_branches.dart' show directorySite;
import 'connected_warehouse.dart';
import 'warehouse_ai.dart';

import 'package:http/http.dart' as http;

import 'invoice_reader.dart';
import 'invoice_pricing.dart';
import 'local_ai_setup.dart';
import 'brand_reader.dart';
import 'brand_models.dart';
import 'product_export.dart';
import 'ai_setup.dart';
import 'local_runtime.dart';
import 'qwen_download.dart';
import 'learning.dart';
import 'supplier_review.dart';
import 'receipt_draft.dart';
import 'warehouse_updates.dart';
import 'warehouse_art.dart';
import 'chart.dart';

export 'money.dart' show vatPercent, withVat, withoutVat;

part 'design.dart';
part 'pagination.dart';
part 'date_input.dart';
part 'product_scan.dart';
part 'login_page.dart';
part 'update_dialog.dart';
part 'local_ai_dialog.dart';
part 'ai_approvals.dart';
part 'approved_import.dart';
part 'connected_actions.dart';
part 'connected_controls.dart';
part 'brand_filter.dart';
part 'shell.dart';
part 'overview.dart';
part 'overview_dashboard.dart';
part 'attention.dart';
part 'planning.dart';
part 'shelf_scan.dart';
part 'supplier_review_panel.dart';
part 'inventory.dart';
part 'server_activity.dart';
part 'operations.dart';
part 'catalog_form.dart';
part 'catalog_picker.dart';
part 'photos.dart';
part 'labels.dart';
part 'count_page.dart';
part 'count_session.dart';
part 'count_entry_dialog.dart';
part 'count_history.dart';
part 'count_correction.dart';
part 'count_lot_picker.dart';
part 'count_change.dart';
part 'count_shelf_sync.dart';
part 'count_receipt_sync.dart';
part 'count_receipts.dart';
part 'count_batches.dart';
part 'product_list.dart';
part 'product_editor.dart';
part 'locations.dart';
part 'invoice_pages.dart';
part 'invoice_editor.dart';
part 'transfer_tracking_panel.dart';
part 'dispatch_dialog.dart';
part 'transfer_receive_dialog.dart';
part 'receipt_form.dart';
part 'receipt_confirmation.dart';
part 'invoice_pricing_panel.dart';
part 'transfer_form.dart';
part 'invoice_review.dart';
part 'incoming.dart';
part 'shared_inbox.dart';
part 'brand_page.dart';
part 'product_queue.dart';
part 'brand_learning.dart';
part 'ai_setup_panel.dart';
part 'local_drafts.dart';
part 'references.dart';

const demoVersion = '0.5.4';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final model = Workspace(
    StockBook.demo(),
    save: writeSnapshot,
    readProfile: readAccountNotes,
    saveProfile: writeAccountNotes,
    showLogin: true,
    updates: WarehouseUpdates.supported ? WarehouseUpdates(demoVersion) : null,
  );
  try {
    final data = await readSnapshot();
    if (data != null) model.restore(data);
  } catch (_) {
    model.loadFailed = true;
  }
  runApp(WarehouseApp(model: model));
  unawaited(model.refreshHardware());
  unawaited(model.updates?.check());
}

/// A snapshot contains the two sample branches as a single local transaction.
class Workspace extends ChangeNotifier {
  Workspace(
    this.book, {
    this.save,
    this.readProfile,
    this.saveProfile,
    this.showLogin = false,
    this.updates,
    LocalAiSetup? aiSetup,
    http.Client? apiClient,
    this.pick = pickPhotos,
    this.hardware = noGpu,
  }) : aiSetup = aiSetup ?? LocalAiSetup(),
       _providedClient = apiClient {
    invoices = InvoiceBook.demo(book);
  }
  late InvoiceBook invoices;
  final WarehouseUpdates? updates;

  bool get _updateBlocked =>
      _disposed ||
      loadFailed ||
      saveFailed ||
      sending ||
      onlineBusy ||
      invoicesBusy ||
      _inboxBusy ||
      learning.busy ||
      _awaitingReceipts.isNotEmpty ||
      _checkingDispatches.isNotEmpty;

  Future<bool> prepareForUpdate() async {
    if (_updateBlocked) return false;
    final generation = _generation;
    final saved = flushDrafts();
    await saved;
    return generation == _generation &&
        !_updateBlocked &&
        identical(saved, pending) &&
        _draftTimer == null;
  }

  // Share keep-alive connections between catalog, inbox and invoice reads.
  // Injected clients belong to the caller. A login owns its own pool.
  final http.Client? _providedClient;
  http.Client? _sessionClient;
  http.Client? get apiClient => _providedClient ?? _sessionClient;
  DateTime? lastStockRefresh;
  LoginSession? session;
  bool showLogin, launchAI = false;
  bool get connected => session != null;
  WarehouseApi? api;
  ConnectedStock? remote;
  Map<Branch, String> branchIds = {};
  List<ConnectedBranch> branchChoices = [];
  String get branchId => branchIds[branch]!;
  bool get needsBranch =>
      connected && branchChoices.isNotEmpty && !branchIds.containsKey(branch);
  ConnectedBranch? get selectedBranch => branchChoices
      .where((b) => b.branch == branch && b.id == branchIds[branch])
      .firstOrNull;
  final _branchNotes = <String, dynamic>{};
  String? _noteScope;

  // A company may have several branches. Do not reuse another location's
  // incomplete receipts, counts or product requests on a switch.
  void _selectNotes(String? next) {
    if (next == _noteScope) return;
    if (_noteScope != null) {
      _branchNotes['site:$_noteScope'] = jsonDecode(
        jsonEncode(_workInProgress()),
      );
    }
    _noteScope = next;
    final values = next == null ? null : _branchNotes['site:$next'];
    _restoreWork(values ?? {});
  }

  void _useDirectory(List<ConnectedBranch> allowed) {
    final before = branchIds[branch];
    branchChoices = allowed;
    final chosen = <Branch, String>{};
    for (final company in Branch.values) {
      final ids = allowed
          .where((b) => b.branch == company)
          .map((b) => b.id)
          .toSet();
      final previous = branchIds[company];
      if (previous != null && ids.contains(previous)) {
        chosen[company] = previous;
      } else if (ids.length == 1) {
        chosen[company] = ids.single;
      }
    }
    final legacy = _branchNotes['legacy'];
    if (legacy is Map) {
      for (final b in chosen.entries) {
        final marker = 'migrated-${b.key.name}';
        if (legacy[marker] != true) {
          _branchNotes.putIfAbsent(
            'site:${b.value}',
            () => Map<String, dynamic>.from(legacy),
          );
          legacy[marker] = true;
        }
      }
      if (Branch.values.every((b) => legacy['migrated-${b.name}'] == true)) {
        _branchNotes.remove('legacy');
      }
    }
    branchIds = chosen;
    if (!allowed.any((b) => b.branch == branch)) {
      branch = allowed.first.branch;
    }
    if (before != chosen[branch] || remote?.branch != branch) _clearBranch();
    _selectNotes(chosen[branch]);
  }

  bool onlineBusy = false, invoicesBusy = false, sending = false;
  String onlineError = '', invoiceError = '';
  int _generation = 0, _invoiceRequest = 0;
  String? _offline;
  bool _offlineLoadFailed = false;
  final Future<String?> Function(String)? readProfile;
  final Future<void> Function(String, String)? saveProfile;
  String get _profileId =>
      sha256.convert(utf8.encode(session!.accountId)).toString();

  Future<LoginSession> authenticate(String username, String password) =>
      loginOyudent(username, password, client: apiClient);

  void enter({LoginSession? account, bool ai = false}) {
    if (connected) return;
    showLogin = false;
    launchAI = ai;
    if (account == null) {
      preLoginModel = null;
      notifyListeners();
      return;
    }
    unawaited(flushDrafts());
    _offline = jsonEncode(_snapshot());
    _offlineLoadFailed = loadFailed;
    loadFailed = false;
    learning.stop();
    session = account;
    if (_providedClient == null) _sessionClient = http.Client();
    api = WarehouseApi(account.token, client: apiClient);
    _clearBranch();
    _restoreNotes({});
    unawaited(refreshOnline(initial: true));
  }

  void _clearBranch() {
    _invoiceRequest++;
    lastStockRefresh = null;
    remote = null;
    book = StockBook.empty();
    invoices = InvoiceBook();
    locations = Locations();
    refs = References();
    invoiceError = '';
    invoicesBusy = false;
    inboxShared = false;
  }

  void chooseBranch(Branch next, {String? id}) {
    if (sending) return;
    if (connected) {
      final nextId = id ?? branchIds[next];
      if (!branchChoices.any((b) => b.branch == next && b.id == nextId)) return;
      if (branch == next && branchIds[next] == nextId) return;
      branch = next;
      branchIds = {...branchIds, branch: nextId!};
      _clearBranch();
      _selectNotes(nextId);
      unawaited(refreshOnline());
    } else {
      if (branch == next) return;
      branch = next;
    }
    commit();
  }

  Future<void> refreshOnline({
    bool initial = false,
    bool waitForInvoices = false,
  }) async {
    final service = api;
    if (service == null || !connected) return;
    final generation = ++_generation;
    onlineBusy = true;
    onlineError = '';
    notifyListeners();
    try {
      if (initial && readProfile != null) {
        try {
          await pending;
          if (generation != _generation) return;
          final notes = await readProfile!(_profileId);
          if (generation != _generation) return;
          if (notes != null) {
            final json = jsonDecode(notes) as Map<String, dynamic>;
            _restoreNotes(json);
            branch = Branch.values.byName(json['branch']);
          }
        } catch (_) {
          if (generation != _generation) return;
          _restoreNotes({});
          loadFailed = true;
        }
      }
      final saveAiChoice = initial && preLoginModel != null;
      if (initial) preLoginModel = null;
      final source = ConnectedWarehouse(service);
      final allowed = await source.branchChoices();
      if (generation != _generation) return;
      if (allowed.isEmpty) {
        throw const WarehouseApiException(
          'No Oyudent or Centech branch was returned for this account.',
          'Энэ бүртгэлд Оюудент эсвэл Сентехийн салбар олдсонгүй.',
        );
      }
      _useDirectory(allowed);
      if (saveAiChoice) _persist();
      if (needsBranch) return;
      notifyListeners();
      final loaded = await source.load(branch, branchId);
      if (generation != _generation) return;
      remote = loaded;
      book = loaded.book;
      lastStockRefresh = loaded.stockAvailable ? DateTime.now() : null;
      locations = loaded.locations;
      refs = loaded.refs;
      _restorePlans();
      // The directory was just verified for this generation and account.
      // An independent refresh still validates access with /branch/ref.
      final refreshed = _refreshInvoices(allowed);
      unawaited(syncInbox());
      if (waitForInvoices) await refreshed;
    } on InvoiceSignInExpired {
      if (generation == _generation) signOut();
    } catch (error) {
      if (generation == _generation) {
        onlineError = error is WarehouseApiException
            ? error.message(mn)
            : t(
                'Unable to load warehouse data. Check your connection and access.',
                'Агуулахын мэдээллийг татаж чадсангүй. Холболт болон эрхээ шалгана уу.',
              );
      }
    } finally {
      if (generation == _generation) {
        onlineBusy = false;
        notifyListeners();
      }
    }
  }

  Future<void> ensureVariants(Product product) async {
    final source = remote;
    if (source == null || !source.needsVariantsFor(product)) return;
    try {
      await source.loadVariantsFor(product);
      if (identical(remote, source)) notifyListeners();
    } on InvoiceSignInExpired {
      if (identical(remote, source)) signOut();
    } catch (_) {
      if (identical(remote, source)) rethrow;
    }
  }

  // POST confirmation and appearance in the admin list are separate events.
  // Keep acknowledgments in this account's session only. Never synthesize
  // stock, an editable receipt or a second POST to fill a delayed read.
  final _awaitingReceipts = <(String, String, String), _PostedReceipt>{};
  // Never offer a second dispatch while the first write is unverified.
  final _checkingDispatches = <(String, String)>{};
  List<String> get awaitingReceiptNumbers => [
    for (final key in _awaitingReceipts.keys)
      if (key.$1 == branchIds[branch]) key.$2,
  ];

  Future<void> refreshInvoices() => _refreshInvoices(null);

  Future<void> _refreshInvoices(List<ConnectedBranch>? directory) async {
    final user = session;
    if (user == null) return;
    final request = ++_invoiceRequest;
    invoicesBusy = true;
    invoiceError = '';
    notifyListeners();
    try {
      final result = InvoiceBook();
      await result.refresh(
        baseUrl: InvoiceBook.defaultBaseUrl,
        token: user.token,
        branchIds: Map.of(branchIds),
        verifiedDirectory: directory,
        catalogs: {branch: book},
        previousReceipts: invoices.incoming(branch),
        client: apiClient,
      );
      if (request != _invoiceRequest) return;
      invoices = result;
      final site = branchIds[branch];
      if (site == null) return;
      if (result.receiptsIncomplete(site)) {
        final code = result.receiptHttpError(site);
        final httpText = code == null ? '' : ' (HTTP $code)';
        invoiceError = t(
          'Receipt history is incomplete$httpText. Refresh before posting again.',
          'Орлогын түүх дутуу байна$httpText. Дахин бүртгэхээс өмнө шинэчилнэ үү.',
        );
      }
      if (_awaitingReceipts.isNotEmpty && !result.receiptsIncomplete(site)) {
        await _verifyPostedReceipts(
          site,
          request,
          directory == null ? null : remote,
        );
      }
    } on InvoiceSignInExpired {
      if (request == _invoiceRequest) signOut();
    } catch (_) {
      if (request == _invoiceRequest) {
        invoiceError = t(
          'Could not refresh invoices.',
          'Падаан татаж чадсангүй.',
        );
      }
    } finally {
      if (request == _invoiceRequest) {
        invoicesBusy = false;
        notifyListeners();
      }
    }
  }

  void signOut() {
    _closeTransport();
    lastStockRefresh = null;
    preLoginModel = null;
    _awaitingReceipts.clear();
    _checkingDispatches.clear();
    unawaited(flushDrafts());
    ++_generation;
    ++_invoiceRequest;
    final local = _offline;
    if (local != null) {
      learning.stop();
      _offline = null;
      loadFailed = _offlineLoadFailed;
      remote = null;
      api = null;
      branchIds = {};
      branchChoices = [];
      onlineBusy = invoicesBusy = false;
      onlineError = invoiceError = '';
      final language = mn;
      restore(local);
      mn = language;
    }
    session = null;
    launchAI = false;
    showLogin = true;
    invoices.clearRemote();
    notifyListeners();
  }

  void _closeTransport() {
    _sessionClient?.close();
    _sessionClient = null;
  }

  @override
  void dispose() {
    _disposed = true;
    updates?.dispose();
    _aiRevision++;
    _closeTransport();
    super.dispose();
  }

  void changedView() => notifyListeners();
  Locations locations = Locations();
  References refs = References();
  CountBatches counts = CountBatches();
  final Map<String, dynamic> drafts = {};
  final List<Map<String, dynamic>> arrivals = [], translations = [];
  final List<Map<String, dynamic>> languageTerms = [];
  final Map<String, dynamic> _plans = {};
  Iterable<Map<String, dynamic>> get incomingAll =>
      arrivals.where((a) => a['branch'] == branch.name);
  List<Map<String, dynamic>> get incomingPending =>
      incomingAll.where((a) => a['closed'] == null).toList();

  /// The server keeps this branch's incoming invoices and product requests.
  bool inboxShared = false;
  bool _inboxBusy = false, _inboxAgain = false;
  Set<String> get reservedShelves {
    final result = <String>{};
    void read(Map data) {
      if ((data['shelf'] ?? '').toString().trim().isNotEmpty) {
        result.add(data['shelf']);
      }
      for (final row in data['rows'] as List? ?? const []) {
        if (row is Map && (row['shelf'] ?? '').toString().trim().isNotEmpty) {
          result.add(row['shelf']);
        }
      }
    }

    for (final invoice in incomingPending) {
      read(invoice);
    }
    for (final e in drafts.entries) {
      final keys = e.key.split(':');
      if ({'receipt', 'incoming', 'count'}.contains(keys.first) &&
          keys.contains(branch.name) &&
          e.value is Map) {
        read(e.value);
      }
    }
    return result;
  }

  Timer? _draftTimer;
  void saveDraft(String key, Map<String, dynamic>? data) {
    if (data == null) {
      if (drafts.remove(key) == null) return;
    } else {
      drafts[key] = data;
    }
    if ((connected ? saveProfile == null : save == null) || loadFailed) return;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 200), flushDrafts);
  }

  Future<void> flushDrafts() {
    if (_draftTimer != null) {
      _draftTimer?.cancel();
      _draftTimer = null;
      _persist();
    }
    return pending;
  }

  Hardware hardware;
  final LocalAiSetup aiSetup;
  LocalAiStatus? deviceAI;
  int _aiRevision = 0;
  bool _disposed = false;
  String? _deviceAiDefault;
  MatchLearning learning = MatchLearning();
  bool checking = false;
  LocalRuntime? get engine => LocalRuntime.active;
  bool get readerAvailable => hardware.reader || engine != null;
  bool get readerActive => localAI && readerAvailable;
  bool get matchingActive => readerActive && learning.enabled;
  bool get trainingActive =>
      matchingActive && (hardware.trainer || engine != null);

  void enableLocalAi(LocalRuntime runtime) {
    _aiRevision++;
    checking = false;
    LocalRuntime.active = runtime;
    localAI = true;
    readerModel = 'qwen';
    productAI = true;
    productModel = runtime.model;
    if (!connected) {
      _deviceAiDefault = runtime.model;
      if (showLogin) preLoginModel = runtime.model;
    }
    commit();
  }

  // Never block sign-in on Python. A successful model test supersedes any
  // older hardware probe, including one still waiting for the GPU driver.
  Future<void> refreshHardware({
    Future<LocalRuntime?> Function() findRuntime = loadLocalAi,
  }) async {
    if (checking) return;
    final revision = ++_aiRevision;
    checking = true;
    notifyListeners();
    final installed = findRuntime();
    try {
      final info = await aiSetup.probe();
      if (revision != _aiRevision) return;
      _recordDevice(info);
      if (info.eligible && info.freeMiB >= 512) {
        unawaited(_probeTrainer(info.gpu));
      }
    } catch (_) {
      if (revision == _aiRevision) deviceAI = null;
    } finally {
      final runtime = await installed;
      if (revision == _aiRevision) {
        LocalRuntime.active = runtime;
        if (!readerAvailable) localAI = false;
        if (!readerActive) learning.stop();
        checking = false;
        notifyListeners();
      }
    }
  }

  Future<void> _probeTrainer(String gpu) async {
    final available = await checkTrainer();
    if (hardware.gpu != gpu || hardware.trainer == available || _disposed) {
      return;
    }
    hardware = (gpu: gpu, reader: hardware.reader, trainer: available);
    notifyListeners();
  }

  void _recordDevice(LocalAiStatus info) {
    deviceAI = info;
    hardware = (
      gpu: info.gpu,
      reader: info.ready,
      trainer: hardware.trainer && hardware.gpu == info.gpu,
    );
  }

  void updateDeviceAI(LocalAiStatus info) {
    _aiRevision++;
    checking = false;
    _recordDevice(info);
    notifyListeners();
  }

  void enableDeviceAI(LocalAiStatus info) {
    if (!info.started || !info.ready) throw const FormatException('start');
    LocalRuntime.active = null;
    _aiRevision++;
    checking = false;
    _recordDevice(info);
    readerModel = productModel = info.modelId;
    if (!connected) {
      _deviceAiDefault = info.modelId;
      if (showLogin) preLoginModel = info.modelId;
    }
    localAI = productAI = true;
    commit();
  }

  void disableDeviceAI() {
    localAI = productAI = false;
    if (!connected) {
      _deviceAiDefault = null;
      if (showLogin) preLoginModel = '';
    }
    learning.stop();
    commit();
  }

  void learnReviewed(List<ReceiptRow> rows, {String manufacturer = ''}) {
    if (!matchingActive ||
        !learning.collect(rows, book, manufacturer: manufacturer)) {
      return;
    }
    if (trainingActive) {
      unawaited(trainMatcher());
    } else {
      commit();
    }
  }

  Future<void> trainMatcher() async {
    if (!trainingActive || learning.examples.isEmpty) return;
    final learner = learning;
    final job = learner.train(preferGpu: hardware.trainer);
    commit();
    await job;
    if (learner == learning) commit();
  }

  // An explicit pre-login choice transfers once to the next account profile.
  String? preLoginModel;
  bool localAI = false;
  bool productAI = false;
  String productModel = 'auto';
  String readerModel = 'auto';
  final List<ProductRequest> requests = [];
  Iterable<ProductRequest> get requestsAll =>
      requests.where((r) => r.branch == branch);
  List<ProductRequest> get pendingProducts =>
      requestsAll.where((r) => r.closed == null).toList();
  List<CatalogOption> choices(String id) => refs.options(id, branch, book);
  List<String> get categories =>
      choices('category').map((v) => v.value).toList();
  List<String> get shelves => locations.shelves(branch, book);
  final Future<List<Uint8List>> Function() pick;
  StockBook book;
  final Future<void> Function(String)? save;
  Branch branch = Branch.oyudent;
  bool mn = false, dark = false, loadFailed = false, saveFailed = false;
  final syncChecks = <String>{};

  void recordCountCheck(String id, {required bool needed}) {
    if (needed ? syncChecks.add(id) : syncChecks.remove(id)) commit();
  }

  Future<void> pending = Future.value();
  List<Item> get items => book.items.where((i) => i.branch == branch).toList();
  List<Movement> get log =>
      book.movements.where((m) => m.branch == branch).toList();
  String t(String en, String mon) => mn ? mon : en;
  String get barcodeLotLabel => t('Lot number', 'Цувралын дугаар');
  String get branchName => branch == Branch.oyudent ? 'Oyudent' : 'Centech';
  String get destination => branch == Branch.oyudent ? 'Centech' : 'Oyudent';
  String action(ActionType type) => switch (type) {
    ActionType.receive => t('Receive stock', 'Орлого авах'),
    ActionType.issue => t('Issue stock', 'Зарлага гаргах'),
    ActionType.count => t('Stock count', 'Тооллого'),
    ActionType.transfer => t('Transfer', 'Шилжүүлэх'),
  };
  String status(ActionType type) => switch (type) {
    ActionType.receive => t('Received', 'Орлого'),
    ActionType.issue => t('Issued', 'Зарлага'),
    ActionType.count => t('Counted', 'Тооллого'),
    ActionType.transfer => t('Transfer', 'Шилжүүлэг'),
  };
  String category(String cat) => !mn
      ? cat
      : switch (cat) {
          'Consumables' => 'Хэрэглэгдэхүүн',
          'Instruments' => 'Багаж',
          'Ceramics' => 'Керамик',
          'Equipment' => 'Тоног төхөөрөмж',
          _ => cat,
        };
  void restore(String data) {
    final json = jsonDecode(data) as Map<String, dynamic>;
    _deviceAiDefault =
        const {'qwen', 'cpu:qwen', 'gemma'}.contains(json['deviceAI'])
        ? json['deviceAI'] as String
        : null;
    final restored = StockBook.fromJson(json['book']);
    final selected = Branch.values.byName(json['branch']);
    mn = json['mn'] as bool;
    branch = selected;
    book = restored;
    locations = json['locations'] == null
        ? Locations()
        : Locations.fromJson(json['locations']);
    invoices = json['invoices'] == null
        ? InvoiceBook.demo(book)
        : InvoiceBook.fromJson(json['invoices']);
    refs = References.fromJson(json['references'] ?? {});
    _restoreNotes(json);
    invoices.sync(book);
  }

  Map<String, dynamic> _workInProgress() => {
    if (syncChecks.isNotEmpty) 'syncChecks': syncChecks.toList(),
    'counts': counts.toJson(),
    'drafts': drafts,
    'arrivals': arrivals,
    'requests': [for (final r in requests) r.toJson()],
  };

  void _restoreWork(Map<String, dynamic> json) {
    syncChecks
      ..clear()
      ..addAll((json['syncChecks'] as List? ?? const []).whereType<String>());
    counts = CountBatches.fromJson(json['counts'] ?? {});
    drafts
      ..clear()
      ..addAll(Map<String, dynamic>.from(json['drafts'] ?? {}));
    arrivals
      ..clear()
      ..addAll(
        (json['arrivals'] as List? ?? const []).cast<Map<String, dynamic>>(),
      );
    requests
      ..clear()
      ..addAll(
        (json['requests'] as List? ?? const []).map(
          (v) => ProductRequest.fromJson(v as Map<String, dynamic>),
        ),
      );
  }

  void _restoreNotes(Map<String, dynamic> json) {
    dark = json['dark'] == true;
    _plans
      ..clear()
      ..addAll(Map<String, dynamic>.from(json['plans'] ?? {}));
    languageTerms
      ..clear()
      ..addAll(
        (json['languageTerms'] as List? ?? const [])
            .cast<Map<String, dynamic>>(),
      );
    translations
      ..clear()
      ..addAll(
        (json['translations'] as List? ?? const [])
            .cast<Map<String, dynamic>>(),
      );
    learning = MatchLearning.fromJson(json['learning'] ?? {});
    localAI = json['ai'] == true;
    readerModel = const {'qwen', 'gemma'}.contains(json['reader'])
        ? json['reader'] as String
        : 'auto';
    _branchNotes
      ..clear()
      ..addAll(Map<String, dynamic>.from(json['branchNotes'] ?? {}));
    _noteScope = null;
    if (connected && _offline != null) {
      branchIds = {
        for (final b in Branch.values)
          if (json['branchIds']?[b.name] is String)
            b: json['branchIds'][b.name] as String,
      };
      if (json['branchNotes'] == null && json.isNotEmpty) {
        // Older versions could only save one location for each company.
        _branchNotes['legacy'] = {
          for (final name in ['drafts', 'arrivals', 'counts', 'requests'])
            if (json.containsKey(name)) name: json[name],
        };
      }
      _restoreWork({});
    } else {
      _restoreWork(json);
    }
    productAI = json['productAI'] == true;
    productModel = json['productModel'] is String
        ? json['productModel']
        : 'auto';
    // Use a previously verified device default only for a new account.
    // Never replace an account's custom selection or explicit opt-out.
    final choice =
        preLoginModel ??
        (!json.containsKey('ai') && !json.containsKey('productAI')
            ? _deviceAiDefault
            : null);
    if (connected && choice != null) {
      localAI = productAI = choice.isNotEmpty;
      if (localAI) {
        readerModel = choice == 'cpu:qwen' ? 'qwen' : choice;
        productModel = choice;
      } else {
        learning.stop();
      }
    }
  }

  void commit() {
    if (!connected) invoices.sync(book);
    notifyListeners();
    _persist();
  }

  Map<String, dynamic> _snapshot() => {
    if (dark) 'dark': true,
    'branch': branch.name,
    if (!connected) ...{
      'mn': mn,
      if (_deviceAiDefault != null && localAI && productAI)
        'deviceAI': _deviceAiDefault,
      'book': book.toJson(),
      'locations': locations.toJson(),
      'references': refs.toJson(),
      'invoices': invoices.toJson(),
    },
    'plans': _plans,
    'languageTerms': languageTerms,
    'ai': localAI,
    'reader': readerModel,
    'learning': learning.toJson(),
    'productAI': productAI,
    'productModel': productModel,
    'translations': translations,
    if (connected) ...{
      'branchIds': {
        for (final item in branchIds.entries) item.key.name: item.value,
      },
      'branchNotes': {
        ..._branchNotes,
        if (_noteScope != null) 'site:$_noteScope': _workInProgress(),
      },
    } else
      ..._workInProgress(),
  };
  void _persist() {
    _draftTimer?.cancel();
    _draftTimer = null;
    final profile = connected ? _profileId : null;
    if ((profile == null ? save == null : saveProfile == null) || loadFailed) {
      return;
    }
    final snapshot = jsonEncode(_snapshot());
    pending = pending.then((_) async {
      try {
        if (profile == null) {
          await save!(snapshot);
        } else {
          await saveProfile!(profile, snapshot);
        }
        if (saveFailed) {
          saveFailed = false;
          notifyListeners();
        }
      } catch (_) {
        saveFailed = true;
        notifyListeners();
      }
    });
  }
}

class WarehouseApp extends StatelessWidget {
  const WarehouseApp({super.key, required this.model});
  static final _themes = <bool, ThemeData>{};
  final Workspace model;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      _night = model.dark;
      return MaterialApp(
        key: ValueKey((model.connected, model.showLogin)),
        title: 'Oyudent Warehouse · $demoVersion',
        debugShowCheckedModeBanner: false,
        theme: _themes.putIfAbsent(model.dark, appTheme),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('en'), Locale('mn')],
        locale: Locale(model.mn ? 'mn' : 'en'),
        home: model.showLogin ? _SignIn(model) : _Home(model),
      );
    },
  );
}
