import 'dart:math' as math;

import 'package:flutter/widgets.dart';

typedef FloorCell = (int, int);
typedef WallEdge = (int, int, bool); // x, y and whether it runs horizontally

/// A printed address is independent of the warehouse and shelf IDs used by
/// the API. Three-part and custom codes belong to older layouts.
class ShelfAddress {
  const ShelfAddress(this.prefix, this.section, this.shelf, this.level);
  final String prefix;
  final int section, shelf, level;
  String get rack => '$prefix-$section-$shelf';
  String get code => '$rack-$level';
  static final _pattern = RegExp(
    r'^([CO])-([1-9]\d*)-([1-9]\d*)-([1-9]\d*)$',
    caseSensitive: false,
  );

  static ShelfAddress? parse(String code) {
    final match = _pattern.firstMatch(code.trim());
    if (match == null) return null;
    final section = int.tryParse(match[2]!);
    final shelf = int.tryParse(match[3]!);
    final level = int.tryParse(match[4]!);
    if (section == null || shelf == null || level == null) return null;
    return ShelfAddress(match[1]!.toUpperCase(), section, shelf, level);
  }
}

/// Persistent positions refer to physical shelf codes, never product IDs.
/// Wall edges lie between bays so they cannot overlap a rack.
class WarehousePlan {
  WarehousePlan._(this.columns, this.rows);
  int columns, rows;
  double bayWidth = 240, bayDepth = 240;
  int get widthCm => (columns * bayWidth).round();
  int get depthCm => (rows * bayDepth).round();
  final sizes = <String, (int, int)>{};
  int rackWidth(String code) =>
      sizes[code]?.$1 ?? math.min(176, bayWidth.floor());
  int rackDepth(String code) =>
      sizes[code]?.$2 ?? math.min(64, bayDepth.floor());

  bool dimensions(int width, int depth, String? code, int rackW, int rackD) {
    final x = width / columns, y = depth / rows;
    if (x < 20 || y < 20 || width > 100000 || depth > 100000) return false;
    if (code != null && (rackW < 10 || rackD < 10)) return false;
    for (final name in positions.keys) {
      if ((name == code ? rackW : rackWidth(name)) > x ||
          (name == code ? rackD : rackDepth(name)) > y) {
        return false;
      }
    }
    if (code != null) sizes[code] = (rackW, rackD);
    bayWidth = x;
    bayDepth = y;
    return true;
  }

  final positions = <String, FloorCell>{};
  final levels = <String, int>{};
  final walls = <WallEdge>{};
  // Group a copy for the 3D scene only. Backend IDs, layout cells and
  // inventory continue to refer to the original individual addresses.
  final _columnsByRack = <String, List<String>>{};
  // Project pre-existing, individually positioned addresses together without
  // changing their stored floor cells. A missing level stays unselectable.
  final _verticalByRack = <String, Map<int, String>>{};
  static Map<String, Map<int, String>> _levelGroups(Iterable<String> names) {
    final groups = <String, Map<int, String>>{};
    final ambiguous = <String>{};
    for (final name in names) {
      final address = ShelfAddress.parse(name);
      if (address == null) continue;
      final group = groups[address.rack] ??= {};
      if (group.containsKey(address.level) || address.level > 8) {
        ambiguous.add(address.rack);
      }
      group[address.level] = name;
    }
    for (final key in ambiguous) {
      groups.remove(key);
    }
    return groups;
  }

  bool hasVerticalLevels(String rack) =>
      numbered.contains(rack) || _verticalByRack.containsKey(rack);

  String? addressAt(String rack, int level) {
    final projection = _verticalByRack[rack];
    if (projection != null) return projection[level];
    if (!numbered.contains(rack)) return rack;
    return '${rackTitle(rack)}-$level';
  }

