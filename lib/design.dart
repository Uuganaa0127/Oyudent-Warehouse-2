part of 'main.dart';

const ink = Color(0xff162941),
    muted = Color(0xff586c82),
    line = Color(0xffdce5ee),
    paper = Color(0xfff4f8fc),
    indigo = Color(0xff315dc7),
    soft = Color(0xffe8f0ff),
    teal = Color(0xff007668),
    amber = Color(0xff9f520a),
    red = Color(0xffb3344d),
    white = Colors.white;
final nf = NumberFormat('#,##0', 'en_US');
String cash(int n) => '${nf.format(n)} MNT';
String qtySigned(int n) => '${n > 0 ? '+' : ''}${nf.format(n)}';
String date(DateTime? d) =>
    d == null ? '—' : DateFormat('yyyy-MM-dd').format(d);
bool soon(Item i) => i.qty > 0 && i.expiring(DateTime.now());
bool expired(Item i) =>
    i.expiry?.isBefore(DateUtils.dateOnly(DateTime.now())) ?? false;
bool flagged(Item i) => i.low || soon(i);
List<String> _searchWords(String query) => query.trim().isEmpty
    ? const []
    : query.trim().toLowerCase().split(RegExp(r'\s+'));
bool matches(Item i, String q) =>
    q.trim().isEmpty || _matchesWords(i, _searchWords(q));

bool _matchesWords(Item i, List<String> words) {
  final p = i.product;
  final v = i.spec;
  final s = [
    p.name,
    p.mongolianName,
    p.code,
    p.manufacturer,
    p.country,
    i.category,
    v.label,
    v.ref,
    v.barcode,
    v.size,
    v.weight,
    v.unit,
    v.color,
    catalogTitle('country', p.country, true),
    catalogTitle('color', v.color, true),
    catalogTitle('weight', v.weight, true),
    catalogTitle('size', v.size, true),
    catalogTitle('unit', v.unit, true),
    i.shelf,
    i.lot,
  ].join(' ').toLowerCase();
  return words.every(s.contains);
}

IconData actionIcon(ActionType a) => switch (a) {
  ActionType.receive => Icons.move_to_inbox_outlined,
  ActionType.issue => Icons.outbox_outlined,
  ActionType.count => Icons.fact_check_outlined,
  ActionType.transfer => Icons.swap_horiz_rounded,
};
Color actionColor(ActionType a) => switch (a) {
  ActionType.receive => teal,
  ActionType.issue => const Color(0xffce5d28),
  ActionType.count => const Color(0xff3273c5),
  ActionType.transfer => indigo,
};
BorderRadius radius([double r = 14]) => BorderRadius.circular(r);
TextStyle txt([
  double size = 14,
  FontWeight weight = FontWeight.w500,
  Color color = ink,
]) => TextStyle(
  fontFamily: 'Warehouse',
  fontSize: size,
  fontWeight: weight,
  color: color,
  letterSpacing: size >= 25
      ? -.8
      : size >= 15
      ? -.25
      : 0,
  height: 1.27,
);
Text label(
  String s, {
  double size = 14,
  FontWeight weight = FontWeight.w500,
  Color color = ink,
  int lines = 1,
}) => Text(
  s,
  style: txt(size, weight, color),
  maxLines: lines,
  overflow: TextOverflow.ellipsis,
);
Widget gap(double size) => SizedBox(height: size, width: size);
ThemeData appTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: indigo).copyWith(
    primary: indigo,
    surface: white,
    onSurface: ink,
    outline: line,
    secondary: teal,
    error: red,
  );
  final shape = RoundedRectangleBorder(borderRadius: radius(10));
  final outline = OutlineInputBorder(
    borderRadius: radius(10),
    borderSide: const BorderSide(color: line),
  );
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Warehouse',
    scaffoldBackgroundColor: paper,
    dividerColor: line,
    splashFactory: InkRipple.splashFactory,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        backgroundColor: indigo,
        foregroundColor: white,
        minimumSize: const Size(42, 44),
        padding: const EdgeInsets.symmetric(horizontal: 17),
        textStyle: txt(14, FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        side: const BorderSide(color: line),
        backgroundColor: white,
        minimumSize: const Size(42, 44),
        foregroundColor: ink,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        textStyle: txt(14, FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: indigo,
        textStyle: txt(13, FontWeight.w700),
        shape: shape,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: white,
      border: outline,
      enabledBorder: outline,
      focusedBorder: outline.copyWith(
        borderSide: const BorderSide(color: indigo, width: 1.5),
      ),
      hintStyle: txt(14, FontWeight.w400, muted),
      labelStyle: txt(14, FontWeight.w500, muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: white,
      surfaceTintColor: white,
      elevation: 5,
      shape: shape,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: white,
      surfaceTintColor: white,
      shape: RoundedRectangleBorder(borderRadius: radius(20)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: ink,
      behavior: SnackBarBehavior.floating,
      shape: shape,
    ),
  );
}

class Panel extends StatelessWidget {
  const Panel(this.child, {super.key, this.onTap, this.pad = 20});
  final Widget child;
  final VoidCallback? onTap;
  final double pad;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      borderRadius: radius(16),
      boxShadow: const [
        BoxShadow(
          color: Color(0x05091b44),
          offset: Offset(0, 2),
          blurRadius: 4,
        ),
      ],
    ),
    child: Material(
      color: white,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: line),
        borderRadius: radius(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: EdgeInsets.all(pad), child: child),
      ),
    ),
  );
}

