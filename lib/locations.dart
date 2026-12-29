part of 'main.dart';

/// Shelf codes are unique inside a branch. Existing stock without an explicit
/// location stays in the main warehouse, including records from older versions.
class Locations {
  static const main = 'Main warehouse';
  final _addresses = {for (final b in Branch.values) b: <String, String>{}};
  final _owners = {for (final b in Branch.values) b: <String, String>{}};
  String address(Branch b, String name) => _addresses[b]![name] ?? '';
  final _sites = {
    for (final b in Branch.values) b: <String, List<String>>{main: []},
  };

  Locations();
  final _plans = {for (final b in Branch.values) b: <String, WarehousePlan>{}};

  WarehousePlan layout(Branch b, StockBook book, String site) {
    final names = shelves(b, book, warehouse: site);
    final saved = _plans[b]![site];
    if (saved == null) return WarehousePlan.arranged(names);
    return saved.copy()..sync(names);
  }

  void saveLayout(
    Branch b,
    StockBook book,
    String site,
    WarehousePlan plan, {
    Iterable<String> additions = const [],
    Iterable<String> removeRacks = const [],
    Iterable<String> reserved = const [],
  }) {
    if (!_sites[b]!.containsKey(site)) {
      throw ArgumentError('Unknown warehouse.');
    }
    final pending = additions.toList();
    final taken = shelves(b, book).map(_key).toSet();
    for (final code in pending) {
      if (code.trim().isEmpty || !taken.add(_key(code))) {
        throw ArgumentError('A unique shelf code is required.');
      }
    }
    // Never infer deletion from a missing position in a partial or older plan.
    // Check every level and every addition before changing any addresses.
    if (removeRacks.isNotEmpty) {
      final before = layout(b, book, site);
      final removed = <String>{};
      for (final rack in removeRacks) {
        if (!before.positions.containsKey(rack)) {
          throw ArgumentError('Unknown shelf in this warehouse.');
        }
        removed.addAll(before.levelCodes(rack));
      }
      if (plan.codes.any(removed.contains)) {
        throw ArgumentError('Remove all levels of a shelf together.');
      }
      if (_blockedShelf(b, book, removed, reserved) != null) {
        throw StateError('Shelf is in use.');
      }
      _sites[b]![site]!.removeWhere(removed.contains);
      for (final address in removed) {
        _owners[b]!.remove(_key(address));
      }
    }
    for (final code in pending) {
      _insert(b, site, code);
    }
    _plans[b]![site] = plan.copy()..sync(shelves(b, book, warehouse: site));
  }

  static String _key(String name) => name.trim().toUpperCase();
  static bool same(String a, String b) => _key(a) == _key(b);

  static String? _blockedShelf(
    Branch branch,
    StockBook book,
    Iterable<String> addresses,
    Iterable<String> reserved,
  ) {
    final used = {
      // Even zero-balance lots keep their address in the inventory register.
      for (final item in book.items)
        if (item.branch == branch) _key(item.shelf),
      ...reserved.map(_key),
    };
    return addresses.where((code) => used.contains(_key(code))).firstOrNull;
  }

  List<String> warehouses(Branch b) => _sites[b]!.keys.toList();

  String warehouseFor(Branch b, String shelf) =>
      _owners[b]![_key(shelf)] ?? main;

  String? _registeredShelf(Branch branch, String code) {
    final key = _key(code);
    final owner = _owners[branch]![key];
    if (owner == null) return null;
    return _sites[branch]![owner]!.where((s) => _key(s) == key).firstOrNull;
  }

  List<String> shelves(Branch branch, StockBook book, {String? warehouse}) {
    final unique = <String, String>{};
    for (final entry in _sites[branch]!.entries) {
      for (final shelf in entry.value) {
        unique[_key(shelf)] = shelf;
      }
    }
    for (final item in book.items) {
      if (item.branch == branch && item.shelf.trim().isNotEmpty) {
        unique.putIfAbsent(_key(item.shelf), () => item.shelf.trim());
      }
    }
    // Sort printed numbers numerically (shelf 2 before shelf 10). Build each
    // sort key once, including for large directories of older custom labels.
    final ordered = <(String, String)>[];
    for (final entry in unique.entries) {
      if (warehouse != null && warehouseFor(branch, entry.value) != warehouse) {
        continue;
      }
      final key = entry.key;
      final address = ShelfAddress.parse(key);
      ordered.add((
        address == null
            ? key
            : [
                address.prefix,
                for (final n in [address.section, address.shelf, address.level])
                  n.toString().padLeft(19, '0'),
              ].join('-'),
        entry.value,
      ));
    }
    ordered.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final entry in ordered) entry.$2];
  }

  void addWarehouse(Branch b, String name, {String address = ''}) {
    final value = name.trim();
    if (value.isEmpty ||
        same(value, 'Үндсэн агуулах') ||
        warehouses(b).any((s) => same(s, value))) {
      throw ArgumentError('A unique warehouse name is required.');
    }
    _sites[b]![value] = [];
    if (address.trim().isNotEmpty) _addresses[b]![value] = address.trim();
  }

  void addShelf(Branch b, StockBook book, String warehouse, String shelf) {
    // Registered shelves are already indexed by branch. A stock row may
    // also carry an older shelf that has not been registered yet.
    if (_owners[b]!.containsKey(_key(shelf)) ||
        book.items.any((item) => item.branch == b && same(item.shelf, shelf))) {
      throw ArgumentError('This shelf code is already in use.');
    }
    _insert(b, warehouse, shelf);
  }

  void _insert(Branch b, String warehouse, String shelf) {
    final target = _sites[b]![warehouse];
    if (target == null ||
        shelf.trim().isEmpty ||
        _owners[b]!.containsKey(_key(shelf))) {
      throw ArgumentError('Invalid warehouse or shelf.');
    }
    target.add(shelf.trim());
    _owners[b]![_key(shelf)] = warehouse;
  }

  Map<String, dynamic> toJson() => {
    'layouts': {
      for (final b in Branch.values)
        b.name: {for (final p in _plans[b]!.entries) p.key: p.value.toJson()},
    },
    'addresses': {
      for (final b in Branch.values) b.name: {..._addresses[b]!},
    },
    for (final b in Branch.values)
      b.name: {
        for (final e in _sites[b]!.entries) e.key: [...e.value],
      },
  };

  factory Locations.fromJson(Map<String, dynamic> json) {
    final out = Locations();
    for (final b in Branch.values) {
      final sites = json[b.name] as Map<String, dynamic>? ?? {};
      for (final site in sites.entries) {
        if (site.key != main) {
          out.addWarehouse(
            b,
            site.key,
            address: json['addresses']?[b.name]?[site.key] as String? ?? '',
          );
        }
        final plan = json['layouts']?[b.name]?[site.key];
        if (plan != null) {
          out._plans[b]![site.key] = WarehousePlan.fromJson(plan);
        }
        for (final code in (site.value as List).cast<String>()) {
          out._insert(b, site.key.trim(), code);
        }
      }
    }
    return out;
  }
}

extension _LocationsPage on _HomeState {
  Widget locationsPage() => _LocationExplorer(w, key: ValueKey(w.branch));
}

Set<String> _reservedShelves(Workspace w) => {
  ...w.reservedShelves,
  for (final line in w.counts.draft(w.branch)) line.shelf,
  for (final line
      in w.counts.pending(w.branch)?.entries ?? const <CountEntry>[])
    line.shelf,
};

String? _removalError(Workspace w, Iterable<String> addresses) {
  final code = Locations._blockedShelf(
    w.branch,
    w.book,
    addresses,
    _reservedShelves(w),
  );
  if (code == null) return null;
  if (w.items.any((i) => Locations.same(i.shelf, code))) {
    return w.t(
      'Inventory records still use $code. Move those lots before deleting the shelf.',
      '$code дээр барааны бүртгэл байна. Тавиурыг устгахаас өмнө барааг шилжүүлнэ үү.',
    );
  }
  return w.t(
    'An open stock count, incoming invoice or draft uses $code. Finish or update it first.',
    '$code нь дуусаагүй тооллого, ирэх нэхэмжлэх эсвэл ноорогт байна. Эхлээд тухайн бүртгэлийг дуусгах эсвэл засна уу.',
  );
}

Future<bool> _confirmShelfRemoval(
  BuildContext context,
  Workspace w,
  WarehousePlan plan,
  String rack, {
  bool inEditor = false,
}) async {
  final addresses = plan.levelCodes(rack);
  final error = _removalError(w, addresses);
  final name = plan.rackTitle(rack);
  final t = w.t;
  return await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          scrollable: true,
          title: Text(
            error != null
                ? t('Shelf in use', 'Тавиур ашиглагдаж байна')
                : t('Delete shelf $name?', '$name тавиурыг устгах уу?'),
          ),
          content: SizedBox(
            width: 360,
            child: Text(
              error ??
                  [
                    if (addresses.length > 1)
                      t('All levels will be removed.', 'Бүх давхрыг устгана.'),
                    if (addresses.length > 1) addresses.join(' · '),
                    if (inEditor)
                      t(
                        'The shelf will be deleted when you save the layout.',
                        'Зураглалыг хадгалахад тавиур устана.',
                      )
                    else
                      t(
                        'This cannot be undone.',
                        'Энэ үйлдлийг буцаах боломжгүй.',
                      ),
                  ].join('\n\n'),
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('cancel-delete-shelf'),
              onPressed: () => Navigator.pop(c, false),
              child: Text(
                error == null ? t('Cancel', 'Болих') : t('Close', 'Хаах'),
              ),
            ),
            if (error == null)
              FilledButton(
                key: const ValueKey('confirm-delete-shelf'),
                style: FilledButton.styleFrom(backgroundColor: red),
                onPressed: () => Navigator.pop(c, true),
                child: Text(t('Delete', 'Устгах')),
              ),
          ],
        ),
      ) ??
      false;
}

/// Numeric names create one address per level. A custom label stays a
/// single address regardless of its visual rack height.
class _ShelfDraft {
  _ShelfDraft(this.warehouse, this.first, this.levels);
  final String warehouse, first;
  final int? levels;

  void apply(WarehousePlan plan) => plan.addRack(first, numberedLevels: levels);
}

/// Keep printed numbers independent of the server's warehouse and location IDs.
/// A draft can already contain shelves that are not in the directory yet.
class _ShelfNumbers {
  _ShelfNumbers(this.prefix);
  final String prefix;
  final _bySite = <String, Set<int>>{};
  final _shelves = <int, Set<int>>{};

  int? sectionNumber(String value) {
    final raw = value.trim().toUpperCase();
    final digits = raw.startsWith('$prefix-') ? raw.substring(2) : raw;
    if (!RegExp(r'^\d{1,8}$').hasMatch(digits)) return null;
    final n = int.tryParse(digits) ?? 0;
    return n > 0 ? n : null;
  }

  void include(String site, String code) {
    final address = ShelfAddress.parse(code);
    if (address != null && address.prefix == prefix) {
      (_bySite[site] ??= {}).add(address.section);
      (_shelves[address.section] ??= {}).add(address.shelf);
    } else if (code.toUpperCase().startsWith('$prefix-')) {
      // A legacy C-1 label may suggest a section, but never occupies a shelf.
      final n = sectionNumber(code);
      if (n != null) _shelves.putIfAbsent(n, () => {});
    }
  }

  List<int> get choices => ({1, ..._shelves.keys}.toList()..sort());

  int suggestedSection(String site) => _bySite[site]?.reduce(math.min) ?? 1;

  int suggestedShelf(int section) {
    var number = 1;
    while (occupied(section, number)) {
      number++;
    }
    return number;
  }

  bool occupied(int section, int shelf) =>
      _shelves[section]?.contains(shelf) ?? false;
}

