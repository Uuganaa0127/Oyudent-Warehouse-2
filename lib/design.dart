part of 'main.dart';

// The desktop app has one MaterialApp per isolate. Select its palette before
// building the routes, including overlays and custom painters.
bool _night = false;
const navy = Color(0xff101f38),
    onNavy = Color(0xffdce6f8),
    onNavyMuted = Color(0xffa1b6d4),
    white = Colors.white,
    cobalt = Color(0xff2459dc);
Color get ink => _night ? const Color(0xffedf4ff) : const Color(0xff11243e);
Color get muted => _night ? const Color(0xffb0c2da) : const Color(0xff51647c);
Color get workspaceSilver =>
    _night ? const Color(0xff0d182a) : const Color(0xffe9eef5);
Color get paper => _night ? const Color(0xff223655) : const Color(0xffe3eaf3);
Color get lightSilver =>
    _night ? const Color(0xff1c2e48) : const Color(0xfff3f6fa);
Color get cardSurface => _night ? const Color(0xff16273e) : white;
Color get line => _night ? const Color(0xff344c68) : const Color(0xffd1dbe8);
Color get panelEdge =>
    _night ? const Color(0xff3b526e) : const Color(0xffc1cede);
Color get controlEdge =>
    _night ? const Color(0xff67819c) : const Color(0xff9daec3);
Color get indigo => _night ? const Color(0xff95bcff) : cobalt;
Color get soft => _night ? const Color(0xff23436c) : const Color(0xffe7efff);
Color get teal => _night ? const Color(0xff58deca) : const Color(0xff00796e);
Color get amber => _night ? const Color(0xffffbb68) : const Color(0xffab5206);
Color get red => _night ? const Color(0xffff8f9d) : const Color(0xffc02d48);
final nf = NumberFormat('#,##0', 'en_US');
String cash(int n) => '${nf.format(n)} MNT';
String qtySigned(int n) => '${n > 0 ? '+' : ''}${nf.format(n)}';
String date(DateTime? d) =>
    d == null ? '—' : DateFormat('yyyy-MM-dd').format(d);
bool soon(Item i) => i.qty > 0 && i.expiring(DateTime.now());
bool expired(Item i) =>
    i.expiry?.isBefore(DateUtils.dateOnly(DateTime.now())) ?? false;
bool flagged(Item i, [int? limit]) => i.qty <= (limit ?? i.minimum) || soon(i);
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
  Color? color,
]) => TextStyle(
  fontFamily: 'Warehouse',
  fontSize: size,
  fontWeight: weight,
  color: color ?? ink,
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
  Color? color,
  int lines = 1,
}) => Text(
  s,
  style: txt(size, weight, color),
  maxLines: lines,
  overflow: TextOverflow.ellipsis,
);
Widget gap(double size) => SizedBox(height: size, width: size);
ThemeData appTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: cobalt,
        brightness: _night ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: indigo,
        surface: cardSurface,
        onSurface: ink,
        surfaceContainerLow: lightSilver,
        surfaceContainer: paper,
        surfaceContainerHigh: workspaceSilver,
        outline: controlEdge,
        outlineVariant: line,
        secondary: teal,
        error: red,
      );
  final shape = RoundedRectangleBorder(borderRadius: radius(10));
  final outline = OutlineInputBorder(
    borderRadius: radius(10),
    borderSide: BorderSide(color: controlEdge),
  );
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Warehouse',
    scaffoldBackgroundColor: workspaceSilver,
    dividerColor: line,
    splashFactory: InkRipple.splashFactory,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        backgroundColor: cobalt,
        foregroundColor: white,
        minimumSize: const Size(42, 44),
        padding: const EdgeInsets.symmetric(horizontal: 17),
        textStyle: txt(14, FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        side: BorderSide(color: panelEdge),
        backgroundColor: cardSurface,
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
      fillColor: cardSurface,
      border: outline,
      enabledBorder: outline,
      focusedBorder: outline.copyWith(
        borderSide: BorderSide(color: indigo, width: 1.5),
      ),
      hintStyle: txt(14, FontWeight.w400, muted),
      labelStyle: txt(14, FontWeight.w500, muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: cardSurface,
      surfaceTintColor: cardSurface,
      elevation: 5,
      shape: shape,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cardSurface,
      surfaceTintColor: cardSurface,
      shape: RoundedRectangleBorder(borderRadius: radius(20)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: navy,
      behavior: SnackBarBehavior.floating,
      shape: shape,
    ),
  );
}

class Panel extends StatelessWidget {
  const Panel(
    this.child, {
    super.key,
    this.onTap,
    this.pad = 20,
    this.corners = const BorderRadius.all(Radius.circular(14)),
    this.background,
  });
  final Widget child;
  final VoidCallback? onTap;
  final double pad;
  final BorderRadius corners;
  final Color? background;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      borderRadius: corners,
      boxShadow: const [
        BoxShadow(
          color: Color(0x0e233c61),
          offset: Offset(0, 3),
          blurRadius: 10,
        ),
      ],
    ),
    child: Material(
      color: background ?? cardSurface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: background ?? panelEdge),
        borderRadius: corners,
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

Widget branchMark(Branch branch) {
  final centech = branch == Branch.centech;
  return Container(
    width: 24,
    height: 24,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: centech ? const Color(0xff00796e) : cobalt,
      borderRadius: radius(7),
    ),
    child: label(
      centech ? 'C' : 'O',
      size: 14,
      weight: FontWeight.w900,
      color: white,
    ),
  );
}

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
      Paint()..color = cobalt,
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

void _warehouseSuccess(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        key: const ValueKey('warehouse-success'),
        behavior: SnackBarBehavior.floating,
        width: math.min(390.0, MediaQuery.sizeOf(context).width - 32),
        backgroundColor: teal,
        duration: const Duration(seconds: 2),
        content: Row(
          children: [
            const Icon(Icons.check_circle_outline, color: white, size: 18),
            gap(8),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
}