  static final _columnCode = RegExp(
    r'^([CO]-[0-9]+)-([1-9][0-9]*)$',
    caseSensitive: false,
  );
  WarehousePlan columnView() {
    final view = copy();
    final groups = <String, List<String>>{};
    for (final code in codes) {
      final match = _columnCode.firstMatch(code);
      if (match == null) continue;
      (groups[match[1]!.toUpperCase()] ??= []).add(code);
    }
    for (final group in groups.values) {
      group.sort((a, b) {
        final x = a.split('-').last, y = b.split('-').last;
        return x.length == y.length
            ? x.compareTo(y)
            : x.length.compareTo(y.length);
      });
      final first = group.first;
      if (!positions.containsKey(first)) continue;
      for (final code in group.skip(1)) {
        view.positions.remove(code);
        view.numbered.remove(code);
      }
      view._columnsByRack[first] = group;
    }
    for (final levels in _levelGroups(codes).values) {
      final first = levels[levels.keys.reduce(math.min)]!;
      if (!positions.containsKey(first)) continue;
      for (final code in levels.values) {
        if (first == code) continue;
        view.positions.remove(code);
        view.numbered.remove(code);
      }
      view._verticalByRack[first] = levels;
      view.levels[first] = levels.keys.reduce(math.max);
    }
    return view;
  }

  bool hasColumns(String rack) => _columnsByRack.containsKey(rack);

  // A numbered rack takes one floor cell, keyed by its first level.
  final numbered = <String>{};

  String rackTitle(String rack) =>
      hasColumns(rack) || _verticalByRack.containsKey(rack)
      ? rack.substring(0, rack.lastIndexOf('-'))
      : numbered.contains(rack)
      ? rack.substring(0, rack.length - 2)
      : rack;

  List<String> levelCodes(String rack) {
    if (hasColumns(rack)) return _columnsByRack[rack]!;
    if (!hasVerticalLevels(rack)) return [rack];
    return [for (var n = 1; n <= tiers(rack); n++) ?addressAt(rack, n)];
  }

  Iterable<String> get codes => positions.keys.expand(levelCodes);

  String? rackFor(String? code) {
    if (code == null) return null;
    if (positions.containsKey(code)) return code;
    final key = code.trim().toUpperCase();
    for (final rack in positions.keys) {
      if (rack.toUpperCase() == key ||
          (hasColumns(rack) || hasVerticalLevels(rack)) &&
              levelCodes(rack).any((v) => v.toUpperCase() == key)) {
        return rack;
      }
    }
    return null;
  }

  void addRack(String first, {int? numberedLevels}) {
    if (numberedLevels != null) {
      if (!first.endsWith('-1') || numberedLevels < 1 || numberedLevels > 8) {
        throw ArgumentError('Invalid rack or level count');
      }
      numbered.add(first);
      levels[first] = numberedLevels;
    }
    sync([...codes, ...levelCodes(first)]);
  }

  /// A whole numbered shelf occupies a single bay, even when selected by level.
  void removeRack(String code) {
    final rack = rackFor(code);
    if (rack == null) throw ArgumentError('Unknown shelf.');
    positions.remove(rack);
    numbered.remove(rack);
    sizes.remove(rack);
    levels.remove(rack);
  }

  factory WarehousePlan.arranged(List<String> names) {
    // With no saved drawing, place each complete physical shelf in one bay.
    // Never synthesize absent levels or rewrite imported addresses.
    final numbered = <String, int>{};
    var n = names.length;
    for (final levels in _levelGroups(names).values) {
      final first = levels[1];
      if (first == null) continue;
      final base = first.substring(0, first.length - 1);
      if (levels.entries.any((e) => e.value != '$base${e.key}') ||
          levels.keys.reduce(math.max) != levels.length) {
        continue;
      }
      numbered[first] = levels.length;
      n -= levels.length - 1;
    }
    final across = n == 0 ? 5 : math.min(n, math.max(2, math.sqrt(n).ceil()));
    final layout = WarehousePlan._(across, n == 0 ? 4 : (n / across).ceil())
      ..numbered.addAll(numbered.keys)
      ..levels.addAll(numbered);
    layout.sync(names);
    return layout;
  }

