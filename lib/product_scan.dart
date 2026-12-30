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

// Some keyboard-mode scanners end their output with Tab instead of Enter.
// Leave normal focus traversal alone for an empty field.
FocusNode _readerFocus(TextEditingController input, VoidCallback submit) =>
    FocusNode(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.tab ||
                event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter) &&
            input.text.trim().isNotEmpty) {
          submit();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    );

class _ProductScanDialogState extends State<_ProductScanDialog>
    with WidgetsBindingObserver {
  final input = TextEditingController();
  late final focus = _readerFocus(input, () => use(input.text));
  ScanDevices _devices = const ScanDevices({}, []);
  ScanCamera? _camera;
  ProductCamera? _web;
  ui.Image? _image;
  String? _warning, error;
  int _generation = 0, _modeRevision = 0;
  late bool _qrOnly = widget.shelf;
  bool _checking = false, _done = false, _native = true;
  String t(String en, String mn) => widget.w.t(en, mn);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!cameraSupported) _discover();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Permission prompts can briefly take focus during camera startup.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        (state == AppLifecycleState.inactive && _image != null)) {
      setState(_stop);
    }
  }

  void _stop() {
    _generation++;
    _checking = false;
    _web?.cancel();
    _web = null;
    final camera = _camera;
    _camera = null;
    if (camera != null) unawaited(camera.stop());
    _image?.dispose();
    _image = null;
  }

  @override
  void dispose() {
    _done = true;
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  void use(String raw) {
    if (_done || ModalRoute.isCurrentOf(context) != true) return;
    final code = raw.trim();
    if (code.isEmpty ||
        code.length > 512 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(code)) {
      setState(() => error = t('Enter a single code.', 'Нэг код оруулна уу.'));
      focus.requestFocus();
      return;
    }
    _done = true;
    _stop();
    Navigator.pop(context, code);
  }

  Future<void> _discover({bool requested = false}) async {
    _stop();
    final generation = _generation;
    setState(() {
      _checking = true;
      _warning = null;
    });
    try {
      final devices = await ScanDevices.discover();
      if (generation != _generation) return;
      setState(() {
        _devices = devices;
        _checking = false;
        if (devices.cameras.isEmpty && (requested || devices.readers.isEmpty)) {
          _warning = t(
            'No camera found. Connect a camera or use a reader.',
            'Камер олдсонгүй. Камер холбох эсвэл уншигч ашиглана уу.',
          );
        }
      });
      if (devices.cameras.isNotEmpty &&
          (requested || (devices.readers.isEmpty && input.text.isEmpty))) {
        _start(devices.cameras.keys.first);
      }
    } on MissingPluginException {
      if (generation != _generation) return;
      setState(() {
        _checking = false;
        _native = false;
      });
    } catch (e) {
      if (generation == _generation) _fail(e);
    }
  }

  void _fail(Object e) {
    _stop();
    setState(() {
      _warning = switch (e) {
        PlatformException(code: 'permission') => t(
          'Allow camera access in your privacy settings, then retry.',
          'Нууцлалын тохиргооноос камер ашиглах эрхийг зөвшөөрнө үү.',
        ),
        PlatformException(code: 'busy') => t(
          'The camera is busy. Close the other camera app.',
          'Камерыг өөр программ ашиглаж байна.',
        ),
        _ => t(
          'Check the camera connection and permissions, then retry.',
          'Камерын холболт болон эрхийг шалгаад дахин оролдоно уу.',
        ),
      };
    });
    focus.requestFocus();
  }

  Future<void> _readWeb() async {
    final reader = ProductCamera();
    setState(() {
      _warning = null;
      _web = reader;
    });
    try {
      final code = await reader.read(mn: widget.w.mn);
      if (_web != reader) return;
      if (code != null) use(code);
      if (!_done) {
        setState(() => _web = null);
        focus.requestFocus();
      }
    } catch (e) {
      if (_web == reader) _fail(e);
    }
  }

  Future<void> _start(String id) async {
    _stop();
    final camera = ScanCamera(id);
    setState(() {
      _warning = null;
      _camera = camera;
    });
    focus.requestFocus();
    try {
      await camera.start();
      String? last;
      int? lastRevision;
      final waiting = Stopwatch()..start();
      while (_camera == camera) {
        final frame = await camera.frame();
        if (_camera != camera) return;
        if (frame == null) {
          if (waiting.elapsed > const Duration(seconds: 6)) {
            throw PlatformException(code: 'disconnected');
          }
        } else {
          waiting.reset();
          final image = await frame.preview();
          if (_camera != camera) {
            image.dispose();
            return;
          }
          setState(() {
            _image?.dispose();
            _image = image;
          });
          // Agree on two frames. Never replace a partial scan from a reader.
          final revision = _modeRevision;
          final code = await frame.decode(qrOnly: _qrOnly);
          if (_camera != camera) return;
          if (code != null &&
              code == last &&
              revision == _modeRevision &&
              revision == lastRevision &&
              input.text.isEmpty &&
              mounted &&
              ModalRoute.isCurrentOf(context) == true) {
            use(code);
            return;
          }
          last = code;
          lastRevision = revision;
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    } catch (e) {
      if (_camera == camera) _fail(e);
    }
  }

  Widget _preview() => ClipRRect(
    borderRadius: radius(12),
    child: ColoredBox(
      color: const Color(0xff101e31),
      child: SizedBox(
        height: (MediaQuery.sizeOf(context).height * .33).clamp(128.0, 280.0),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_image != null) ...[
              RawImage(image: _image, fit: BoxFit.contain),
              Center(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Container(
                    margin: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: const Color(0xff73edd4),
                        width: 2,
                      ),
                      borderRadius: radius(10),
                    ),
                  ),
                ),
              ),
            ] else
              const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final cameras = _devices.cameras;
    final active = _camera?.id;
    return PopScope<String>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _done = true;
          _stop();
        }
      },
      child: AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        scrollable: true,
        title: Text(
          widget.shelf
              ? t('Scan shelf QR', 'Тавиурын QR уншуулах')
              : t('Scan QR or lot number', 'QR эсвэл цувралын дугаар уншуулах'),
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_checking) const LinearProgressIndicator(),
              if (active != null) ...[
                _preview(),
                gap(6),
                Text(
                  cameras[active]!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: txt(12, FontWeight.w500, muted),
                ),
                gap(8),
              ],
              if (cameraSupported || _native)
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (active == null && _web == null)
                      OutlinedButton.icon(
                        key: const ValueKey('product-scan-camera'),
                        onPressed: _checking
                            ? null
                            : () {
                                if (cameraSupported) {
                                  _readWeb();
                                } else if (cameras.isEmpty) {
                                  _discover(requested: true);
                                } else {
                                  _start(cameras.keys.first);
                                }
                              },
                        icon: Icon(Icons.photo_camera_outlined, color: indigo),
                        label: Text(t('Scan with camera', 'Камераар уншуулах')),
                      ),
                    if (active != null)
                      FilterChip(
                        key: const ValueKey('product-scan-qr-only'),
                        label: Text(t('QR only', 'Зөвхөн QR')),
                        selected: _qrOnly,
                        onSelected: (value) {
                          setState(() {
                            _qrOnly = value;
                            _modeRevision++;
                          });
                          focus.requestFocus();
                        },
                      ),
                    if (active != null && cameras.length > 1)
                      IconButton(
                        key: const ValueKey('product-scan-switch'),
                        tooltip: t('Switch camera', 'Камер солих'),
                        onPressed: () {
                          final ids = cameras.keys.toList();
                          _start(ids[(ids.indexOf(active) + 1) % ids.length]);
                        },
                        icon: const Icon(Icons.cameraswitch_outlined),
                      ),
                    OutlinedButton.icon(
                      key: const ValueKey('product-scan-stop'),
                      onPressed: () {
                        setState(() {
                          _stop();
                          _warning = null;
                        });
                        focus.requestFocus();
                      },
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: Text(
                        t('USB / Bluetooth reader', 'USB / Bluetooth уншигч'),
                      ),
                    ),
                  ],
                ),
              if (_warning != null) ...[
                gap(8),
                Text(_warning!, style: txt(13, FontWeight.w500, red)),
              ],
              gap(10),
              if (_devices.readers.isNotEmpty)
                Text(
                  _devices.readers.join(' · '),
                  style: txt(13, FontWeight.w600, teal),
                ),
              Text(
                t(
                  'Use a keyboard-mode reader or type a code and press Enter or Tab.',
                  'Уншигчаа гарын горимд тохируулах эсвэл кодоо оруулаад Enter эсвэл Tab дарна уу.',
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
      ),
    );
  }
}
