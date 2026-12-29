import 'stock.dart' show Branch;

/// A branch ID belongs to the authenticated warehouse directory. It may be
/// a UUID, a padded numeric string or another opaque key.
class ConnectedBranch {
  const ConnectedBranch._(
    this.branch,
    this.id,
    this.name,
    this.label,
    this.aliases,
  );

  final Branch branch;
  final String id;
  final String name;
  final String label;
  final Set<String> aliases;

  bool matchesLabel(String raw) =>
      id == raw || aliases.contains(raw.trim().toLowerCase());
}

String _value(Object? raw) {
  if (raw is! String && raw is! num) return '';
  final value = raw.toString().trim();
  return value == 'null' || value.contains(RegExp(r'[\x00-\x1f\x7f]'))
      ? ''
      : value;
}

String directoryId(Map row) {
  for (final key in ['id', 'branch_id', 'branchId', 'branchID']) {
    final value = _value(row[key]);
    if (value.isNotEmpty) return value;
  }
  return '';
}

List<String> directoryLabels(Map row) => [
  for (final key in [
    'name',
    'branch_name',
    'branchName',
    'mn_name',
    'mnName',
    'company_name',
    'companyName',
    'code',
  ])
    if (_value(row[key]).isNotEmpty) _value(row[key]),
  if (row['company'] is Map && _value(row['company']['name']).isNotEmpty)
    _value(row['company']['name']),
];

const _oyudent = {'oyudent', 'оюудент', 'оюдент'};
const _centech = {
  'centech',
  'sentech',
  'сэнтех',
  'сентех',
  'сентеч',
  'сэнтеч',
  'центех',
  'сентек',
  'сэнтек',
  'центеч',
};

Set<Branch> _companies(Iterable<String> names) {
  final words = names
      .expand((label) => label.toLowerCase().split(RegExp(r'[^a-zа-яёөү0-9]+')))
      .toSet();
  return {
    if (words.any(_oyudent.contains)) Branch.oyudent,
    if (words.any(_centech.contains)) Branch.centech,
  };
}

Branch? directorySite(String name) => _companies([name]).singleOrNull;

/// Merge repeated records by exact ID. Distinct IDs remain separate even if
/// their labels match. Contradictory ownership cannot authorize either site.
List<ConnectedBranch> connectedBranches(Iterable<Map> rows) {
  final names = <String, Set<String>>{};
  for (final row in rows) {
    final id = directoryId(row);
    if (id.isEmpty) continue;
    (names[id] ??= {}).addAll(directoryLabels(row));
  }
  final owners = <String, Branch>{};
  for (final entry in names.entries) {
    final owner = _companies(entry.value).singleOrNull;
    if (owner != null) owners[entry.key] = owner;
  }
  final counts = <Branch, int>{};
  for (final owner in owners.values) {
    counts[owner] = (counts[owner] ?? 0) + 1;
  }
  return List.unmodifiable([
    for (final entry in owners.entries)
      ConnectedBranch._(
        entry.value,
        entry.key,
        names[entry.key]!.first,
        counts[entry.value] == 1
            ? names[entry.key]!.first
            : '${names[entry.key]!.first} · ${entry.key}',
        Set.unmodifiable(names[entry.key]!.map((s) => s.toLowerCase())),
      ),
  ]);
}