  WarehousePlan copy() => WarehousePlan._(columns, rows)
    ..bayWidth = bayWidth
    ..bayDepth = bayDepth
    ..sizes.addAll(sizes)
    ..positions.addAll(positions)
    ..numbered.addAll(numbered)
    ..levels.addAll(levels)
    ..walls.addAll(walls);

  int tiers(String code) => levels[code] ?? 3;
  bool contains(FloorCell cell) =>
      cell.$1 >= 0 && cell.$2 >= 0 && cell.$1 < columns && cell.$2 < rows;
  String? at(FloorCell cell) =>
      positions.entries.where((e) => e.value == cell).firstOrNull?.key;
  bool validEdge(WallEdge edge) =>
      edge.$1 >= 0 &&
      edge.$2 >= 0 &&
      edge.$1 + (edge.$3 ? 1 : 0) <= columns &&
      edge.$2 + (edge.$3 ? 0 : 1) <= rows;

  void sync(List<String> names) {
    final keys = names.toSet();
    numbered.retainAll(keys);
    // A partial directory refresh must never create a missing location.
    // Remaining addresses can still be grouped in the read-only scene.
    numbered.removeWhere(
      (rack) =>
          ShelfAddress.parse(rack) != null &&
          !keys.containsAll(levelCodes(rack)),
    );
    for (final rack in numbered) {
      keys.removeAll(levelCodes(rack).skip(1));
    }
    sizes.removeWhere((k, v) => !keys.contains(k));
    positions.removeWhere(
      (code, cell) => !keys.contains(code) || !contains(cell),
    );
    levels.removeWhere(
      (code, count) => !keys.contains(code) || count < 1 || count > 8,
    );
    final occupied = <FloorCell>{};
    positions.removeWhere((_, cell) => !occupied.add(cell));
    int next = 0;
    for (final code in keys) {
      if (positions.containsKey(code)) continue;
      while (occupied.contains((next % columns, next ~/ columns))) {
        next++;
      }
      final cell = (next % columns, next ~/ columns);
      positions[code] = cell;
      occupied.add(cell);
      rows = math.max(rows, cell.$2 + 1);
    }
  }

  bool move(String code, FloorCell target) {
    final current = positions[code];
    if (!contains(target) || current == null || current == target) return false;
    final other = at(target);
    positions[code] = target;
    if (other != null) positions[other] = current;
    return true;
  }

  bool resize(int width, int depth) {
    if (width < 1 || depth < 1) return false;
    if (positions.values.any((cell) => cell.$1 >= width || cell.$2 >= depth) ||
        walls.any(
          (w) => w.$1 + (w.$3 ? 1 : 0) > width || w.$2 + (w.$3 ? 0 : 1) > depth,
        )) {
      return false;
    }
    columns = width;
    rows = depth;
    return true;
  }

  Map<String, dynamic> toJson() => {
    'columns': columns,
    'rows': rows,
    'bayWidth': bayWidth,
    'bayDepth': bayDepth,
    if (numbered.isNotEmpty) 'numbered': numbered.toList(),
    'racks': {
      for (final e in positions.entries)
        e.key: [
          e.value.$1,
          e.value.$2,
          tiers(e.key),
          rackWidth(e.key),
          rackDepth(e.key),
        ],
    },
    'walls': [
      for (final w in walls) [w.$1, w.$2, w.$3],
    ],
  };

