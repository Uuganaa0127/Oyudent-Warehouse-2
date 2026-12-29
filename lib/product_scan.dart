part of 'main.dart';

/// Returns text only. A QR payload is never interpreted as a link or command.
Future<String?> scanProductCode(
  BuildContext context,
  Workspace w, {
  bool shelf = false,
}) async {
  final session = w.session;
  final branch = w.branch;
  final site = w.branchIds[branch];
  final result = await showDialog<String>(
    context: context,
    builder: (_) => _ProductScanDialog(w, shelf: shelf),
  );
  if (!context.mounted ||
      session != w.session ||
      branch != w.branch ||
      site != w.branchIds[branch]) {
    return null;
  }
  return result;
}

class ProductScanButton extends StatefulWidget {
  const ProductScanButton({
    super.key,
    required this.w,
    required this.onCode,
    this.enabled = true,
  });

  final Workspace w;
  final ValueChanged<String> onCode;
  final bool enabled;

  @override
  State<ProductScanButton> createState() => _ProductScanButtonState();
}

class _ProductScanButtonState extends State<ProductScanButton> {
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: widget.w.t(
      'Scan QR or lot number',
      'QR эсвэл цувралын дугаар уншуулах',
    ),
    icon: const Icon(Icons.qr_code_scanner_rounded, size: 21),
    color: indigo,
    onPressed: !widget.enabled
        ? null
        : () async {
            final w = widget.w;
            final code = await scanProductCode(context, w);
            if (mounted && widget.w == w && widget.enabled && code != null) {
              widget.onCode(code);
            }
          },
  );
}

class _ProductScanDialog extends StatefulWidget {
  const _ProductScanDialog(this.w, {required this.shelf});
  final Workspace w;
  final bool shelf;

  @override
  State<_ProductScanDialog> createState() => _ProductScanDialogState();
}

class _ProductScanDialogState extends State<_ProductScanDialog> {
  final input = TextEditingController();
  final focus = FocusNode();
  ProductCamera? camera;
  String? error;
  String t(String en, String mn) => widget.w.t(en, mn);

  @override
  void dispose() {
    camera?.cancel();
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  void use(String raw) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final code = raw.trim();
    if (code.isEmpty ||
        code.length > 512 ||
        code.contains(RegExp(r'[\r\n\x00]'))) {
      setState(() => error = t('Enter a single code.', 'Нэг код оруулна уу.'));
      focus.requestFocus();
      return;
    }
    camera?.cancel();
    Navigator.pop(context, code);
  }

  Future<void> read() async {
    if (camera != null) return;
    final reader = ProductCamera();
    setState(() {
      error = null;
      camera = reader;
    });
    focus.unfocus();
    try {
      final result = await reader.read(mn: widget.w.mn);
      if (!mounted || camera != reader) return;
      if (result != null) use(result);
    } catch (_) {
      if (!mounted || camera != reader) return;
      error = t(
        'Camera unavailable or timed out. Retry or scan with a USB reader.',
        'Камер ажиллахгүй эсвэл хугацаа дууссан. Дахин оролдох буюу USB уншигч ашиглана уу.',
      );
    } finally {
      if (mounted && camera == reader) {
        setState(() => camera = null);
        if (ModalRoute.of(context)?.isCurrent == true) focus.requestFocus();
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
    scrollable: true,
    title: Text(
      widget.shelf
          ? t('Scan shelf QR', 'Тавиурын QR уншуулах')
          : t('Scan QR or lot number', 'QR эсвэл цувралын дугаар уншуулах'),
    ),
    content: SizedBox(
      width: 390,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cameraSupported) ...[
            if (camera == null)
              OutlinedButton.icon(
                key: const ValueKey('product-scan-camera'),
                onPressed: read,
                icon: Icon(Icons.photo_camera_outlined, color: indigo),
                label: Text(t('Scan with camera', 'Камераар уншуулах')),
              )
            else ...[
              const LinearProgressIndicator(),
              gap(10),
              Text(
                t(
                  'Scan in the browser, then return to Warehouse.',
                  'Хөтөч дээр кодоо уншуулаад агуулахын програм руу буцна уу.',
                ),
                style: txt(13, FontWeight.w500, muted),
              ),
            ],
            gap(16),
          ],
          Text(
            t(
              'Use a USB reader or paste the code and press Enter.',
              'USB уншигч ашиглах эсвэл кодоо оруулаад Enter дарна уу.',
            ),
            style: txt(13, FontWeight.w500, muted),
          ),
          gap(12),
          TextField(
            key: const ValueKey('product-scan-input'),
            controller: input,
            focusNode: focus,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onSubmitted: use,
            decoration: InputDecoration(
              labelText: widget.shelf
                  ? t('Shelf code or QR', 'Тавиурын код эсвэл QR')
                  : t('Lot number, QR or REF', 'Цувралын дугаар, QR, REF'),
              errorText: error,
              errorMaxLines: 5,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('product-scan-cancel'),
        onPressed: () => Navigator.pop(context),
        child: Text(t('Cancel', 'Болих')),
      ),
      FilledButton(
        key: const ValueKey('product-scan-apply'),
        onPressed: () => use(input.text),
        child: Text(t('Use code', 'Код ашиглах')),
      ),
    ],
  );
}
