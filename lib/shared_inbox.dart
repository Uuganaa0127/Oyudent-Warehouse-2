part of 'main.dart';

final _uuid = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');

String newRecordId() {
  final random = math.Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return [
    hex.substring(0, 8),
    hex.substring(8, 12),
    hex.substring(12, 16),
    hex.substring(16, 20),
    hex.substring(20),
  ].join('-');
}

/// Incoming invoices and product requests shared by a branch's devices.
///
/// The lists on this device stay the working copy, so nothing typed is lost
/// when the server is unreachable. Each entry remembers what the server has
/// not confirmed yet: no 'version' (new), 'changed' (edited) or 'closed'.
extension SharedInbox on Workspace {
  String _arrivalDraft(Map entry) => 'incoming:${branch.name}:${entry['id']}';

  void closeArrival(Map<String, dynamic>? entry, String status) {
    if (entry == null) return;
    if (connected && entry['version'] != null) {
      entry['closed'] = status;
    } else {
      arrivals.remove(entry);
    }
  }

  void closeRequest(ProductRequest request, String status) {
    if (connected && request.sent) {
      request.closed = status;
    } else {
      requests.removeWhere((r) => r.id == request.id && r.branch == branch);
    }
  }

  Future<void> syncInbox() async {
    final service = api, owner = session, site = branchIds[branch];
    if (service == null || site == null) return;
    if (_inboxBusy) {
      _inboxAgain = true;
      return;
    }
    bool current() =>
        session == owner && branchIds[branch] == site && _noteScope == site;
    _inboxBusy = true;
    _inboxAgain = false;
    try {
      final shared = await _syncArrivals(service, site, current);
      if (current() && shared) await _syncRequests(service, site, current);
      if (current()) {
        inboxShared = shared;
        commit();
      }
    } on InvoiceSignInExpired {
      if (session == owner) signOut();
    } on WarehouseApiException catch (_) {
      // Offline or refused. Keep this device's copy and retry on refresh.
    } finally {
      _inboxBusy = false;
      if (_inboxAgain && connected) unawaited(syncInbox());
    }
  }

  /// False when this server has no shared inbox, so entries stay local.
  Future<bool> _syncArrivals(
    WarehouseApi service,
    String site,
    bool Function() current,
  ) async {
    List<WarehouseApiRow>? items;
    try {
      items = await service.incoming(site);
    } on WarehouseApiException catch (e) {
      if (!const {403, 404, 405}.contains(e.statusCode)) rethrow;
    }
    if (items == null) return false;
    if (!current()) return true;
    var pushed = false;
    for (final entry in incomingAll.toList()) {
      final closed = entry['closed'] as String?;
      if (closed == null &&
          entry['version'] != null &&
          entry['changed'] != true) {
        continue;
      }
      if (!_uuid.hasMatch('${entry['id']}')) {
        final draft = drafts.remove(_arrivalDraft(entry));
        entry['id'] = newRecordId();
        if (draft != null) drafts[_arrivalDraft(entry)] = draft;
      }
      final payload = _payload(entry);
      pushed = true;
      try {
        if (closed != null) {
          await service.closeIncoming(site, entry['id'], closed);
          if (!current()) return true;
          arrivals.remove(entry);
        } else {
          final version = await service.saveIncoming(
            site,
            id: entry['id'],
            number: '${entry['number']}',
            supplier: '${entry['supplier'] ?? ''}',
            version: entry['version'] as int? ?? 0,
            payload: payload,
          );
          if (!current()) return true;
          entry['version'] = version;
          entry
            ..remove('changed')
            ..remove('issue');
        }
      } on WarehouseApiException catch (e) {
        if (!current()) return true;
        if (e.statusCode != 409) {
          entry['issue'] = 'unsent';
        } else if (closed != null) {
          arrivals.remove(entry); // another device already finished it
        } else if (entry['version'] == null) {
          entry['issue'] = 'duplicate';
        } else {
          // Show the newer invoice and keep this edit as its unfinished draft.
          drafts[_arrivalDraft(entry)] = payload;
          entry
            ..remove('changed')
            ..['issue'] = 'stale';
        }
      }
    }
    if (pushed) items = await service.incoming(site);
    if (!current()) return true;
    final received = {for (final item in items) item['id']: item};
    for (final entry in incomingAll.toList()) {
      if (entry['version'] != null &&
          entry['closed'] == null &&
          !received.containsKey(entry['id'])) {
        arrivals.remove(entry);
        drafts.remove(_arrivalDraft(entry));
      }
    }
    for (final item in items) {
      final payload = item['payload'];
      if (payload is! Map || payload['rows'] is! List) continue;
      final entry = incomingAll.where((e) => e['id'] == item['id']).firstOrNull;
      if (entry != null && entry['version'] == null) {
        // The first save reached the server but its reply did not.
        entry['version'] = item['version'];
        entry['changed'] = true;
        _inboxAgain = true;
        continue;
      }
      if (entry != null &&
          (entry['closed'] != null ||
              entry['changed'] == true ||
              entry['version'] == item['version'])) {
        continue;
      }
      final next = <String, dynamic>{
        ...payload.cast<String, dynamic>(),
        'id': item['id'],
        'branch': branch.name,
        'number': item['number'],
        'supplier': item['supplier'],
        'updated': item['updated_at'],
        'version': item['version'],
        'author': item['author'],
        if (entry?['issue'] != null) 'issue': entry!['issue'],
      };
      if (entry == null) {
        arrivals.add(next);
      } else {
        // An open form holds this map, so replace its contents in place.
        entry
          ..clear()
          ..addAll(next);
      }
    }
    arrivals.sort((a, b) => '${b['updated']}'.compareTo('${a['updated']}'));
    return true;
  }