  factory WarehousePlan.fromJson(Map<String, dynamic> json) {
    final plan = WarehousePlan._(json['columns'], json['rows']);
    if (plan.columns < 1 || plan.rows < 1) {
      throw const FormatException('Invalid warehouse dimensions');
    }
    plan.bayWidth = (json['bayWidth'] as num? ?? 240).toDouble();
    plan.bayDepth = (json['bayDepth'] as num? ?? 240).toDouble();
    for (final e in (json['racks'] as Map).entries) {
      final data = e.value;
      final cell = (data[0] as int, data[1] as int);
      if (plan.contains(cell)) {
        plan.positions[e.key] = cell;
        if (data.length >= 5) {
          plan.sizes[e.key] = (data[3] as int, data[4] as int);
        }
        final count = data[2] as int;
        if (count >= 1 && count <= 8) plan.levels[e.key] = count;
      }
    }
    for (final code in (json['numbered'] as List? ?? const []).cast<String>()) {
      if (code.endsWith('-1') && plan.positions.containsKey(code)) {
        plan.numbered.add(code);
      }
    }
    for (final data in json['walls'] as List) {
      final e = (data[0] as int, data[1] as int, data[2] as bool);
      if (plan.validEdge(e)) plan.walls.add(e);
    }
    return plan;
  }
}

/// The scene uses a single parallel projection, so cartons, labels and rack
/// parts stay aligned at any banner size. No images or network access needed.
class WarehouseArt extends StatelessWidget {
  const WarehouseArt({super.key});

  @override
  Widget build(BuildContext context) => const IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(painter: _WarehousePainter(), size: Size.infinite),
    ),
  );
}

class _WarehousePainter extends CustomPainter {
  const _WarehousePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / 456, size.height / 228);
    if (scale <= 0) return;
    canvas.save();
    canvas.translate(
      (size.width - 456 * scale) / 2,
      (size.height - 228 * scale) / 2,
    );
    canvas.scale(scale);
    _Scene(canvas).draw();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WarehousePainter oldDelegate) => false;
}

typedef _Material = ({int top, int left, int front});

class _Scene {
  _Scene(this.canvas);
  final Canvas canvas;
  static const _navy = (top: 0xff485989, left: 0xff182247, front: 0xff263864);
  static const _steel = (top: 0xffaccefa, left: 0xff254c89, front: 0xff467cca);
  static const _blue = (top: 0xff87b5f4, left: 0xff1f478a, front: 0xff315dc7);
  static const _yellow = (top: 0xffffe799, left: 0xffef8d22, front: 0xffffbb31);
  static const _wood = (top: 0xffefbd84, left: 0xff91604f, front: 0xffbd8056);
  static const _paper = [
    (top: 0xffffe4b4, left: 0xffc68054, front: 0xffefb376),
    (top: 0xffffdca1, left: 0xffbd7146, front: 0xffe99c57),
    (top: 0xffffe8be, left: 0xffd4925a, front: 0xfff7c480),
  ];

  Offset p(num x, num y, num z) =>
      Offset(12.0 + x + .79 * y, 160.0 - .237 * x + .379 * y - z);

