part of 'barcode128.dart';

/// Offline QR Model 2 labels. Versions 1–15 at error correction M cover a
/// 100-character variant or lot even with four-byte UTF-8 characters.
/// All coordinates exposed to the preview include the four-module quiet zone.
class QrLabel implements LabelSymbol {
  QrLabel(this.value) {
    final bytes = utf8.encode(value);
    final version = _version(bytes);
    if (version < 1) throw const FormatException('Invalid QR label length.');
    final side = 17 + version * 4;
    modules = side + 2 * quiet;
    final words = _encode(bytes, version);
    final pattern = _pattern(version, side);
    // Select a mask that minimizes adjacent blocks, long runs, finder-like
    // patterns and imbalance. Use exactly this matrix for SVG and Flutter.
    var lowest = 1 << 30;
    for (int i = 0; i < 8; i++) {
      final grid = _place(pattern, words, i);
      final score = _penalty(grid);
      if (score >= lowest) continue;
      lowest = score;
      dark.clear();
      for (int y = 0; y < side; y++) {
        for (int x = 0; x < side; x++) {
          if (grid[y][x] == 1) dark.add((x + quiet, y + quiet));
        }
      }
    }
  }

  static const quiet = 4;
  @override
  final String value;
  @override
  late final int modules;
  final dark = <(int, int)>[];

  @override
  String get svg {
    final path = dark.map((p) => 'M${p.$1} ${p.$2}h1v1h-1z').join();
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $modules $modules" shape-rendering="crispEdges" role="img" aria-label="QR Code">'
        '<rect width="$modules" height="$modules" fill="white"/><path d="$path" fill="black"/></svg>';
  }

  // Version-indexed number of data codewords, blocks and parity per block.
  static const _capacity = [
    0,
    16,
    28,
    44,
    64,
    86,
    108,
    124,
    154,
    182,
    216,
    254,
    290,
    334,
    365,
    415,
  ];
  static const _blocks = [0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10];
  static const _parity = [
    0,
    10,
    16,
    26,
    18,
    24,
    16,
    18,
    22,
    22,
    26,
    30,
    22,
    22,
    24,
    24,
  ];

  static bool supports(String value) => _version(utf8.encode(value)) > 0;
  static int _version(List<int> bytes) {
    if (bytes.isEmpty) return -1;
    final overhead = bytes.any((v) => v >= 128) ? 3 : 2;
    for (int v = 1; v < _capacity.length; v++) {
      if (bytes.length + overhead + (v >= 10 ? 1 : 0) <= _capacity[v]) return v;
    }
    return -1;
  }

  static List<int> _encode(List<int> bytes, int version) {
    final bits = <int>[];
    void append(int value, int length) {
      for (int i = length - 1; i >= 0; i--) {
        bits.add((value >> i) & 1);
      }
    }

    if (bytes.any((v) => v >= 128)) {
      append(7, 4); // Extended Channel Interpretation
      append(26, 8); // UTF-8
    }
    append(4, 4); // Byte mode
    append(bytes.length, version < 10 ? 8 : 16);
    for (final b in bytes) {
      append(b, 8);
    }
    final capacity = _capacity[version];
    append(0, math.min(4, capacity * 8 - bits.length));
    while (bits.length % 8 != 0) {
      bits.add(0);
    }
    final data = <int>[];
    for (int offset = 0; offset < bits.length; offset += 8) {
      int word = 0;
      for (int i = 0; i < 8; i++) {
        word = (word << 1) | bits[offset + i];
      }
      data.add(word);
    }
    for (int i = 0; data.length < capacity; i++) {
      data.add(i.isEven ? 0xec : 0x11);
    }
    // Shorter blocks come first. Interleave data and then parity columns.
    final count = _blocks[version], degree = _parity[version];
    final chunks = <List<int>>[], checks = <List<int>>[];
    var start = 0;
    for (int i = 0; i < count; i++) {
      final end =
          start + capacity ~/ count + (i >= count - capacity % count ? 1 : 0);
      final block = data.sublist(start, end);
      chunks.add(block);
      checks.add(_correction(block, degree));
      start = end;
    }
    return [
      for (final group in [chunks, checks])
        for (int column = 0; column < group.last.length; column++)
          for (final chunk in group)
            if (column < chunk.length) chunk[column],
    ];
  }

  /// Reed–Solomon parity over the QR field, polynomial x⁸+x⁴+x³+x²+1.
  static List<int> _correction(List<int> data, int degree) {
    int multiply(int a, int b) {
      var product = 0;
      while (b > 0) {
        if (b.isOdd) product ^= a;
        b >>= 1;
        a <<= 1;
        if (a > 255) a ^= 0x11d;
      }
      return product;
    }

    final generator = List.filled(degree + 1, 0)..[0] = 1;
    var root = 1;
    for (int i = 0; i < degree; i++) {
      for (int j = i + 1; j > 0; j--) {
        generator[j] ^= multiply(root, generator[j - 1]);
      }
      root = multiply(root, 2);
    }
    final words = [...data, ...List.filled(degree, 0)];
    for (int i = 0; i < data.length; i++) {
      for (int j = 1; j <= degree; j++) {
        words[i + j] ^= multiply(words[i], generator[j]);
      }
    }
    return words.sublist(data.length);
  }

