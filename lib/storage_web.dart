import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

// Store a complete snapshot in one IndexedDB transaction. Photos can rapidly
// exceed the much smaller localStorage quota used by the first demo.
const _legacy = 'oyudent.warehouse.sandbox.v1';
const _store = 'snapshots';
Future<web.IDBDatabase> _open() {
  final request = web.window.indexedDB.open('oyudent-warehouse-demo', 1);
  final ready = Completer<web.IDBDatabase>();
  request.onupgradeneeded = ((web.Event _) {
    (request.result as web.IDBDatabase).createObjectStore(_store);
  }).toJS;
  request.onsuccess = ((web.Event _) {
    final db = request.result as web.IDBDatabase;
    if (!ready.isCompleted) {
      ready.complete(db);
    } else {
      db.close();
    }
  }).toJS;
  void fail(web.Event _) {
    if (!ready.isCompleted) {
      ready.completeError(StateError('Local storage unavailable'));
    }
  }

  request.onerror = fail.toJS;
  request.onblocked = fail.toJS;
  return ready.future;
}

Future<String?> _access([String? value, String key = 'current']) async {
  final db = await _open();
  try {
    final done = Completer<String?>();
    final tx = db.transaction(
      _store.toJS,
      value == null ? 'readonly' : 'readwrite',
    );
    final data = tx.objectStore(_store);
    final request = value == null
        ? data.get(key.toJS)
        : data.put(value.toJS, key.toJS);
    tx.oncomplete = ((web.Event _) {
      done.complete(
        value == null ? (request.result as JSString?)?.toDart : null,
      );
    }).toJS;
    tx.onabort = ((web.Event _) {
      done.completeError(StateError('Snapshot aborted'));
    }).toJS;
    return await done.future;
  } finally {
    db.close();
  }
}

Future<String?> readSnapshot() async =>
    (await _access(null, 'v47')) ??
    (await _access()) ??
    web.window.localStorage.getItem(_legacy);
Future<void> writeSnapshot(String value) async {
  await _access(value, 'v47');
}

Future<String?> readAccountNotes(String id) async =>
    (await _access(null, 'v47:profile:$id')) ??
    (await _access(null, 'profile:$id'));
Future<void> writeAccountNotes(String id, String value) async {
  await _access(value, 'v47:profile:$id');
}