  void face(int color, List<Offset> points, {int? bottom, double blur = 0}) {
    final path = Path()..addPolygon(points, true);
    final paint = Paint()..color = Color(color);
    if (bottom != null) {
      final r = path.getBounds();
      paint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(color), Color(bottom)],
      ).createShader(r);
    }
    if (blur > 0) paint.maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
    canvas.drawPath(path, paint);
  }

  void line(Offset from, Offset to, int color, double width) {
    canvas.drawLine(
      from,
      to,
      Paint()
        ..color = Color(color)
        ..strokeWidth = width,
    );
  }

  // Top, end and broad faces are also used for applied details, such as tape.
  void top(num x, num y, num z, num w, num d, int color, {double blur = 0}) =>
      face(color, [
        p(x, y, z),
        p(x + w, y, z),
        p(x + w, y + d, z),
        p(x, y + d, z),
      ], blur: blur);
  void end(num x, num y, num z, num d, num h, int color) => face(color, [
    p(x, y, z),
    p(x, y + d, z),
    p(x, y + d, z + h),
    p(x, y, z + h),
  ]);
  void front(num x, num y, num z, num w, num h, int color, {int? bottom}) =>
      face(color, [
        p(x, y, z),
        p(x + w, y, z),
        p(x + w, y, z + h),
        p(x, y, z + h),
      ], bottom: bottom);

  void box(num x, num y, num z, num w, num d, num h, _Material m) {
    end(x, y, z, d, h, m.left);
    front(x, y + d, z, w, h, m.front);
    top(x, y, z + h, w, d, m.top);
  }

  void draw() {
    floor();
    rack();
    // Low stock staged on pallets at either end of the aisle.
    pallet(12, 9, 59, 34);
    carton(14, 10, 6, 26, 31, 24, 2);
    carton(42, 10, 6, 27, 31, 24, 0);
    carton(40, 11, 30, 27, 30, 18, 1);
    pallet(235, 81, 67, 41);
    carton(237, 83, 6, 30, 37, 23, 1);
    carton(269, 83, 6, 31, 37, 23, 2);
    carton(269, 84, 29, 30, 35, 21, 0);
    forklift();
  }

  void floor() {
    top(0, 0, -10, 323, 138, 0x4438419c, blur: 5);
    end(0, 0, -6, 138, 6, 0xff8996d9);
    front(0, 138, -6, 323, 6, 0xffa4b4ef, bottom: 0xff889bdc);
    face(0xffc4d0fb, [
      p(0, 0, 0),
      p(323, 0, 0),
      p(323, 138, 0),
      p(0, 138, 0),
    ], bottom: 0xfff2f6ff);
    for (int x = 46; x < 323; x += 46) {
      line(p(x, 0, 0), p(x, 138, 0), 0x5cffffff, 1);
    }
    for (int y = 46; y < 138; y += 46) {
      line(p(0, y, 0), p(323, y, 0), 0x5cffffff, 1);
    }
    line(p(0, 138, 0), p(323, 138, 0), 0xfff9fbff, 1.3);
    line(p(0, 138, 0), p(0, 0, 0), 0xffedf0ff, 1.3);
    top(8, 63, 0, 305, 3, 0xffffffff);
    top(8, 126, 0, 305, 3, 0xffffffff);
    for (int x = 15; x < 300; x += 24) {
      top(x, 129, 0, 13, 3, 0xffffbc43);
    }
    for (int x = 157; x <= 195; x += 19) {
      face(0xffffffff, [
        p(x, 85, 0),
        p(x + 7, 85, 0),
        p(x + 16, 96, 0),
        p(x + 7, 107, 0),
        p(x, 107, 0),
        p(x + 9, 96, 0),
      ]);
    }
  }

  void pallet(int x, int y, int w, int d) {
    top(x - 5, y, 0, w + 5, d + 6, 0x4835367b, blur: 3);
    for (final dx in [0, w ~/ 2 - 3, w - 6]) {
      box(x + dx, y, 0, 6, d, 4, _wood);
    }
    box(x, y, 4, w, d, 2, _wood);
  }

  void carton(int x, int y, int z, int w, int d, int h, int tone) {
    final m = _paper[tone];
    final f = y + d;
    final t = z + h;
    final seam = x + w * .5;
    end(x, y, z, d, h, m.left);
    front(
      x,
      f,
      z,
      w,
      h,
      m.front,
      bottom: [0xffe6a060, 0xffd98545, 0xffedb170][tone],
    );
    top(x, y, t, w, d, m.top);
    top(seam - 2.7, y, t, 5.4, d, 0xa9fff8e6);
    line(p(seam, y, t), p(seam, f, t), 0x8cac7449, .65);
    front(seam - 2.7, f, t - 6, 5.4, 6, 0xbcfff0cf);
    line(p(x, f, t), p(x + w, f, t), 0x76ffffff, .8);
    line(p(x, f, z), p(x + w, f, z), 0x833c2339, .75);
    // Shipping sticker with a tiny barcode and handling marks.
    final label = x + (tone == 1 ? w - 12 : 3);
    front(label, f, z + 3, 9, 6, 0xfffff9ee);
    front(label + 1, f, z + 7, 5, 1, 0xff788095);
    for (final i in [1.0, 2.1, 3.5, 5.0, 6.0, 7.6]) {
      front(label + i, f, z + 4, .55, 2, 0xff545264);
    }
    if (h > 16) {
      end(x, f - 13, t - 8, 9, 2.4, 0x91723e32);
      end(x, f - 13, t - 8, 9, .7, 0x99ffdfab);
    }
  }

  void rack() {
    const posts = [83, 156, 229, 302];
    top(78, 8, 0, 228, 54, 0x7031358b, blur: 5);
    front(83, 10, 0, 222, 66, 0xff4755af, bottom: 0xff1e295f);
    for (final x in posts.reversed) {
      box(x, 10, 0, 4, 4, 89, _blue);
    }
    for (int level = 0; level < 3; level++) {
      final z = 2 + level * 30;
      box(83, 10, z, 223, 42, 4, _steel);
      for (int bay = 2; bay >= 0; bay--) {
        final x = posts[bay] + 6;
        final split = [29, 36, 32, 34, 29, 34, 30, 35, 31][level * 3 + bay];
        final right = 64 - split;
        final doubleStack =
            (level == 2 && bay == 2) || (level == 1 && bay == 0);
        final h = [22, 20, 23, 19, 23, 18, 24, 14, 21][level * 3 + bay];
        if (doubleStack) {
          carton(x + split + 1, 14, z + 4, right, 34, 12, 0);
          carton(x + split + 1, 14, z + 16, right, 34, 12, 2);
        } else if (bay == 1 && level == 1) {
          box(x + split + 1, 14, z + 4, right, 34, 17, _blue);
          box(x + split, 13, z + 21, right + 2, 36, 3, _steel);
          front(x + split + 8, 48, z + 10, 15, 6, 0xffeef3ff);
          front(x + split + 10, 48, z + 12, 8, 1, 0xff6064bf);
        } else {
          carton(
            x + split + 1,
            14,
            z + 4,
            right,
            34,
            40 - h,
            (level + bay + 2) % 3,
          );
        }
        carton(x, 15, z + 4, split, 34, h, (level + bay) % 3);
        if (level != 2) {
          front(x, 49, z + 4, split, h, 0x130e1647);
        }
      }
      front(83, 52, z, 223, 4, 0xff6168eb, bottom: 0xff363cb8);
      front(83, 52, z + 3.4, 223, .7, 0xffc8d2ff);
      for (final x in posts.take(3)) {
        front(x + 32, 52, z + .6, 14, 2.6, 0xfff3f7ff);
        front(x + 33, 52, z + 1.3, 7, 1, 0xff747db1);
      }
    }
    // Diagonal bracing on the exposed end.
    for (int z = 6; z < 75; z += 30) {
      line(p(84, 13, z), p(84, 50, z + 22), 0xff303288, 3.2);
      line(p(84, 13, z + 22), p(84, 50, z), 0xff6878e9, 3.2);
      line(p(84, 13, z + 23), p(84, 50, z + 1), 0xffa7b9ff, 1);
    }
    box(82, 10, 0, 5, 4, 90, _blue);
    box(82, 10, 87, 5, 42, 3, _steel);
    for (final x in posts.reversed) {
      box(x, 49, 0, 4, 5, 88, _steel);
      front(x, 54, 0, 1, 88, 0xffa1afff);
      for (int z = 15; z < 87; z += 6) {
        front(x + 1.9, 54, z, 1.1, 2, 0xff32367c);
      }
      box(x - 1, 48, 0, 6, 7, 10, _yellow);
      front(x - 1, 55, 5, 6, 2, 0xff343964);
      box(x - 2, 47, 0, 8, 9, 2, _navy);
    }
  }

  void wheel(int x, int y, double r) {
    void disc(int depth, double radius, int color) {
      canvas.drawOval(
        Rect.fromCenter(
          center: p(x, depth, r),
          width: radius * 1.85,
          height: radius * 2,
        ),
        Paint()..color = Color(color),
      );
    }

    for (int d = y - 7; d <= y; d++) {
      disc(d, r, 0xff17213c);
    }
    disc(y, r - .7, 0xff2a375c);
    disc(y, r * .64, 0xff131e3c);
    disc(y, r * .49, 0xffb5c3e3);
    disc(y, r * .32, 0xff6576a3);
    disc(y, r * .14, 0xffdbe5ff);
  }

  void forklift() {
    top(8, 62, 0, 128, 49, 0x53404388, blur: 5);
    wheel(28, 70, 8.5);
    wheel(77, 70, 11);
    box(17, 65, 8, 69, 35, 10, _navy);
    box(16, 64, 14, 69, 37, 8, _yellow);
    box(15, 63, 19, 29, 39, 16, _yellow);
    end(15, 63, 20, 39, 4, 0xff303b65);
    end(15, 67, 28, 8, 3.5, 0xffcf453d);
    end(15, 91, 28, 8, 3.5, 0xffcf453d);
    front(16, 102, 19, 28, 16, 0xffffcb41, bottom: 0xffff9b13);
    for (int x = 22; x <= 34; x += 4) {
      line(p(x, 102, 25), p(x + 3, 102, 30), 0xffae6324, 1.5);
    }
    // Glazed cab, with the seat and controls behind the glass.
    box(37, 66, 35, 4, 34, 32, _navy);
    box(75, 66, 22, 4, 4, 45, _navy);
    box(45, 73, 22, 16, 20, 9, _navy);
    box(45, 73, 30, 5, 20, 15, _navy);
    line(p(73, 86, 22), p(68, 86, 40), 0xff222c4c, 3.4);
    line(p(64, 86, 38), p(73, 86, 42), 0xff222c4c, 3.4);
    front(38, 99, 30, 40, 36, 0xc9688db8, bottom: 0x9a314377);
    face(0x658addff, [
      p(43, 99, 38),
      p(43, 99, 53),
      p(58, 99, 65),
      p(73, 99, 65),
    ]);
    box(37, 97, 34, 5, 4, 33, _navy);
    box(75, 97, 21, 4, 4, 46, _navy);
    box(34, 63, 65, 47, 40, 4, _navy);
    box(34, 63, 68, 47, 40, 2, _yellow);
    box(38, 70, 70, 6, 7, 2, _navy);
    box(39, 71, 72, 4, 5, 5, _yellow);
    box(44, 66, 19, 33, 35, 12, _yellow);
    front(46, 101, 22, 19, 7, 0xfff6a015);
    front(48, 101, 23, 12, 3, 0xfffcf2d6);
    box(43, 97, 10, 20, 7, 4, _navy);
    wheel(28, 103, 8.5);
    wheel(77, 103, 11);
    // Fork carriage. The load sits on both tines above the lane.
    for (final y in [66, 97]) {
      box(88, y, 4, 6, 5, 73, _navy);
      front(90, y + 5, 7, 1.8, 68, 0xff8b9bc1);
    }
    box(88, 66, 74, 6, 36, 3, _navy);
    box(94, 65, 13, 4, 38, 26, _navy);
    for (final y in [69, 94]) {
      box(98, y, 13, 43, 6, 3, _navy);
    }
    carton(99, 65, 16, 37, 38, 29, 2);
    end(99, 70, 21, 13, 8, 0xfffff8e5);
    end(99, 72, 25, 8, 1, 0xff6d758c);
    end(99, 72, 23, 5, 1, 0xff6d758c);
  }
}