  static int _bch(int value, int degree, int generator) {
    int check = value << degree;
    while (check.bitLength > degree) {
      check ^= generator << (check.bitLength - 1 - degree);
    }
    return (value << degree) | check;
  }

  static List<List<int>> _pattern(int version, int n) {
    final grid = List.generate(n, (_) => List.filled(n, -1));
    void square(int x, int y, int radius) {
      for (int dy = -radius; dy <= radius; dy++) {
        for (int dx = -radius; dx <= radius; dx++) {
          if (x + dx < 0 || x + dx >= n || y + dy < 0 || y + dy >= n) continue;
          final d = math.max(dx.abs(), dy.abs());
          grid[y + dy][x + dx] = radius == 2
              ? (d == 1 ? 0 : 1)
              : (d == 4 || d == 2 ? 0 : 1);
        }
      }
    }

    square(3, 3, 4);
    square(n - 4, 3, 4);
    square(3, n - 4, 4);
    if (version > 1) {
      final count = 2 + version ~/ 7;
      final step = ((n - 13) / (2 * (count - 1))).ceil() * 2;
      final centers = [
        6,
        for (int i = count - 2; i >= 0; i--) n - 7 - i * step,
      ];
      for (final y in centers) {
        for (final x in centers) {
          if (grid[y][x] == -1) square(x, y, 2);
        }
      }
    }
    for (int i = 8; i < n - 8; i++) {
      if (grid[6][i] == -1) grid[6][i] = grid[i][6] = i.isEven ? 1 : 0;
    }
    if (version >= 7) {
      final bits = _bch(version, 12, 0x1f25);
      for (int i = 0; i < 18; i++) {
        final x = n - 11 + i % 3, y = i ~/ 3;
        grid[y][x] = grid[x][y] = (bits >> i) & 1;
      }
    }
    grid[n - 8][8] = 1;
    return grid;
  }

  static List<List<int>> _place(
    List<List<int>> pattern,
    List<int> words,
    int mask,
  ) {
    final grid = [for (final row in pattern) row.toList()];
    final n = grid.length;
    // Error correction M is 00 in the format field.
    final format = _bch(mask, 10, 0x537) ^ 0x5412;
    for (int i = 0; i < 15; i++) {
      final bit = (format >> i) & 1;
      grid[i < 6
              ? i
              : i < 8
              ? i + 1
              : n - 15 + i][8] =
          bit;
      grid[8][i < 8
              ? n - 1 - i
              : i == 8
              ? 7
              : 14 - i] =
          bit;
    }
    var offset = 0;
    var upwards = true;
    for (int right = n - 1; right > 0; right -= 2) {
      if (right == 6) right--;
      for (int i = 0; i < n; i++) {
        final y = upwards ? n - 1 - i : i;
        for (int x = right; x >= right - 1; x--) {
          if (grid[y][x] != -1) continue;
          final flip = switch (mask) {
            0 => (x + y).isEven,
            1 => y.isEven,
            2 => x % 3 == 0,
            3 => (x + y) % 3 == 0,
            4 => (y ~/ 2 + x ~/ 3).isEven,
            5 => (x * y) % 6 == 0,
            6 => ((x * y) % 2 + (x * y) % 3).isEven,
            _ => ((x + y) % 2 + (x * y) % 3).isEven,
          };
          final data = offset >= words.length * 8
              ? 0
              : (words[offset ~/ 8] >> (7 - offset % 8)) & 1;
          grid[y][x] = data ^ (flip ? 1 : 0);
          offset++;
        }
      }
      upwards = !upwards;
    }
    assert(offset >= words.length * 8 && offset < (words.length + 1) * 8);
    return grid;
  }

  static int _penalty(List<List<int>> grid) {
    final n = grid.length;
    int score = 0, black = 0;
    for (int y = 0; y < n; y++) {
      for (int x = 0; x < n; x++) {
        final c = grid[y][x];
        black += c;
        if (x > 0 &&
            y > 0 &&
            c == grid[y - 1][x] &&
            c == grid[y][x - 1] &&
            c == grid[y - 1][x - 1]) {
          score += 3;
        }
      }
      for (final vertical in [false, true]) {
        int last = -1, run = 0, recent = 0;
        for (int x = 0; x < n; x++) {
          final c = vertical ? grid[x][y] : grid[y][x];
          run = c == last ? run + 1 : 1;
          last = c;
          if (run >= 5) score += run == 5 ? 3 : 1;
          recent = ((recent << 1) | c) & 0x7ff;
          if (x >= 10 && (recent == 0x5d0 || recent == 0x05d)) score += 40;
        }
      }
    }
    return score + 10 * ((20 * black - 10 * n * n).abs() ~/ (n * n));
  }
}