  static const _syncFields = {
    'id',
    'branch',
    'updated',
    'version',
    'changed',
    'closed',
    'issue',
    'author',
  };
  Map<String, dynamic> _payload(Map<String, dynamic> entry) => {
    for (final e in entry.entries)
      if (!_syncFields.contains(e.key)) e.key: e.value,
  };

  Future<void> _syncRequests(
    WarehouseApi service,
    String site,
    bool Function() current,
  ) async {
    for (final request in requestsAll.toList()) {
      final closed = request.closed;
      if (request.sent && closed == null) continue;
      try {
        if (closed != null) {
          await service.resolveProductRequest(site, request.id, closed);
          if (!current()) return;
          requests.remove(request);
        } else {
          await service.saveProductRequest(
            site,
            id: request.id,
            name: request.name,
            note: request.note,
            photos: request.photos,
          );
          if (!current()) return;
          request.sent = true;
        }
      } on WarehouseApiException catch (e) {
        if (!current()) return;
        // Without permission a finished request still leaves this device.
        if (closed != null && const {403, 409}.contains(e.statusCode)) {
          requests.remove(request);
        }
      }
    }
    final List<WarehouseApiRow> items;
    try {
      items = await service.productRequests(site);
    } on WarehouseApiException catch (e) {
      if (const {403, 404, 405}.contains(e.statusCode)) return;
      rethrow;
    }
    if (!current()) return;
    final ids = {for (final item in items) item['id']};
    requests.removeWhere(
      (r) =>
          r.branch == branch &&
          r.sent &&
          r.closed == null &&
          !ids.contains(r.id),
    );
    for (final item in items) {
      if (requestsAll.any((r) => r.id == item['id'])) continue;
      final WarehouseApiRow full;
      try {
        full = await service.productRequest(site, item['id']);
      } on WarehouseApiException catch (e) {
        if (e.statusCode == 409) continue; // resolved a moment ago
        rethrow;
      }
      if (!current()) return;
      requests.add(
        ProductRequest(
          id: item['id'],
          name: '${full['name'] ?? ''}',
          note: '${full['note'] ?? ''}',
          branch: branch,
          photos: (full['photos'] as List? ?? const []).cast<String>(),
          time:
              DateTime.tryParse('${full['created_at']}')?.toLocal() ??
              DateTime.now(),
          sent: true,
        ),
      );
    }
    requests.sort((a, b) => b.time.compareTo(a.time));
  }
}