Widget badge(String text, Color color) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
  decoration: BoxDecoration(
    color: color.withValues(alpha: .085),
    borderRadius: radius(8),
  ),
  child: label(text, size: 12, weight: FontWeight.w700, color: color),
);
Widget tileIcon(IconData icon, Color color, {double size = 38}) => Container(
  width: size,
  height: size,
  decoration: BoxDecoration(
    color: color.withValues(alpha: .095),
    borderRadius: radius(10),
  ),
  child: Icon(icon, size: size * .56, color: color),
);
Widget primary(
  String text,
  IconData icon,
  VoidCallback? tap, {
  bool secondary = false,
}) {
  final content = Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 19),
      gap(8),
      Flexible(
        child: FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1)),
      ),
    ],
  );
  return secondary
      ? OutlinedButton(onPressed: tap, child: content)
      : FilledButton(onPressed: tap, child: content);
}

Widget itemIcon(Item i) {
  if (i.spec.photos.isNotEmpty) return _Photo(i.spec.photos.first, size: 38);
  final (icon, color) = switch (i.category) {
    'Ceramics' => (Icons.layers_outlined, indigo),
    'Instruments' => (Icons.construction_outlined, const Color(0xff3375bf)),
    'Equipment' => (
      Icons.precision_manufacturing_outlined,
      const Color(0xffad6b13),
    ),
    _ => (Icons.science_outlined, teal),
  };
  return tileIcon(icon, color);
}

Widget pair(String title, String value, {bool large = false}) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  mainAxisSize: MainAxisSize.min,
  children: [
    label(title, size: 12, color: muted),
    gap(4),
    Text(value, style: txt(large ? 20 : 14, FontWeight.w700)),
  ],
);

class _Mark extends CustomPainter {
  const _Mark();
  @override
  void paint(Canvas c, Size size) {
    c.scale(size.width / 40);
    c.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 40, 40),
        const Radius.circular(11),
      ),
      Paint()..color = indigo,
    );
    void face(List<Offset> points, Color color) =>
        c.drawPath(Path()..addPolygon(points, true), Paint()..color = color);
    face(const [
      Offset(20, 6),
      Offset(34, 14),
      Offset(20, 22),
      Offset(6, 14),
    ], white);
    face(const [
      Offset(6, 17),
      Offset(18.5, 24),
      Offset(18.5, 35),
      Offset(6, 28),
    ], const Color(0xffb9d6ff));
    face(const [
      Offset(34, 17),
      Offset(21.5, 24),
      Offset(21.5, 35),
      Offset(34, 28),
    ], white);
  }

  @override
  bool shouldRepaint(_Mark old) => false;
}