Widget _shelfPath(
  ShelfAddress address,
  String Function(String, String) t, {
  int? lastLevel,
}) {
  final branch = address.prefix == 'C' ? 'C · Centech' : 'O · Oyudent';
  final parts = [
    (t('Branch', 'Салбар'), branch),
    (t('Section', 'Хэсэг'), address.section.toString()),
    (t('Shelf', 'Тавиур'), address.shelf.toString()),
    (
      t('Level', 'Давхар'),
      lastLevel != null && lastLevel > 1
          ? '1–$lastLevel'
          : address.level.toString(),
    ),
  ];
  return Container(
    decoration: BoxDecoration(
      color: navy,
      borderRadius: BorderRadius.circular(12),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
    child: Row(
      children: [
        for (var i = 0; i < parts.length; i++) ...[
          if (i != 0)
            Container(height: 29, width: 1, color: const Color(0xff39516d)),
          Expanded(
            flex: [14, 12, 9, 9][i],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      parts[i].$1,
                      style: txt(12, FontWeight.w500, onNavyMuted),
                    ),
                  ),
                  gap(4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      parts[i].$2,
                      style: txt(15, FontWeight.w700, white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

Future<_ShelfDraft?> _newShelf(
  BuildContext context, {
  required Workspace w,
  required Branch branch,
  required String warehouse,
  required Set<String> reserved,
  required String Function(String, String) t,
  List<String>? warehouses,
  Iterable<String> planned = const [],
  bool full = false,
}) {
  final draft = warehouses == null;
  final prefix = branch == Branch.centech ? 'C' : 'O';
  final company = branch == Branch.centech ? 'Centech' : 'Oyudent';
  final numbers = _ShelfNumbers(prefix);
  for (final code in w.shelves) {
    final source = w.remote;
    final printed = source?.locationCode(source.locationId(code)) ?? '';
    numbers.include(
      w.locations.warehouseFor(branch, code),
      printed.isEmpty ? code : printed,
    );
  }
  for (final code in planned) {
    numbers.include(warehouse, code);
  }
  var destination = warehouse, levels = 3;
  String? error, sectionError;
  final shelfInput = TextEditingController();
  late String sectionNumber;
  final choices = numbers.choices;
  var sectionRevision = 0;
  bool autoShelf = true;

  void chooseSection(String input, {bool select = false}) {
    sectionNumber = input;
    error = sectionError = null;
    final n = numbers.sectionNumber(input);
    if (select) sectionRevision++;
    if (n != null && (autoShelf || select)) {
      shelfInput.text = numbers.suggestedShelf(n).toString();
      autoShelf = true;
    }
  }

  void setDestination(String site) {
    destination = site;
    chooseSection('$prefix-${numbers.suggestedSection(site)}', select: true);
  }

  setDestination(warehouse);

  (String, bool, ShelfAddress?, List<String>) currentAddress() {
    final raw = shelfInput.text.trim();
    final numeric = RegExp(r'^\d+$').hasMatch(raw);
    if (!numeric) return (raw, false, ShelfAddress.parse(raw), [raw]);
    final section = numbers.sectionNumber(sectionNumber) ?? 0;
    final rack = int.tryParse(raw) ?? 0;
    if (section < 1 || rack < 1) return (raw, true, null, const <String>[]);
    final first = ShelfAddress(prefix, section, rack, 1);
    return (
      raw,
      true,
      first,
      [for (var n = 1; n <= levels; n++) '${first.rack}-$n'],
    );
  }

  final route = DialogRoute<_ShelfDraft>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, refresh) {
        void submit() {
          // A scanner can submit before the preview renders the last edit.
          final (raw, numeric, address, codes) = currentAddress();
          if (RegExp(r'^[CO]-\d+$', caseSensitive: false).hasMatch(raw)) {
            refresh(() {
              if (numbers.sectionNumber(raw) == null) {
                error = t(
                  'Use $prefix for $company',
                  '$company салбарт $prefix үсэг ашиглана уу',
                );
              } else {
                chooseSection(raw.toUpperCase(), select: true);
              }
            });
            return;
          }
          if (numeric && numbers.sectionNumber(sectionNumber) == null) {
            refresh(
              () => sectionError = t(
                'Enter a section like 1 or $prefix-1',
                'Хэсгийг 1 эсвэл $prefix-1 гэж оруулна уу',
              ),
            );
            return;
          }
          if (raw.isEmpty || numeric && address == null) {
            refresh(
              () => error = t(
                'Enter a shelf number or code',
                'Тавиурын дугаар эсвэл код оруулна уу',
              ),
            );
            return;
          }
          if (address != null && address.prefix != prefix) {
            refresh(
              () => error = t(
                'Use $prefix for $company',
                '$company салбарт $prefix үсэг ашиглана уу',
              ),
            );
            return;
          }
          if (codes.any((s) => reserved.contains(Locations._key(s))) ||
              numeric && numbers.occupied(address!.section, address.shelf)) {
            refresh(
              () => error = t(
                'Shelf code already used in this branch',
                'Энэ салбарт ижил кодтой тавиур байна',
              ),
            );
            return;
          }
          Navigator.pop(
            c,
            _ShelfDraft(destination, codes.first, numeric ? levels : null),
          );
        }

        final (raw, numeric, address, codes) = currentAddress();
        return AlertDialog(
          scrollable: true,
          backgroundColor: lightSilver,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          title: Row(
            children: [
              Icon(Icons.shelves, color: indigo, size: 23),
              gap(10),
              Expanded(
                child: Text(
                  t('Add shelf', 'Тавиур нэмэх'),
                  style: txt(20, FontWeight.w700),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 448,
            child: Column(
              key: ValueKey(destination),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (warehouses != null) ...[
                  DropdownButtonFormField<String>(
                    initialValue: destination,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: t('Warehouse', 'Агуулах'),
                    ),
                    items: [
                      for (final site in warehouses)
                        DropdownMenuItem(
                          value: site,
                          child: label(
                            site == Locations.main
                                ? t('Main warehouse', 'Үндсэн агуулах')
                                : site,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) refresh(() => setDestination(v));
                    },
                  ),
                  gap(16),
                ],
                if (numeric ||
                    raw.isEmpty ||
                    RegExp(
                      r'^[CO]-\d+$',
                      caseSensitive: false,
                    ).hasMatch(raw)) ...[
                  KeyedSubtree(
                    key: ValueKey(('section', sectionRevision)),
                    child: TextFormField(
                      key: const ValueKey('warehouse-number'),
                      initialValue: sectionNumber,
                      maxLength: 10,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: t('Section', 'Хэсэг'),
                        hintText: '$prefix-1',
                        helperText: t(
                          'Reuse a section or enter a new number',
                          'Хэсгээ дахин сонгох эсвэл шинэ дугаар оруулах',
                        ),
                        helperMaxLines: 2,
                        suffixIcon: PopupMenuButton<int>(
                          key: const ValueKey('section-picker'),
                          tooltip: t('Choose section', 'Хэсэг сонгох'),
                          icon: const Icon(Icons.expand_more_rounded),
                          itemBuilder: (_) => [
                            for (final n in choices)
                              PopupMenuItem(
                                key: ValueKey('pick-section-$prefix-$n'),
                                value: n,
                                child: Text('$prefix-$n'),
                              ),
                          ],
                          onSelected: (n) => refresh(
                            () => chooseSection('$prefix-$n', select: true),
                          ),
                        ),
                        counterText: '',
                        errorText: sectionError,
                        errorMaxLines: 3,
                      ),
                      onChanged: (v) => refresh(() => chooseSection(v)),
                    ),
                  ),
                  gap(16),
                ],
                TextFormField(
                  key: ValueKey(draft ? 'draft-shelf-name' : 'location-name'),
                  autofocus: true,
                  controller: shelfInput,
                  maxLength: 24,
                  decoration: InputDecoration(
                    counterText: '',
                    labelText: t(
                      'Shelf number or custom code',
                      'Тавиурын дугаар эсвэл код',
                    ),
                    errorText: error,
                    errorMaxLines: 3,
                  ),
                  onChanged: (v) => refresh(() {
                    autoShelf = v.isEmpty;
                    error = sectionError = null;
                  }),
                  onFieldSubmitted: (_) => submit(),
                ),
                if (numeric) ...[
                  gap(16),
                  DropdownButtonFormField<int>(
                    key: const ValueKey('shelf-levels'),
                    initialValue: levels,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: t('Number of levels', 'Давхрын тоо'),
                    ),
                    items: [
                      for (var n = 1; n <= 8; n++)
                        DropdownMenuItem(value: n, child: Text('$n')),
                    ],
                    onChanged: (n) => refresh(() {
                      levels = n!;
                      error = null;
                    }),
                  ),
                ],
                if (address != null) ...[
                  gap(16),
                  _shelfPath(address, t, lastLevel: numeric ? levels : null),
                  gap(8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [for (final s in codes) badge(s, indigo)],
                  ),
                ] else if (!numeric && raw.isNotEmpty) ...[
                  gap(12),
                  Text(
                    t(
                      numbers.sectionNumber(raw) != null
                          ? 'Select $raw to suggest the next shelf number'
                          : 'Custom code for the whole shelf',
                      numbers.sectionNumber(raw) != null
                          ? '$raw хэсгийг сонгож дараагийн тавиурын дугаарыг авна уу'
                          : 'Тавиур бүхэлдээ нэг кодтой байна',
                    ),
                    style: txt(13, FontWeight.w400, muted),
                  ),
                ],
                if (full) ...[
                  gap(10),
                  Text(
                    t(
                      'The floor is full. A new row will be added.',
                      'Сул зайгүй тул нэг мөр нэмнэ.',
                    ),
                    style: txt(13, FontWeight.w400, muted),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(t('Cancel', 'Болих')),
            ),
            FilledButton(
              key: ValueKey(draft ? 'draft-shelf-apply' : 'location-save'),
              onPressed: submit,
              child: Text(
                !numeric && numbers.sectionNumber(raw) != null
                    ? t('Use section', 'Хэсэг сонгох')
                    : draft
                    ? t('Add', 'Нэмэх')
                    : t('Save', 'Хадгалах'),
              ),
            ),
          ],
        );
      },
    ),
  );
  unawaited(route.completed.then((_) => shelfInput.dispose()));
  return Navigator.of(context, rootNavigator: true).push(route);
}

enum _ShelfState {
  empty(Color(0xff576c87)),
  stocked(Color(0xff007969)),
  near(Color(0xffa2530b)),
  expired(Color(0xffbe2d4b));

  const _ShelfState(this.color);
  final Color color;
  String caption(String Function(String, String) t) => switch (this) {
    empty => t('Empty', 'Хоосон'),
    stocked => t('In stock', 'Үлдэгдэлтэй'),
    near => t('Expires ≤ 30 days', 'Хугацаа ≤ 30 хоног'),
    expired => t('Expired', 'Хугацаа хэтэрсэн'),
  };
}

class _RackScene extends StatefulWidget {
  const _RackScene({
    super.key,
    required this.plan,
    required this.quantity,
    required this.selected,
    required this.onSelect,
    this.states = const {},
    required this.t,
  });
  final WarehousePlan plan;
  final Map<String, _ShelfState> states;
  final Map<String, int> quantity;
  final String? selected;
  final ValueChanged<String> onSelect;
  final String Function(String, String) t;

  @override
  State<_RackScene> createState() => _RackSceneState();
}

class _RackSceneState extends State<_RackScene> {
  static const start = -.27;
  double yaw = start, zoom = 1;
  String? hover;
  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final focused = widget.plan.rackFor(hover) != null
        ? hover
        : widget.selected;
    Widget control(String tooltip, IconData icon, VoidCallback? tap) =>
        IconButton(
          tooltip: tooltip,
          icon: Icon(icon, size: 20),
          onPressed: tap,
          constraints: const BoxConstraints.tightFor(width: 38, height: 40),
          padding: EdgeInsets.zero,
        );
    return Column(
      children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: _night
                    ? const [Color(0xff1c304b), Color(0xff233b5b)]
                    : const [Color(0xfff5faff), Color(0xffe1eef9)],
              ),
            ),
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  TweenAnimationBuilder<double>(
                    key: ValueKey(widget.selected),
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 430),
                    curve: Curves.easeOutCubic,
                    builder: (_, progress, _) => TweenAnimationBuilder<Offset>(
                      tween: Tween(end: Offset(yaw, zoom)),
                      duration: const Duration(milliseconds: 165),
                      curve: Curves.easeOutCubic,
                      builder: (_, camera, _) {
                        final painter = _RackPainter(
                          widget.plan,
                          widget.quantity,
                          widget.states,
                          widget.selected,
                          hover,
                          camera.dx,
                          camera.dy,
                          progress,
                        );
                        return MouseRegion(
                          cursor: hover == null
                              ? SystemMouseCursors.grab
                              : SystemMouseCursors.click,
                          onHover: (event) {
                            final code = painter.hit(event.localPosition);
                            if (hover != code) setState(() => hover = code);
                          },
                          onExit: (_) {
                            if (mounted && hover != null) {
                              setState(() => hover = null);
                            }
                          },
                          child: GestureDetector(
                            key: const ValueKey('warehouse-scene'),
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragUpdate: (event) => setState(() {
                              hover = null;
                              yaw += event.delta.dx * .008;
                            }),
                            onTapUp: (event) {
                              final code = painter.hit(event.localPosition);
                              if (code != null) widget.onSelect(code);
                            },
                            child: CustomPaint(painter: painter),
                          ),
                        );
                      },
                    ),
                  ),
                  if (focused != null && widget.plan.rackFor(focused) != null)
                    Positioned(
                      top: 5,
                      left: 10,
                      right: 10,
                      child: IgnorePointer(
                        child: Center(
                          child: Container(
                            decoration: BoxDecoration(
                              color: navy,
                              borderRadius: radius(8),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 4,
                            ),
                            child: label(
                              '$focused   ·   ${nf.format(widget.quantity[Locations._key(focused)] ?? 0)} ${t("units", "ш")}',
                              size: 12,
                              color: white,
                              weight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        LayoutBuilder(
          builder: (_, c) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                control(
                  t('Rotate left', 'Зүүн эргүүлэх'),
                  Icons.rotate_left_rounded,
                  () => setState(() => yaw -= math.pi / 6),
                ),
                control(
                  t('Rotate right', 'Баруун эргүүлэх'),
                  Icons.rotate_right_rounded,
                  () => setState(() => yaw += math.pi / 6),
                ),
                if (c.maxWidth >= 440)
                  Expanded(
                    child: Center(
                      child: label(
                        t('Drag to rotate', 'Чирж эргүүлэх'),
                        size: 12,
                        color: muted,
                      ),
                    ),
                  ),
                control(
                  t('Zoom out', 'Жижигрүүлэх'),
                  Icons.remove_rounded,
                  zoom <= .75 ? null : () => setState(() => zoom -= .25),
                ),
                label(
                  '${(100 * zoom).round()}%',
                  size: 12,
                  weight: FontWeight.w700,
                ),
                control(
                  t('Zoom in', 'Томруулах'),
                  Icons.add_rounded,
                  zoom >= 2 ? null : () => setState(() => zoom += .25),
                ),
                control(
                  t('Reset view', 'Анхны харагдац'),
                  Icons.center_focus_strong_rounded,
                  () => setState(() {
                    yaw = start;
                    zoom = 1;
                  }),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Orthographic 3D projection. Camera-space depth also determines the drawing
/// order, so a tap on overlapping racks selects the rack closest to the viewer.
class _RackPainter extends CustomPainter {
  _RackPainter(
    this.plan,
    this.quantity,
    this.states,
    this.selected,
    this.hover,
    this.yaw,
    this.zoom,
    this.animation,
  );
  final Map<String, int> quantity;
  final WarehousePlan plan;
  final String? selected, hover;
  final Map<String, _ShelfState> states;
  _ShelfState state(String code) =>
      states[Locations._key(code)] ?? _ShelfState.empty;
  final double yaw, zoom, animation;
  final _hits = <(Path, String)>[];
  String? hit(Offset point) {
    for (final entry in _hits.reversed) {
      if (entry.$1.contains(point)) return entry.$2;
    }
    return null;
  }

  @override
  void paint(Canvas canvas, Size size) {
    _hits.clear();
    final codes = plan.positions.keys.toList();
    final n = codes.length;
    final cols = plan.columns, rows = plan.rows;
    final highest = codes.fold<int>(
      3,
      (n, code) => math.max(n, plan.hasColumns(code) ? 3 : plan.tiers(code)),
    );
    final sx = plan.bayWidth / 2, sy = plan.bayDepth / 2;
    final width = cols * sx + 18, depth = rows * sy + 10;
    final c = math.cos(yaw), s = math.sin(yaw);
    final scale =
        math.min(
          1.95,
          math.min(
            (size.width - 16) / (width * c.abs() + depth * s.abs()),
            (size.height - 26) /
                ((width * s.abs() + depth * c.abs()) * .66 +
                    90 +
                    (highest - 3) * 15),
          ),
        ) *
        zoom;
    double x(int i) => (plan.positions[codes[i]]!.$1 - (cols - 1) * .5) * sx;
    double y(int i) => (plan.positions[codes[i]]!.$2 - (rows - 1) * .5) * sy;
    double distance(int i) => x(i) * s + y(i) * c;
    final selectedRack = plan.rackFor(selected);
    final hoverRack = plan.rackFor(hover);
    final selectedIndex = codes.indexWhere((code) => code == selectedRack);
    var center =
        size.center(Offset.zero) +
        Offset(0, (20 + (highest - 3) * 7) * scale + 6);
    if (selectedIndex >= 0 && zoom > 1) {
      final factor = (zoom - 1) * scale;
      center -=
          Offset(
            x(selectedIndex) * c - y(selectedIndex) * s,
            distance(selectedIndex) * .66,
          ) *
          factor;
    }
    double rackX = 0, rackY = 0, rw = 1, rd = 1;
    Offset p(num a, num b, num z) {
      final vx = rackX + (a - rackX) * rw, vy = rackY + (b - rackY) * rd;
      return center +
          Offset(vx * c - vy * s, (vx * s + vy * c) * .66 - z * .752) * scale;
    }

    final brush = Paint();
    void polygon(List<Offset> points, int color) {
      brush.color = Color(color);
      canvas.drawPath(Path()..addPolygon(points, true), brush);
    }

    void flat(num a, num b, num z, num w, num d, int color) => polygon([
      p(a, b, z),
      p(a + w, b, z),
      p(a + w, b + d, z),
      p(a, b + d, z),
    ], color);
    void cube(
      num a,
      num b,
      num z,
      num w,
      num d,
      num h,
      int roof,
      int front,
      int side,
    ) {
      final fx = s > 0 ? a + w : a, fy = c > 0 ? b + d : b;
      polygon([
        p(a, fy, z),
        p(a + w, fy, z),
        p(a + w, fy, z + h),
        p(a, fy, z + h),
      ], front);
      polygon([
        p(fx, b, z),
        p(fx, b + d, z),
        p(fx, b + d, z + h),
        p(fx, b, z + h),
      ], side);
      flat(a, b, z + h, w, d, roof);
    }

    // Slab, floor tiles and marked aisles.
    flat(-width / 2 - 3, -depth / 2 - 3, -12, width + 6, depth + 6, 0x183d45ae);
    cube(
      -width / 2,
      -depth / 2,
      -7,
      width,
      depth,
      7,
      0xffd3e5f4,
      0xff99b9d7,
      0xff7298c3,
    );
    for (var i = 0; i <= cols; i++) {
      flat((i - cols * .5) * sx - 1, -depth / 2, 0, 2, depth, 0xaaffffff);
    }
    for (var j = 0; j <= rows; j++) {
      flat(-width / 2, (j - rows * .5) * sy - 1, 0, width, 2, 0xffffffff);
      for (var i = 0; i < cols * 4; i++) {
        flat(
          (i * .25 - cols * .5 + .04) * sx,
          (j - rows * .5) * sy + 2,
          0,
          sx * .14,
          2.4,
          0xffedb653,
        );
      }
    }
    final edges = plan.walls.toList()
      ..sort(
        (a, b) => (a.$1 * sx * s + a.$2 * sy * c).compareTo(
          b.$1 * sx * s + b.$2 * sy * c,
        ),
      );
    for (final (i, j, horizontal) in edges) {
      final left = (i - cols * .5) * sx - 3, top = (j - rows * .5) * sy - 3;
      cube(
        left,
        top,
        0,
        horizontal ? sx + 6 : 6,
        horizontal ? 6 : sy + 6,
        21,
        0xff7098cb,
        0xff43508e,
        0xff344074,
      );
      cube(
        left,
        top,
        21,
        horizontal ? sx + 6 : 6,
        horizontal ? 6 : sy + 6,
        2,
        0xffbcdcf9,
        0xff7da8da,
        0xff6088b0,
      );
    }
    final ordered = List<int>.generate(n, (i) => i)
      ..sort((a, b) => distance(a).compareTo(distance(b)));
    for (final index in ordered) {
      final code = codes[index];
      final active = selectedIndex == index;
      final lit = active || hoverRack == code;
      final focus = hoverRack == code
          ? hover
          : active
          ? selected
          : null;
      final a = x(index), b = y(index);
      rackX = a;
      rackY = b;
      rw = plan.rackWidth(code) / 176;
      rd = plan.rackDepth(code) / 64;
      final z = active
          ? 12 * animation
          : lit
          ? 5.0
          : 0.0;
      final h = (selected == null ? .38 + .62 * animation : 1.0);
      final addresses = plan.levelCodes(code);
      final horizontal = plan.hasColumns(code);
      final numbered = !horizontal && plan.hasVerticalLevels(code);
      if (lit) {
        flat(a - 54, b - 33, 0, 108, 66, 0xff315dc7);
        flat(a - 51, b - 30, 0, 102, 60, 0xffb4d8f7);
      }
      flat(a - 45, b - 15, 0, 92, 40, 0x4527348c);
      final levels = horizontal ? 3 : plan.tiers(code);
      final rackHeight = 3 + levels * 19;
      for (final dy in [-15.0, 12.0]) {
        for (final dx in [-43.0, 40.0]) {
          cube(
            a + dx,
            b + dy,
            z,
            3,
            3,
            rackHeight * h,
            0xffa0c7ef,
            0xff334078,
            0xff202d63,
          );
        }
      }
      for (int level = 0; level < levels; level++) {
        if (horizontal) {
          final span = 88 / addresses.length;
          final shelfZ = z + (2 + level * 19) * h;
          for (var j = 0; j < addresses.length; j++) {
            final i = s > 0 ? j : addresses.length - 1 - j;
            final address = addresses[i];
            final chosen = focus != null && Locations.same(focus, address);
            final status = states.isEmpty
                ? 0xff4c80c4
                : state(address).color.toARGB32();
            final left = a - 44 + i * span;
            cube(
              left,
              b - 16,
              shelfZ,
              span,
              32,
              3 * h,
              chosen ? 0xffffe296 : 0xffa7ceef,
              chosen ? 0xffffa228 : status,
              chosen ? 0xffca7408 : 0xff2c527d,
            );
            if ((quantity[Locations._key(address)] ?? 0) > level) {
              cube(
                left + span * .15,
                b - 11,
                shelfZ + 3 * h,
                span * .70,
                22,
                11 * h,
                chosen ? 0xffffefa8 : 0xffa2e2da,
                chosen ? 0xffffad32 : 0xff46a89f,
                chosen ? 0xffd46b13 : 0xff387d89,
              );
            }
            if (i > 0) {
              final bar = math.min(2.0, span * .10);
              cube(
                left - bar / 2,
                b - 15,
                shelfZ,
                bar,
                30,
                19 * h,
                0xffa0c7ef,
                0xff344688,
                0xff263864,
              );
            }
          }
          continue;
        }
        final address = plan.addressAt(code, level + 1);
        final stock = address == null
            ? 0
            : quantity[Locations._key(address)] ?? 0;
        final highlight =
            numbered &&
            address != null &&
            focus != null &&
            Locations.same(focus, address);
        final shelfZ = z + (2 + level * 19) * h;
        cube(
          a - 44,
          b - 16,
          shelfZ,
          88,
          32,
          3 * h,
          highlight
              ? 0xffffe296
              : lit
              ? 0xff78b2f3
              : 0xffa7ceef,
          highlight
              ? 0xffffa228
              : address != null && states.isNotEmpty
              ? state(address).color.toARGB32()
              : lit
              ? 0xff235cca
              : 0xff4c80c4,
          highlight ? 0xffca7408 : 0xff2c527d,
        );
        for (int k = 0; k < 3; k++) {
          final i = s > 0 ? k : 2 - k;
          if ((numbered ? i : level * 3 + i) >= stock) continue;
          final left = a - 39 + 27 * i;
          final tall = (11.0 + (index + i + level) % 5) * h;
          final blue = (index + i + level) % 5 == 0;
          cube(
            left,
            b - 12,
            shelfZ + 3 * h,
            23,
            24,
            tall,
            blue ? 0xffa2e2da : 0xffffe2b4,
            blue ? 0xff46a89f : 0xffeba461,
            blue ? 0xff387d89 : 0xffbb7453,
          );
          flat(left + 9, b - 12, shelfZ + 3 * h + tall, 4, 24, 0xc7fff5dd);
          final y0 = b + (c > 0 ? 12 : -12);
          polygon([
            p(left + 3, y0, shelfZ + 5 * h),
            p(left + 11, y0, shelfZ + 5 * h),
            p(left + 11, y0, shelfZ + 10 * h),
            p(left + 3, y0, shelfZ + 10 * h),
          ], 0xfff8f7fe);
        }
      }
      final faceY = b + (c > 0 ? 13 : -16);
      for (final dx in [-44.0, 41.0]) {
        cube(
          a + dx,
          faceY,
          z,
          3,
          3,
          (rackHeight - 1) * h,
          0xff93bdf0,
          0xff344688,
          0xff2b356a,
        );
        cube(
          a + dx - .5,
          faceY - .5,
          z,
          4,
          4,
          8 * h,
          0xffffcd63,
          0xfff3993c,
          0xffd38232,
        );
      }
      final anchor = p(a, b, z + (rackHeight + 1) * h);
      var category = _ShelfState.empty;
      for (final address in plan.levelCodes(code)) {
        final candidate = state(address);
        if (candidate.index > category.index) category = candidate;
      }
      final tagColor = states.isEmpty
          ? const Color(0xff405e83)
          : category.color;
      final text = TextPainter(
        text: TextSpan(
          text: focus ?? plan.rackTitle(code),
          style: txt((scale * 14).clamp(10.5, 14.0), FontWeight.w700, white),
        ),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: (scale * 74).clamp(38.0, 100.0));
      final tag = Rect.fromCenter(
        center: anchor - const Offset(0, 3),
        width: text.width + 12,
        height: text.height + 5,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          tag.shift(const Offset(0, 1.6)),
          const Radius.circular(5),
        ),
        brush..color = const Color(0x35273289),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(tag, const Radius.circular(5)),
        brush..color = lit ? const Color(0xff2459dc) : tagColor,
      );
      text.paint(canvas, tag.topLeft + const Offset(6, 2.5));
      text.dispose();
      final bounds = Rect.fromCenter(
        center: p(a, b, z + rackHeight * .47 * h),
        width: (88 * rw * c.abs() + 32 * rd * s.abs()) * scale,
        height:
            (rackHeight * .75 * h +
                (88 * rw * s.abs() + 32 * rd * c.abs()) * .66) *
            scale,
      );
      if (horizontal) {
        final front = b + (c > 0 ? 15 : -15);
        for (var i = 0; i < addresses.length; i++) {
          final left = a - 44 + 88 * i / addresses.length;
          final right = a - 44 + 88 * (i + 1) / addresses.length;
          final face = Path()
            ..addPolygon([
              p(left, front, z),
              p(right, front, z),
              p(right, front, z + rackHeight * h),
              p(left, front, z + rackHeight * h),
            ], true);
          if (focus != null && Locations.same(focus, addresses[i])) {
            canvas.drawPath(face, Paint()..color = const Color(0x45ffb020));
            canvas.drawPath(
              face,
              Paint()
                ..color = const Color(0xffffa228)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2,
            );
          }
          _hits.add((face, addresses[i]));
        }
      } else {
        final slices = numbered ? levels : 1;
        final slice = bounds.height / slices;
        for (int i = 0; i < slices; i++) {
          final address = plan.addressAt(code, i + 1);
          if (address == null) continue;
          _hits.add((
            Path()..addRect(
              Rect.fromLTWH(
                bounds.left,
                bounds.bottom - slice * (i + 1),
                bounds.width,
                slice,
              ),
            ),
            address,
          ));
        }
      }
      _hits.add((Path()..addRect(tag.inflate(2)), active ? selected! : code));
    }
  }

  @override
  bool shouldRepaint(_RackPainter oldDelegate) => true;
}

enum _DrawTool { move, wall, erase }

/// Editing happens in a draft. Only Save layout changes the branch snapshot.
class _PlanEditor extends StatefulWidget {
  const _PlanEditor({
    required this.w,
    required this.draftKey,
    required this.branch,
    required this.startWalls,
    required this.plan,
    required this.title,
    required this.reserved,
    required this.quantity,
    required this.initial,
    required this.t,
  });
  final WarehousePlan plan;
  final String title;
  final Workspace w;
  final String draftKey;
  final Branch branch;
  final bool startWalls;
  final Set<String> reserved;
  final Map<String, int> quantity;
  final String? initial;
  final String Function(String, String) t;
  @override
  State<_PlanEditor> createState() => _PlanEditorState();
}

class _PlanEditorState extends State<_PlanEditor> {
  late WarehousePlan plan = widget.plan.copy();
  late String? selected =
      widget.plan.rackFor(widget.initial) ??
      widget.plan.positions.keys.firstOrNull;
  late _DrawTool tool = widget.startWalls || widget.plan.positions.isEmpty
      ? _DrawTool.wall
      : _DrawTool.move;
  final history = <(WarehousePlan, String?, _DrawTool)>[];
  bool restored = false;
  String? error;
  String t(String en, String mn) => widget.t(en, mn);

  late final baseline = jsonEncode(widget.plan.toJson());
  List<String> get removed => widget.plan.positions.keys
      .where((rack) => !plan.positions.containsKey(rack))
      .toList();

  @override
  void initState() {
    super.initState();
    final data = widget.w.drafts[widget.draftKey];
    if (data == null) return;
    try {
      if (data['base'] != baseline) throw const FormatException();
      final draft = WarehousePlan.fromJson(data['layout']);
      final original = widget.plan.copy();
      // Only accept absent racks that were explicitly confirmed for deletion.
      for (final rack
          in (data['removed'] as List? ?? const []).cast<String>()) {
        if (!original.positions.containsKey(rack) ||
            original.levelCodes(rack).any(draft.codes.contains)) {
          throw const FormatException();
        }
        original.removeRack(rack);
      }
      final old = original.codes.toSet();
      final names = draft.codes.toList();
      final added = names.where((code) => !old.contains(code));
      if (draft.columns > math.max(60, widget.plan.columns) ||
          draft.rows > math.max(60, widget.plan.rows + names.length) ||
          !draft.bayWidth.isFinite ||
          !draft.bayDepth.isFinite ||
          draft.bayWidth < 20 ||
          draft.bayDepth < 20 ||
          draft.bayWidth > 100000 ||
          draft.bayDepth > 100000 ||
          draft.positions.values.toSet().length != draft.positions.length ||
          draft.positions.keys.any(
            (code) =>
                draft.rackWidth(code) < 10 ||
                draft.rackDepth(code) < 10 ||
                draft.rackWidth(code) > draft.bayWidth ||
                draft.rackDepth(code) > draft.bayDepth,
          ) ||
          !draft.positions.keys.toSet().containsAll(original.positions.keys) ||
          !names.toSet().containsAll(old) ||
          names.map(Locations._key).toSet().length != names.length ||
          added.any(
            (code) =>
                code.trim().isEmpty ||
                widget.reserved.contains(Locations._key(code)),
          )) {
        throw const FormatException();
      }
      selected =
          draft.rackFor(data['selected']) ?? draft.positions.keys.firstOrNull;
      plan = draft;
      if (selected == null) tool = _DrawTool.wall;
      restored = true;
    } catch (_) {
      widget.w.saveDraft(widget.draftKey, null);
      error = t(
        'The draft no longer matches this warehouse. Showing the saved layout.',
        'Ноорог агуулахтай тохирохгүй тул хадгалсан зураглалыг харуулж байна.',
      );
    }
  }

  void saveDraft() {
    final layout = plan.toJson();
    widget.w.saveDraft(
      widget.draftKey,
      jsonEncode(layout) == baseline
          ? null
          : {
              'base': baseline,
              'layout': layout,
              'selected': selected,
              if (removed.isNotEmpty) 'removed': removed,
            },
    );
  }

  Future<void> discard() async {
    if (!await _confirmDiscard(context, widget.w) || !mounted) return;
    widget.w.saveDraft(widget.draftKey, null);
    widget.w.flushDrafts();
    setState(() {
      restored = false;
      history.clear();
      plan = widget.plan.copy();
      selected =
          plan.rackFor(widget.initial) ?? plan.positions.keys.firstOrNull;
      error = null;
    });
  }

  void updatePlan(void Function(WarehousePlan) mutate, {String? selectRack}) {
    final copy = plan.copy();
    mutate(copy);
    setState(() {
      error = null;
      history.add((plan, selected, tool));
      if (history.length > 60) history.removeAt(0);
      plan = copy;
      if (selectRack != null) {
        selected = selectRack;
        tool = _DrawTool.move;
      } else if (!plan.positions.containsKey(selected)) {
        selected = plan.positions.keys.firstOrNull;
        if (selected == null && tool == _DrawTool.move) tool = _DrawTool.wall;
      }
      saveDraft();
    });
  }

  Future<void> addShelf() async {
    final shelf = await _newShelf(
      context,
      w: widget.w,
      branch: widget.branch,
      warehouse: widget.title,
      planned: plan.codes,
      reserved: {...widget.reserved, ...plan.codes.map(Locations._key)},
      t: t,
      full: plan.positions.length == plan.columns * plan.rows,
    );
    if (!mounted || shelf == null) return;
    updatePlan(shelf.apply, selectRack: shelf.first);
  }

  Future<void> deleteShelf(String rack) async {
    if (!await _confirmShelfRemoval(
          context,
          widget.w,
          plan,
          rack,
          inEditor: true,
        ) ||
        !mounted) {
      return;
    }
    updatePlan((p) => p.removeRack(rack));
  }

  void save() {
    if (widget.w.connected &&
        (removed.isNotEmpty ||
            widget.plan.codes.any((c) => !plan.codes.contains(c)))) {
      setState(
        () => error = widget.w.t(
          'Close the editor and use Delete shelf on the map.',
          'Засварыг хааж, зураглалын “Тавиур устгах” товчийг ашиглана уу.',
        ),
      );
      return;
    }
    if (removed.isNotEmpty) {
      final message = _removalError(
        widget.w,
        removed.expand(widget.plan.levelCodes),
      );
      if (message != null) {
        setState(() => error = message);
        return;
      }
    }
    Navigator.pop(context, plan);
  }

  void changeLevels(String code, int levels) {
    if (plan.numbered.contains(code) && levels > plan.tiers(code)) {
      final next = '${plan.rackTitle(code)}-$levels';
      if (widget.reserved.contains(next) ||
          plan.codes.map(Locations._key).contains(next)) {
        setState(
          () => error = t(
            'Shelf $next is already in use.',
            '$next тавиур бүртгэлтэй байна.',
          ),
        );
        return;
      }
    }
    updatePlan((p) => p.levels[code] = levels);
  }

  void resize(int width, int depth) {
    if (!plan.copy().resize(width, depth)) {
      setState(
        () => error = t(
          'Move shelves or erase walls along that edge before shrinking the floor.',
          'Жижигрүүлэхийн өмнө захын тавиурыг зөөх эсвэл ханыг арилгана уу.',
        ),
      );
      return;
    }
    updatePlan((p) => p.resize(width, depth));
  }

  void select(String value) => setState(() {
    if (value.isNotEmpty) selected = value;
    tool = _DrawTool.move;
    error = null;
  });
  void place(String code, FloorCell cell) {
    if (plan.positions[code] != cell) updatePlan((p) => p.move(code, cell));
    select(code);
  }

  void walls(Set<WallEdge> edges) {
    final remove = tool == _DrawTool.erase;
    if (!edges.any((e) => plan.walls.contains(e) == remove)) return;
    updatePlan((p) {
      if (remove) {
        p.walls.removeAll(edges);
      } else {
        p.walls.addAll(edges);
      }
    });
  }

  Widget stepper(
    String key,
    String text,
    int value,
    int upper,
    ValueChanged<int> change, {
    int minimum = 1,
  }) {
    Widget button(int delta) => IconButton(
      key: ValueKey('$key-${delta < 0 ? "less" : "more"}'),
      tooltip: delta < 0
          ? t('Decrease $text', '$text хасах')
          : t('Increase $text', '$text нэмэх'),
      icon: Icon(delta < 0 ? Icons.remove : Icons.add, size: 17),
      color: indigo,
      constraints: const BoxConstraints.tightFor(width: 34, height: 38),
      padding: EdgeInsets.zero,
      onPressed: (delta < 0 ? value <= minimum : value >= upper)
          ? null
          : () => change(value + delta),
    );
    return Container(
      decoration: BoxDecoration(
        color: paper,
        borderRadius: radius(10),
        border: Border.all(color: line),
      ),
      padding: const EdgeInsets.only(left: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          label(text, size: 12, color: muted),
          button(-1),
          SizedBox(
            width: 26,
            child: Center(
              child: Text(
                '$value',
                key: ValueKey('$key-value'),
                style: txt(15, FontWeight.w700),
              ),
            ),
          ),
          button(1),
        ],
      ),
    );
  }

  Future<void> dimensions() async {
    final code = selected;
    final values = [
      plan.widthCm,
      plan.depthCm,
      if (code != null) ...[plan.rackWidth(code), plan.rackDepth(code)],
    ];
    String? problem;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, refresh) {
          Widget fields(int i) => Row(
            children: [
              for (int index = i; index < i + 2; index++) ...[
                if (index != i) gap(10),
                Expanded(
                  child: TextFormField(
                    key: ValueKey('dimension-$index'),
                    initialValue: values[index].toString(),
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    onChanged: (s) => values[index] = int.tryParse(s) ?? 0,
                    decoration: InputDecoration(
                      labelText: index == i
                          ? t('Width', 'Өргөн')
                          : t('Depth', 'Гүн'),
                      suffixText: t('cm', 'см'),
                    ),
                  ),
                ),
              ],
            ],
          );
          return _Sheet(
            title: t('Dimensions', 'Хэмжээ'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                label(t('Warehouse', 'Агуулах'), weight: FontWeight.w700),
                gap(13),
                fields(0),
                if (code != null) ...[
                  gap(18),
                  label(
                    t('Shelf $code', 'Тавиур $code'),
                    weight: FontWeight.w700,
                  ),
                  gap(13),
                  fields(2),
                ],
                gap(14),
                Text(
                  t(
                    'The floor is divided into ${plan.columns} × ${plan.rows} bays. Each shelf must fit in one bay.',
                    'Шал нь ${plan.columns} × ${plan.rows} хэсэгтэй. Тавиур бүр нэг хэсэгт багтах ёстой.',
                  ),
                  style: txt(13, FontWeight.w400, muted),
                ),
                if (problem != null) ...[
                  gap(10),
                  Text(problem!, style: txt(13, FontWeight.w500, red)),
                ],
                gap(16),
                FilledButton(
                  key: const ValueKey('apply-dimensions'),
                  onPressed: () {
                    bool change(WarehousePlan p) => p.dimensions(
                      values[0],
                      values[1],
                      code,
                      code == null ? 0 : values[2],
                      code == null ? 0 : values[3],
                    );
                    if (!change(plan.copy())) {
                      refresh(
                        () => problem = t(
                          'Check the dimensions. Each shelf needs at least 10 cm per side and must fit the bay.',
                          'Хэмжээг шалгана уу. Тавиурын тал бүр 10 см-ээс багагүй, хэсэгтээ багтах ёстой.',
                        ),
                      );
                      return;
                    }
                    updatePlan(change);
                    Navigator.pop(c);
                  },
                  child: Text(t('Apply', 'Хэрэглэх')),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget toolButton(_DrawTool mode, IconData icon, String title) {
    final active = mode == tool;
    return TextButton.icon(
      key: ValueKey('tool-${mode.name}'),
      style: TextButton.styleFrom(
        backgroundColor: active ? soft : cardSurface,
        side: BorderSide(color: active ? indigo : line),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        foregroundColor: active ? indigo : muted,
      ),
      onPressed: () => setState(() {
        tool = mode;
        error = null;
      }),
      icon: Icon(icon, size: 17),
      label: Text(title),
    );
  }

  @override
  Widget build(BuildContext context) {
    final small = MediaQuery.sizeOf(context).width < 610;
    final pad = small ? 12.0 : 20.0;
    final code = selected;
    final shelves = plan.positions.keys.toList();
    final instructions = switch (tool) {
      _DrawTool.move => t(
        'Drag a shelf to move it. Drop it on another shelf to swap places.',
        'Тавиурыг чирж зөөнө. Өөр тавиур дээр тавивал байрыг нь солино.',
      ),
      _DrawTool.wall => t(
        'Drag along grid lines to draw a wall. Tap an edge for a single section.',
        'Торны шугам дагуу чирж хана зурна. Нэг хэсэг зурахын тулд ирмэг дээр товшино.',
      ),
      _DrawTool.erase => t(
        'Tap or drag over a wall to remove it.',
        'Арилгах ханан дээр товших эсвэл дагуулж чирнэ үү.',
      ),
    };
    return Dialog(
      insetPadding: EdgeInsets.all(small ? 7 : 23),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1130, maxHeight: 810),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 13, 10, 10),
              child: Row(
                children: [
                  tileIcon(Icons.grid_view_rounded, indigo),
                  gap(11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        label(
                          t('Edit layout', 'Зураглал засах'),
                          size: 19,
                          weight: FontWeight.w700,
                        ),
                        label(
                          widget.title == Locations.main
                              ? t('Main warehouse', 'Үндсэн агуулах')
                              : widget.title,
                          size: 13,
                          color: muted,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('plan-undo'),
                    onPressed: history.isEmpty
                        ? null
                        : () => setState(() {
                            final previous = history.removeLast();
                            plan = previous.$1;
                            selected = previous.$2;
                            tool = previous.$3;
                            error = null;
                            saveDraft();
                          }),
                    tooltip: t('Undo', 'Буцаах'),
                    icon: const Icon(Icons.undo_rounded, size: 21),
                  ),
                  IconButton(
                    key: const ValueKey('plan-close'),
                    onPressed: () => Navigator.pop(context),
                    tooltip: t('Close', 'Хаах'),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: line),
            if (restored)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: _RestoredNotice(widget.w, discard),
              ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(pad),
                child: LayoutBuilder(
                  builder: (c, b) {
                    final wide = b.maxWidth >= 760;
                    final height = wide
                        ? 372.0
                        : (b.maxWidth * .86).clamp(255.0, 360.0);
                    final board = Panel(
                      SizedBox(
                        height: height,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                13,
                                10,
                                12,
                                10,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: label(
                                      t('Floor plan', 'Дээрээс харах'),
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                  label(
                                    '${plan.columns} × ${plan.rows}',
                                    size: 13,
                                    color: muted,
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: ColoredBox(
                                color: paper,
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: _PlanBoard(
                                    plan: plan,
                                    selected: code,
                                    tool: tool,
                                    onSelect: select,
                                    onPlace: place,
                                    onWalls: walls,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      pad: 0,
                    );
                    final preview = Panel(
                      SizedBox(
                        height: height,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                13,
                                10,
                                12,
                                10,
                              ),
                              child: label(
                                t('3D preview', '3D харагдац'),
                                weight: FontWeight.w700,
                              ),
                            ),
                            Expanded(
                              child: _RackScene(
                                plan: plan.columnView(),
                                quantity: widget.quantity,
                                selected: code,
                                onSelect: (address) =>
                                    select(plan.rackFor(address)!),
                                t: widget.t,
                              ),
                            ),
                          ],
                        ),
                      ),
                      pad: 0,
                    );
                    final settings = Wrap(
                      spacing: 8,
                      runSpacing: 7,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        stepper(
                          'columns',
                          t('Columns', 'Багана'),
                          plan.columns,
                          60,
                          (n) => resize(n, plan.rows),
                        ),
                        stepper(
                          'rows',
                          t('Rows', 'Мөр'),
                          plan.rows,
                          60,
                          (n) => resize(plan.columns, n),
                        ),
                        if (code != null) ...[
                          SizedBox(
                            width: math.min(b.maxWidth, 175),
                            child: _CatalogPicker(
                              key: const ValueKey('plan-rack'),
                              id: 'plan-rack',
                              title: t('Shelf', 'Тавиур'),
                              hint: t('Choose', 'Сонгох'),
                              options: [
                                for (final shelf in shelves)
                                  CatalogOption(shelf),
                              ],
                              value: code,
                              mn: t('en', 'mn') == 'mn',
                              allowCustom: false,
                              onChoose: select,
                            ),
                          ),
                          stepper(
                            'layers',
                            plan.numbered.contains(code) &&
                                    ShelfAddress.parse(code) == null
                                ? t('Columns', 'Багана')
                                : t('Levels', 'Давхар'),
                            plan.tiers(code),
                            8,
                            (n) => changeLevels(code, n),
                            minimum: widget.plan.numbered.contains(code)
                                ? widget.plan.tiers(code)
                                : 1,
                          ),
                        ],
                      ],
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (wide) ...[settings, gap(14)],
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            FilledButton.tonalIcon(
                              key: const ValueKey('plan-add-shelf'),
                              onPressed: addShelf,
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: Text(t('Add shelf', 'Тавиур нэмэх')),
                            ),
                            if (code != null && !widget.w.connected)
                              TextButton.icon(
                                key: const ValueKey('plan-delete-shelf'),
                                onPressed: () => deleteShelf(code),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                ),
                                label: Text(t('Delete shelf', 'Тавиур устгах')),
                                style: TextButton.styleFrom(
                                  foregroundColor: red,
                                ),
                              ),
                            if (shelves.isNotEmpty)
                              toolButton(
                                _DrawTool.move,
                                Icons.open_with_rounded,
                                t('Move', 'Зөөх'),
                              ),
                            toolButton(
                              _DrawTool.wall,
                              Icons.border_outer_rounded,
                              t('Add wall', 'Хана нэмэх'),
                            ),
                            toolButton(
                              _DrawTool.erase,
                              Icons.cleaning_services_outlined,
                              t('Remove wall', 'Хана хасах'),
                            ),
                            TextButton.icon(
                              key: const ValueKey('clear-walls'),
                              onPressed: plan.walls.isEmpty
                                  ? null
                                  : () => updatePlan((p) => p.walls.clear()),
                              icon: const Icon(
                                Icons.layers_clear_outlined,
                                size: 17,
                              ),
                              label: Text(
                                t('Clear walls', 'Бүх ханыг арилгах'),
                              ),
                              style: TextButton.styleFrom(foregroundColor: red),
                            ),
                            TextButton.icon(
                              key: const ValueKey('dimensions'),
                              onPressed: dimensions,
                              icon: const Icon(
                                Icons.straighten_rounded,
                                size: 18,
                              ),
                              label: Text(t('Dimensions', 'Хэмжээ')),
                            ),
                          ],
                        ),
                        gap(8),
                        if (removed.isNotEmpty)
                          Text(
                            '${t('Shelves to delete', 'Устгах тавиур')} · ${removed.map(widget.plan.rackTitle).join(', ')}',
                            style: txt(13, FontWeight.w600, red),
                          ),
                        Text(
                          instructions,
                          style: txt(13, FontWeight.w400, muted),
                        ),
                        gap(4),
                        label(
                          [
                            '${t("Floor", "Шал")}  ${plan.widthCm} × ${plan.depthCm} ${t("cm", "см")}',
                            if (code != null)
                              '$code   ${plan.rackWidth(code)} × ${plan.rackDepth(code)} ${t("cm", "см")}',
                          ].join('     ·     '),
                          color: indigo,
                          size: 12,
                          lines: 2,
                        ),
                        gap(10),
                        if (wide)
                          Row(
                            children: [
                              Expanded(child: board),
                              gap(15),
                              Expanded(child: preview),
                            ],
                          )
                        else ...[
                          board,
                          gap(14),
                          settings,
                          gap(14),
                          preview,
                        ],
                      ],
                    );
                  },
                ),
              ),
            ),
            if (error != null)
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, 8),
                child: Text(error!, style: txt(13, FontWeight.w600, amber)),
              ),
            Divider(height: 1, color: line),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: pad, vertical: 12),
              child: Row(
                children: [
                  if (!small)
                    Expanded(
                      child: label(
                        t(
                          '${shelves.length} shelves  ·  ${plan.walls.length} wall sections',
                          '${shelves.length} тавиур  ·  ${plan.walls.length} ханын хэсэг',
                        ),
                        color: muted,
                        size: 13,
                      ),
                    )
                  else
                    const Spacer(),
                  TextButton(
                    key: const ValueKey('plan-cancel'),
                    onPressed: () {
                      widget.w.saveDraft(widget.draftKey, null);
                      Navigator.pop(context);
                    },
                    child: Text(t('Cancel', 'Болих')),
                  ),
                  gap(8),
                  Flexible(
                    flex: small ? 3 : 0,
                    child: FilledButton(
                      key: const ValueKey('save-layout'),
                      onPressed: save,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(t('Save layout', 'Хадгалах')),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pointer positions are measured in floor cells, independent of screen size.
class _PlanBoard extends StatefulWidget {
  const _PlanBoard({
    required this.plan,
    required this.selected,
    required this.tool,
    required this.onSelect,
    required this.onPlace,
    required this.onWalls,
  });
  final WarehousePlan plan;
  final String? selected;
  final _DrawTool tool;
  final ValueChanged<String> onSelect;
  final void Function(String, FloorCell) onPlace;
  final ValueChanged<Set<WallEdge>> onWalls;
  @override
  State<_PlanBoard> createState() => _PlanBoardState();
}

class _PlanBoardState extends State<_PlanBoard> {
  WarehousePlan get plan => widget.plan;
  Offset? origin, point;
  String? moving;
  FloorCell floor(Offset p) => (
    p.dx.floor().clamp(0, plan.columns - 1),
    p.dy.floor().clamp(0, plan.rows - 1),
  );
  Set<WallEdge> edges(Offset start, Offset end) {
    final vertical = (start.dx - end.dx).abs() < (start.dy - end.dy).abs();
    final x = start.dx.round().clamp(0, plan.columns),
        y = start.dy.round().clamp(0, plan.rows);
    final x2 = end.dx.round().clamp(0, plan.columns),
        y2 = end.dy.round().clamp(0, plan.rows);
    if (vertical && y != y2) {
      return {
        for (int k = math.min(y, y2); k < math.max(y, y2); k++) (x, k, false),
      };
    }
    if (!vertical && x != x2) {
      return {
        for (int k = math.min(x, x2); k < math.max(x, x2); k++) (k, y, true),
      };
    }
    final cell = floor(start);
    return {
      (start.dx - x).abs() < (start.dy - y).abs()
          ? (x, cell.$2, false)
          : (cell.$1, y, true),
    };
  }

  void reset() => setState(() {
    origin = null;
    point = null;
    moving = null;
  });

  @override
  Widget build(BuildContext context) {
    final move = widget.tool == _DrawTool.move;
    return Center(
      child: AspectRatio(
        aspectRatio: plan.widthCm / plan.depthCm,
        child: LayoutBuilder(
          builder: (c, b) {
            Offset toFloor(Offset offset) => Offset(
              offset.dx * plan.columns / b.maxWidth,
              offset.dy * plan.rows / b.maxHeight,
            );
            return MouseRegion(
              cursor: move
                  ? SystemMouseCursors.grab
                  : SystemMouseCursors.precise,
              child: GestureDetector(
                key: const ValueKey('floor-plan'),
                behavior: HitTestBehavior.opaque,
                onPanDown: (e) {
                  origin = toFloor(e.localPosition);
                  moving = move ? plan.at(floor(origin!)) : null;
                },
                onPanStart: (e) =>
                    setState(() => point = toFloor(e.localPosition)),
                onPanUpdate: (e) =>
                    setState(() => point = toFloor(e.localPosition)),
                onPanEnd: (_) {
                  if (point != null && origin != null) {
                    if (move) {
                      if (moving != null) {
                        widget.onPlace(moving!, floor(point!));
                      }
                    } else {
                      widget.onWalls(edges(origin!, point!));
                    }
                  }
                  reset();
                },
                onPanCancel: reset,
                onTapUp: (e) {
                  final pos = toFloor(e.localPosition);
                  final cell = floor(pos);
                  final hit = plan.at(cell);
                  if (!move) {
                    widget.onWalls(edges(pos, pos));
                  } else if (hit != null) {
                    widget.onSelect(hit);
                  } else if (widget.selected != null) {
                    widget.onPlace(widget.selected!, cell);
                  }
                  reset();
                },
                child: CustomPaint(
                  painter: _PlanPainter(
                    plan,
                    widget.selected,
                    moving == null || point == null ? null : floor(point!),
                    move || origin == null || point == null
                        ? {}
                        : edges(origin!, point!),
                    widget.tool == _DrawTool.erase,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PlanPainter extends CustomPainter {
  _PlanPainter(this.plan, this.selected, this.target, this.preview, this.erase);
  final WarehousePlan plan;
  final String? selected;
  final FloorCell? target;
  final Set<WallEdge> preview;
  final bool erase;
  @override
  void paint(Canvas canvas, Size size) {
    final dx = size.width / plan.columns, dy = size.height / plan.rows;
    final step = math.min(dx, dy);
    final brush = Paint();
    Offset pos(int x, int y) => Offset(x * dx, y * dy);
    Rect cell(FloorCell p) => Rect.fromLTWH(p.$1 * dx, p.$2 * dy, dx, dy);
    canvas.drawRect(Offset.zero & size, brush..color = cardSurface);
    brush
      ..color = const Color(0xffd9e0f0)
      ..strokeWidth = 1;
    for (int i = 0; i <= plan.columns; i++) {
      canvas.drawLine(pos(i, 0), pos(i, plan.rows), brush);
    }
    for (int j = 0; j <= plan.rows; j++) {
      canvas.drawLine(pos(0, j), pos(plan.columns, j), brush);
    }
    for (final e in plan.positions.entries) {
      final bounds = cell(e.value);
      final box = Rect.fromCenter(
        center: bounds.center,
        width: math.max(step * .55, dx * plan.rackWidth(e.key) / plan.bayWidth),
        height: math.max(
          step * .55,
          dy * plan.rackDepth(e.key) / plan.bayDepth,
        ),
      );
      final active = selected == e.key;
      final round = RRect.fromRectAndRadius(
        box,
        Radius.circular(math.min(9, step * .1)),
      );
      canvas.drawRRect(round, brush..color = active ? indigo : soft);
      canvas.drawRRect(
        round,
        Paint()
          ..color = active ? const Color(0xff255ac3) : const Color(0xffa7c6e8)
          ..style = PaintingStyle.stroke,
      );
      final tiers = plan.tiers(e.key);
      if (step >= 29) {
        final text = TextPainter(
          text: TextSpan(
            text: plan.rackTitle(e.key),
            style: txt(
              (step * .2).clamp(9.0, 14.0),
              FontWeight.w700,
              active ? white : ink,
            ),
          ),
          textDirection: ui.TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: box.width - 4);
        text.paint(
          canvas,
          box.center - Offset(text.width * .5, text.height * .5 + step * .045),
        );
        text.dispose();
      }
      if (step > 30) {
        final increment = box.width * .65 / tiers;
        for (int i = 0; i < tiers; i++) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(
                box.left + box.width * .175 + increment * i,
                box.bottom - box.height * .22,
                math.max(1.0, increment - 1.5),
                math.min(4, step * .05),
              ),
              const Radius.circular(1),
            ),
            brush
              ..color = active
                  ? const Color(0xffecd795)
                  : const Color(0xff91b9e6),
          );
        }
      }
    }
    if (target != null) {
      canvas.drawRect(
        cell(target!).deflate(2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = teal,
      );
    }
    brush
      ..strokeWidth = (step * .08).clamp(3.0, 7.0)
      ..strokeCap = StrokeCap.round;
    void stroke(WallEdge e, Color color) {
      canvas.drawLine(
        pos(e.$1, e.$2),
        pos(e.$1 + (e.$3 ? 1 : 0), e.$2 + (e.$3 ? 0 : 1)),
        brush..color = color,
      );
    }

    for (final edge in plan.walls) {
      stroke(edge, const Color(0xff34436e));
    }
    for (final edge in preview) {
      stroke(edge, erase ? red : teal);
    }
  }

  @override
  bool shouldRepaint(_PlanPainter old) => true;
}

class _LocationExplorer extends StatefulWidget {
  const _LocationExplorer(this.workspace, {super.key});
  final Workspace workspace;

  @override
  State<_LocationExplorer> createState() => _LocationExplorerState();
}

class _LocationExplorerState extends State<_LocationExplorer> {
  Workspace get w => widget.workspace;
  Locations get sites => w.locations;
  String t(String en, String mn) => w.t(en, mn);
  String siteLabel(String name) =>
      name == Locations.main ? t('Main warehouse', 'Үндсэн агуулах') : name;
  String warehouse = Locations.main;
  String? selected, focusedItem;

  bool shelfOnly = false;
  final query = TextEditingController();
  final rows = ScrollController();
  final mapKey = GlobalKey();

  @override
  void dispose() {
    query.dispose();
    rows.dispose();
    super.dispose();
  }

  List<String> get shelves =>
      sites.shelves(w.branch, w.book, warehouse: warehouse);

  bool get shelvesReady {
    final source = w.remote;
    return !w.connected ||
        (source != null &&
            source.branchId == w.branchIds[w.branch] &&
            !w.onlineBusy &&
            w.onlineError.isEmpty &&
            source.shelvesAvailable);
  }

  void showCodeGuide() {
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        backgroundColor: lightSilver,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text(t('How to read shelf codes', 'Тавиурын кодыг унших')),
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final address in const [
                ShelfAddress('C', 1, 1, 1),
                ShelfAddress('O', 2, 3, 4),
              ]) ...[
                Text(address.code, style: txt(17, FontWeight.w700, indigo)),
                gap(8),
                _shelfPath(address, t),
                gap(16),
              ],
              Text(
                t(
                  'C-1 is Centech section 1. Select it again for each shelf in that section. The warehouse is selected separately. Levels start at 1 at the bottom. Older labels still work.',
                  'C-1 бол Сэнтехийн 1-р хэсэг. Энэ хэсэгт тавиур нэмэх бүрдээ C-1-ийг дахин сонгож болно. Агуулахыг тусад нь сонгоно. Давхрыг доороос 1 гэж тоолно. Хуучин код хэвээр ашиглагдана.',
                ),
                style: txt(14, FontWeight.w500, muted),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(c),
            child: Text(t('Close', 'Хаах')),
          ),
        ],
      ),
    );
  }

  Widget storageStatus(ConnectedStock? source, int? version) {
    if (!w.connected) {
      return badge(t('Demo · This device', 'Туршилт · Энэ төхөөрөмж'), muted);
    }
    if (w.onlineBusy) {
      return badge(t('Loading shelves…', 'Тавиур ачаалж байна…'), muted);
    }
    if (source == null || !shelvesReady) {
      return badge(
        t('Shelf data unavailable', 'Тавиурын мэдээлэл авах боломжгүй'),
        amber,
      );
    }
    if (source.warehouseId(warehouse).isEmpty) {
      return badge(
        t('Add a warehouse first', 'Эхлээд агуулах нэмнэ үү'),
        muted,
      );
    }
    final shared = version != null;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        Tooltip(
          message: t(
            'Shelf codes were loaded from the selected branch.',
            'Сонгосон салбараас тавиурын кодуудыг татсан.',
          ),
          child: badge(
            t('Shelf codes · Server', 'Тавиурын код · Сервер'),
            teal,
          ),
        ),
        Tooltip(
          message: shared
              ? t(
                  'Save layout sends rack positions and walls to the server.',
                  'Зураглалыг хадгалахад тавиурын байрлал, ханыг сервер рүү илгээнэ.',
                )
              : t(
                  'This warehouse saves map edits on this device only.',
                  'Энэ агуулахын зураглалын өөрчлөлт зөвхөн энэ төхөөрөмжид хадгалагдана.',
                ),
          child: shared
              ? badge(t('3D map · Server', '3D зураглал · Сервер'), teal)
              : badge(
                  t('3D map · This device', '3D зураглал · Энэ төхөөрөмж'),
                  indigo,
                ),
        ),
      ],
    );
  }

  List<Item> results() {
    final words = _searchWords(query.text);
    return w.items
        .where(
          (i) =>
              (!shelfOnly ||
                  selected == null ||
                  Locations.same(i.shelf, selected!)) &&
              (words.isEmpty || _matchesWords(i, words)),
        )
        .toList()
      ..sort((a, b) {
        final cmp = a.name.compareTo(b.name);
        return cmp != 0 ? cmp : a.shelf.compareTo(b.shelf);
      });
  }

  void resetFilter() {
    if (rows.hasClients) rows.jumpTo(0);
    query.clear();
    selected = null;
    focusedItem = null;
    shelfOnly = false;
  }

  void locate(Item item) {
    warehouse = sites.warehouseFor(w.branch, item.shelf);
    selected = item.shelf;
    focusedItem = item.id;
  }

  void search() => setState(() {
    if (rows.hasClients) rows.jumpTo(0);
    selected = null;
    focusedItem = null;
    shelfOnly = false;
    if (query.text.trim().isNotEmpty) {
      // A legacy code can also be the prefix of a longer printed address.
      final exact = sites._registeredShelf(w.branch, query.text);
      if (exact != null) {
        warehouse = sites.warehouseFor(w.branch, exact);
        selected = exact;
        shelfOnly = true;
      } else {
        final found = results();
        if (found.isNotEmpty) {
          locate(
            found.firstWhere(
              (i) => Locations.same(i.shelf, query.text),
              orElse: () => found.first,
            ),
          );
        }
      }
    }
  });

  void chooseShelf(String code) => setState(() {
    final clear = shelfOnly && selected == code;
    resetFilter();
    if (code.isEmpty || clear) return;
    selected = code;
    shelfOnly = true;
  });

  Future<bool> _syncPlan(String site, WarehousePlan plan, int? version) async {
    final source = w.remote!;
    final id = source.warehouseId(site);
    if (version == null) {
      w._plans[w._planId(site)] = plan.toJson();
      w._restorePlans();
      return true;
    }
    final ids = {for (final code in plan.codes) code: source.locationId(code)};
    if (id.isEmpty ||
        ids.values.contains('') ||
        ids.keys.any((code) => source.warehouseIdForShelf(code) != id)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'The shelf list changed. Refresh this warehouse before saving the map.',
                'Тавиурын жагсаалт өөрчлөгдсөн байна. Агуулахаа шинэчлээд зураглалаа хадгална уу.',
              ),
            ),
          ),
        );
      }
      return false;
    }
    return _saveToServer(
      context,
      w,
      (api, branch) => api.saveLayout(branch, id, version, {
        ...plan.toJson(),
        'shelf_ids': ids,
      }),
    );
  }

  Future<bool> _publishShelves(String site, Iterable<String> names) async {
    final list = names.toList();
    if (list.isEmpty) return true;
    final id = w.remote!.warehouseId(site);
    if (id.isEmpty) return false;
    var saved = 0;
    final ok = await _saveToServer(context, w, (api, branch) async {
      for (final name in list) {
        await api.saveLocation(branch, {
          'kind': 'save',
          'warehouse_id': id,
          'code': name,
        });
        saved++;
      }
    });
    if (!ok && mounted && saved > 0) {
      await w.refreshOnline();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'Only some shelf levels were saved. Review the refreshed map.',
                'Зарим давхар хадгалагдлаа. Зураглалаа шалгана уу.',
              ),
            ),
          ),
        );
      }
    }
    return ok;
  }

  Future<void> addShelf() async {
    if (w.connected && sites.warehouses(w.branch).isEmpty) {
      return addWarehouse();
    }
    final branch = w.branch;
    final shelf = await _newShelf(
      context,
      w: w,
      branch: branch,
      warehouse: warehouse,
      warehouses: sites.warehouses(w.branch),
      reserved: w.shelves.map(Locations._key).toSet(),
      t: t,
    );
    if (!mounted || shelf == null || branch != w.branch || !shelvesReady) {
      return;
    }
    if (w.connected) {
      final map = sites.layout(w.branch, w.book, shelf.warehouse);
      final version =
          w.remote!.layoutVersions[w.remote!.warehouseId(shelf.warehouse)];
      shelf.apply(map);
      if (!await _publishShelves(
            shelf.warehouse,
            map.levelCodes(shelf.first),
          ) ||
          !mounted) {
        return;
      }
      if (!await _syncPlan(shelf.warehouse, map, version) || !mounted) return;
    } else if (shelf.levels == null) {
      sites.addShelf(w.branch, w.book, shelf.warehouse, shelf.first);
    } else {
      final plan = sites.layout(w.branch, w.book, shelf.warehouse);
      shelf.apply(plan);
      sites.saveLayout(
        w.branch,
        w.book,
        shelf.warehouse,
        plan,
        additions: plan.levelCodes(shelf.first),
      );
    }
    setState(() {
      resetFilter();
      warehouse = shelf.warehouse;
      selected = shelf.first;
      shelfOnly = true;
    });
    w.commit();
  }

  Future<void> addWarehouse() async {
    final title = t('Add warehouse', 'Агуулах нэмэх');
    String name = '';
    String address = '';
    String? error;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, refresh) {
          Future<void> save() async {
            final value = name.trim();
            try {
              if (w.connected) {
                if (value.isEmpty ||
                    sites
                        .warehouses(w.branch)
                        .any((s) => Locations.same(s, value))) {
                  throw ArgumentError();
                }
                final done = await _saveToServer(c, w, (api, branch) async {
                  await api.saveWarehouse(
                    branch,
                    name: value,
                    address: address,
                  );
                });
                if (!mounted || !c.mounted || !done) return;
              } else {
                sites.addWarehouse(w.branch, value, address: address);
              }
            } on ArgumentError {
              refresh(
                () => error = value.isEmpty
                    ? t('Required', 'Заавал оруулна уу')
                    : t('Warehouse already exists', 'Ийм агуулах байна'),
              );
              return;
            }
            setState(() {
              resetFilter();
              warehouse = value;
            });
            w.commit();
            Navigator.pop(c);
          }

          return AlertDialog(
            scrollable: true,
            title: Text(title, style: txt(20, FontWeight.w700)),
            content: SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('location-name'),
                    autofocus: true,
                    maxLength: 60,
                    decoration: InputDecoration(
                      errorText: error,
                      errorMaxLines: 3,
                      labelText: t('Warehouse name', 'Агуулахын нэр'),
                      hintText: t('Annex', 'Нэмэлт агуулах'),
                    ),
                    onChanged: (v) => name = v,
                    onSubmitted: (_) => save(),
                  ),
                  TextField(
                    key: const ValueKey('location-address'),
                    maxLength: 150,
                    decoration: InputDecoration(
                      labelText: t('Address (optional)', 'Хаяг (заавал биш)'),
                    ),
                    onChanged: (value) => address = value,
                    onSubmitted: (_) => save(),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text(t('Cancel', 'Болих')),
              ),
              FilledButton(
                key: const ValueKey('location-save'),
                onPressed: save,
                child: Text(t('Save', 'Хадгалах')),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final compact = box.maxWidth < 810;
      final narrow = box.maxWidth < 590;
      final choices = sites.warehouses(w.branch);
      if (!choices.contains(warehouse)) {
        warehouse = choices.firstOrNull ?? Locations.main;
        selected = null;
        shelfOnly = false;
      }
      final all = shelves;
      final canEditMap = shelvesReady && choices.isNotEmpty;
      final plan = sites.layout(w.branch, w.book, warehouse);
      final filtered = results();
      final quantity = <String, int>{};
      final states = <String, _ShelfState>{
        for (final code in all) Locations._key(code): _ShelfState.empty,
      };
      final today = DateUtils.dateOnly(DateTime.now());
      for (final item in w.items) {
        final key = Locations._key(item.shelf);
        if (item.qty > 0 && states.containsKey(key)) {
          final next = (item.expiry?.isBefore(today) ?? false)
              ? _ShelfState.expired
              : item.expiring(today)
              ? _ShelfState.near
              : _ShelfState.stocked;
          if (next.index > states[key]!.index) states[key] = next;
        }
        quantity.update(
          Locations._key(item.shelf),
          (v) => v + item.qty,
          ifAbsent: () => item.qty,
        );
      }
      final heading = label(
        t('Warehouse map', 'Агуулахын зураглал'),
        size: narrow ? 23 : 26,
        weight: FontWeight.w700,
      );
      final actions = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: primary(
              t('Add warehouse', 'Агуулах нэмэх'),
              Icons.add_business_outlined,
              addWarehouse,
              secondary: true,
            ),
          ),
          gap(8),
          Flexible(
            child: primary(
              t('Add shelf', 'Тавиур нэмэх'),
              Icons.add_rounded,
              shelvesReady ? addShelf : null,
            ),
          ),
        ],
      );
      final selector = DropdownButtonFormField<String>(
        key: ValueKey(('warehouse', warehouse)),
        initialValue: warehouse,
        isExpanded: true,
        decoration: InputDecoration(
          prefixIcon: Icon(Icons.warehouse_outlined, size: 20, color: indigo),
          labelText: t('Warehouse', 'Агуулах'),
        ),
        items: [
          for (final site in sites.warehouses(w.branch))
            DropdownMenuItem(
              value: site,
              child: label(siteLabel(site), weight: FontWeight.w700),
            ),
        ],
        onChanged: (v) => setState(() {
          resetFilter();
          warehouse = v!;
        }),
      );
      final finder = TextField(
        key: const ValueKey('location-search'),
        controller: query,
        onChanged: (_) => search(),
        style: txt(14),
        decoration: InputDecoration(
          hintText: t(
            'Find product, REF, lot or shelf',
            'Бараа, REF, цуврал, тавиур хайх',
          ),
          prefixIcon: ProductScanButton(
            w: w,
            key: const ValueKey('location-scan'),
            onCode: (code) {
              query.text = code;
              search();
            },
          ),
          suffixIcon: query.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    query.clear();
                    search();
                  },
                ),
        ),
      );
      final draftKey = 'layout:${w.branch.name}:$warehouse';
      final source = w.remote;
      final version = source?.layoutVersions[source.warehouseId(warehouse)];
      Future<void> savePlan(WarehousePlan saved) async {
        final previous = plan.codes.toSet();
        if (w.connected) {
          if (previous.any((c) => !saved.codes.contains(c))) return;
          final site = warehouse;
          final added = saved.codes.where((c) => !previous.contains(c));
          if (!await _publishShelves(site, added) || !mounted) return;
          if (!await _syncPlan(site, saved, version) || !mounted) return;
          w.saveDraft(draftKey, null);
          w.commit();
          return;
        }
        final removed = plan.positions.keys.where(
          (rack) => !saved.positions.containsKey(rack),
        );
        sites.saveLayout(
          w.branch,
          w.book,
          warehouse,
          saved,
          additions: saved.codes.where((name) => !previous.contains(name)),
          removeRacks: removed,
          reserved: _reservedShelves(w),
        );
        if (selected != null && saved.rackFor(selected) == null) {
          setState(resetFilter);
        }
        w.saveDraft(draftKey, null);
        w.commit();
      }

      Future<void> editPlan({bool walls = false}) async {
        final saved = await showDialog<WarehousePlan>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _PlanEditor(
            w: w,
            draftKey: draftKey,
            branch: w.branch,
            startWalls: walls,
            plan: plan,
            title: warehouse,
            reserved: w.shelves.map(Locations._key).toSet(),
            quantity: quantity,
            initial: selected,
            t: t,
          ),
        );
        if (!mounted || saved == null) {
          await w.flushDrafts();
          return;
        }
        await savePlan(saved);
      }

      Future<void> deleteShelf(String rack) async {
        if (w.drafts.containsKey(draftKey)) {
          // Changing the map would invalidate the draft's baseline.
          final edit = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              scrollable: true,
              title: Text(t('Unsaved layout', 'Хадгалаагүй зураглал')),
              content: Text(
                t(
                  'Delete this shelf in the layout editor to keep your other changes.',
                  'Бусад өөрчлөлтөө хадгалахын тулд зураглал засах хэсгээс тавиурыг устгана уу.',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: Text(t('Cancel', 'Болих')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: Text(t('Edit layout', 'Зураглах')),
                ),
              ],
            ),
          );
          if (edit == true && mounted) await editPlan();
          return;
        }
        if (!await _confirmShelfRemoval(context, w, plan, rack) ||
            !mounted ||
            !context.mounted) {
          return;
        }
        if (w.connected) {
          final source = w.remote;
          // The server numbers a rack's addresses without gaps: last one first.
          final ids = [
            for (final code in plan.levelCodes(rack).reversed)
              source?.locationId(code) ?? '',
          ];
          final deleted = await _saveToServer(context, w, (api, branch) async {
            if (ids.any((id) => id.isEmpty)) throw _refreshNeeded;
            for (final id in ids) {
              await api.deleteLocation(branch, id);
            }
          });
          if (!mounted) return;
          if (deleted) {
            setState(resetFilter);
          } else if (ids.length > 1 && w.connected) {
            unawaited(w.refreshOnline());
          }
          return;
        }
        await savePlan(plan.copy()..removeRack(rack));
      }

      final shelfFilter = DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: const ValueKey('shelf-filter'),
          isExpanded: true,
          alignment: Alignment.centerRight,
          value:
              all
                  .where(
                    (s) => selected != null && Locations.same(s, selected!),
                  )
                  .firstOrNull ??
              '',
          items: [
            DropdownMenuItem(
              value: '',
              child: label(t('All shelves', 'Бүх тавиур'), color: indigo),
            ),
            for (final shelf in all)
              DropdownMenuItem(
                value: shelf,
                child: label(shelf, color: indigo),
              ),
          ],
          onChanged: (v) => chooseShelf(v!),
        ),
      );
      final scene = plan.columnView();
      final selectedRack = plan.rackFor(selected);
      final columnRack = scene.rackFor(selected);
      final shelfActions = Row(
        children: [
          Expanded(child: shelfFilter),
          gap(6),
          if (!w.connected || canEditMap)
            Tooltip(
              message: selectedRack == null
                  ? t('Select a shelf first', 'Эхлээд тавиураа сонгоно уу')
                  : t(
                      'Delete shelf ${plan.rackTitle(selectedRack)}',
                      '${plan.rackTitle(selectedRack)} тавиурыг устгах',
                    ),
              child: TextButton.icon(
                key: const ValueKey('delete-shelf'),
                onPressed: selectedRack == null
                    ? null
                    : () => deleteShelf(selectedRack),
                style: TextButton.styleFrom(
                  foregroundColor: red,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: Text(t('Delete shelf', 'Тавиур устгах')),
              ),
            ),
        ],
      );
      final count = scene.positions.length;
      final height = compact ? (box.maxWidth * .76).clamp(350.0, 480.0) : 490.0;
      final mapWidth = compact ? box.maxWidth : (box.maxWidth - 14) * .61;
      final splitActions = all.isNotEmpty && mapWidth < 665;
      final map = Panel(
        pad: 0,
        SizedBox(
          key: mapKey,
          height: height + (compact && splitActions ? 48 : 0),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: label(
                        t('$count shelves', '$count тавиур'),
                        size: 14,
                        weight: FontWeight.w700,
                      ),
                    ),
                    TextButton.icon(
                      key: const ValueKey('edit-walls'),
                      onPressed: canEditMap
                          ? () => editPlan(walls: true)
                          : null,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      icon: const Icon(Icons.border_outer_rounded, size: 17),
                      label: Text(t('Walls', 'Хана')),
                    ),
                    TextButton.icon(
                      key: const ValueKey('edit-layout'),
                      onPressed: canEditMap ? editPlan : null,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      icon: const Icon(Icons.edit_outlined, size: 17),
                      label: Text(t('Edit layout', 'Зураглах')),
                    ),
                    if (all.isNotEmpty && !splitActions)
                      Expanded(flex: 2, child: shelfActions),
                  ],
                ),
              ),
              if (splitActions)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: shelfActions,
                ),
              Expanded(
                child: all.isEmpty && plan.walls.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            tileIcon(
                              Icons.warehouse_outlined,
                              indigo,
                              size: 52,
                            ),
                            gap(12),
                            if (shelvesReady) ...[
                              label(
                                t('No shelves yet', 'Тавиур байхгүй'),
                                weight: FontWeight.w700,
                              ),
                              TextButton(
                                onPressed: addShelf,
                                child: Text(
                                  t('Add first shelf', 'Эхний тавиур нэмэх'),
                                ),
                              ),
                            ] else if (!w.onlineBusy)
                              TextButton(
                                onPressed: () => w.refreshOnline(),
                                child: Text(
                                  t('Reload shelves', 'Тавиурыг дахин ачаалах'),
                                ),
                              ),
                          ],
                        ),
                      )
                    : _RackScene(
                        key: ValueKey(warehouse),
                        plan: scene,
                        quantity: quantity,
                        states:
                            w.remote?.stockAvailable == false ||
                                (w.remote?.skippedBalances ?? 0) > 0
                            ? const {}
                            : states,
                        selected: selected,
                        onSelect: chooseShelf,
                        t: t,
                      ),
              ),
            ],
          ),
        ),
      );
      final list = Panel(
        pad: 0,
        SizedBox(
          height: compact ? 420 : height,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(15, 8, 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: label(
                        shelfOnly
                            ? t('Shelf $selected', 'Тавиур $selected')
                            : t('Product locations', 'Барааны байршил'),
                        weight: FontWeight.w700,
                        size: 16,
                      ),
                    ),
                    if (shelfOnly)
                      TextButton(
                        onPressed: () => setState(resetFilter),
                        child: Text(t('Show all', 'Бүгдийг харах')),
                      )
                    else
                      badge(
                        '${filtered.map((i) => i.product.id).toSet().length}',
                        indigo,
                      ),
                  ],
                ),
              ),
              if (ShelfAddress.parse(selected ?? '') case final address?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                  child: _shelfPath(address, t),
                ),
              if (columnRack != null && scene.levelCodes(columnRack).length > 1)
                SizedBox(
                  height: 48,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      for (final code in scene.levelCodes(columnRack))
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            key: ValueKey('level-$code'),
                            label: Text(code),
                            selected: Locations.same(code, selected!),
                            showCheckmark: false,
                            onSelected: (_) => chooseShelf(code),
                          ),
                        ),
                    ],
                  ),
                ),
              const Divider(height: 1),
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            shelfOnly
                                ? t(
                                    'No products on this shelf',
                                    'Энэ тавиурт бараа байхгүй',
                                  )
                                : t('No matching products', 'Бараа олдсонгүй'),
                            textAlign: TextAlign.center,
                            style: txt(14, FontWeight.w500, muted),
                          ),
                        ),
                      )
                    : WarehousePages(
                        w: w,
                        id: 'locations',
                        rows: filtered,
                        resetKey: (
                          query.text,
                          shelfOnly,
                          shelfOnly ? selected : null,
                        ),
                        bounded: true,
                        scrollController: rows,
                        builder: (page) => Scrollbar(
                          controller: rows,
                          thumbVisibility: !narrow,
                          child: ListView.separated(
                            controller: rows,
                            primary: false,
                            itemCount: page.length,
                            separatorBuilder: (_, _) => const Divider(
                              height: 1,
                              indent: 14,
                              endIndent: 14,
                            ),
                            itemBuilder: (context, idx) {
                              final i = page[idx];
                              final active = focusedItem == i.id;
                              return Material(
                                color: active ? soft : cardSurface,
                                child: InkWell(
                                  key: ValueKey('locate-${i.id}'),
                                  onTap: () {
                                    FocusScope.of(context).unfocus();
                                    setState(() => locate(i));
                                    if (compact &&
                                        mapKey.currentContext != null) {
                                      Scrollable.ensureVisible(
                                        mapKey.currentContext!,
                                        alignment: .3,
                                        duration: const Duration(
                                          milliseconds: 260,
                                        ),
                                        curve: Curves.easeOut,
                                      );
                                    }
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 13,
                                      vertical: 12,
                                    ),
                                    child: Row(
                                      children: [
                                        itemIcon(i),
                                        gap(10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              label(
                                                w.mn &&
                                                        i
                                                            .product
                                                            .mongolianName
                                                            .isNotEmpty
                                                    ? i.product.mongolianName
                                                    : i.name,
                                                weight: FontWeight.w700,
                                                lines: 2,
                                                size: 13.5,
                                              ),
                                              label(
                                                [i.ref, i.variant, i.lot]
                                                    .where((s) => s.isNotEmpty)
                                                    .join(' · '),
                                                lines: 2,
                                                size: 12,
                                                color: muted,
                                              ),
                                              gap(3),
                                              label(
                                                '${siteLabel(sites.warehouseFor(w.branch, i.shelf))}  /  ${i.shelf}',
                                                color: indigo,
                                                size: 12,
                                                weight: FontWeight.w700,
                                                lines: 2,
                                              ),
                                            ],
                                          ),
                                        ),
                                        gap(6),
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.end,
                                          children: [
                                            label(
                                              nf.format(i.qty),
                                              weight: FontWeight.w700,
                                              color: i.qty == 0 ? muted : ink,
                                            ),
                                            Icon(
                                              active
                                                  ? Icons.location_on_rounded
                                                  : Icons.location_on_outlined,
                                              color: indigo,
                                              size: 18,
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (box.maxWidth < 700) ...[
            heading,
            gap(12),
            actions,
          ] else
            Row(
              children: [
                Expanded(child: heading),
                actions,
              ],
            ),
          gap(20),
          if (narrow) ...[
            selector,
            gap(10),
            finder,
          ] else
            Row(
              children: [
                Expanded(flex: 4, child: selector),
                gap(12),
                Expanded(flex: 6, child: finder),
              ],
            ),
          if (sites.address(w.branch, warehouse).isNotEmpty) ...[
            gap(7),
            label(
              sites.address(w.branch, warehouse),
              lines: 3,
              color: muted,
              size: 13,
            ),
          ],
          gap(10),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            children: [
              storageStatus(source, version),
              if (w.remote?.stockAvailable != false &&
                  (w.remote?.skippedBalances ?? 0) == 0)
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    for (final state in _ShelfState.values)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.circle, size: 10, color: state.color),
                          gap(5),
                          label(
                            state.caption(t),
                            size: 12,
                            weight: FontWeight.w600,
                          ),
                        ],
                      ),
                  ],
                )
              else
                label(
                  t(
                    'Incomplete stock · colors unavailable',
                    'Үлдэгдэл дутуу · өнгө харуулахгүй',
                  ),
                  color: amber,
                  lines: 2,
                ),
              TextButton.icon(
                key: const ValueKey('shelf-code-guide'),
                onPressed: showCodeGuide,
                icon: const Icon(Icons.help_outline_rounded, size: 17),
                label: Text(t('Shelf code guide', 'Тавиурын кодын тайлбар')),
              ),
            ],
          ),
          gap(12),
          if (compact) ...[
            map,
            gap(14),
            list,
          ] else
            Row(
              children: [
                Expanded(flex: 61, child: map),
                gap(14),
                Expanded(flex: 39, child: list),
              ],
            ),
        ],
      );
    },
  );
}
