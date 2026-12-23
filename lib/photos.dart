part of 'main.dart';

// The OS returns original image bytes. Decode at a bounded size and retain a
// local JPEG copy so moving or removing the original doesn't break a variant.
String _jpeg(({int width, int height, Uint8List rgba}) data) {
  final bytes = data.rgba;
  for (int p = 0; p < bytes.length; p += 4) {
    // rawRgba is premultiplied. Composite transparency over white for JPEG.
    final white = 255 - bytes[p + 3];
    for (int c = 0; c < 3; c++) {
      bytes[p + c] = math.min(255, bytes[p + c] + white);
    }
    bytes[p + 3] = 255;
  }
  final image = raster.Image.fromBytes(
    width: data.width,
    height: data.height,
    bytes: bytes.buffer,
    bytesOffset: bytes.offsetInBytes,
    numChannels: 4,
  );
  return base64Encode(raster.encodeJpg(image, quality: 86));
}

Future<String> preparePhoto(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > 12 * 1024 * 1024) {
    throw const FormatException('Image too large or empty');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? d;
  ui.Codec? codec;
  ui.Image? picture;
  try {
    d = await ui.ImageDescriptor.encoded(buffer);
    if (d.width <= 0 || d.height <= 0 || d.width * d.height > 80000000) {
      throw const FormatException('Image too large');
    }
    final scale = math.min(1.0, 900 / math.max(d.width, d.height));
    codec = await d.instantiateCodec(
      targetWidth: math.max(1, (d.width * scale).round()),
      targetHeight: math.max(1, (d.height * scale).round()),
    );
    picture = (await codec.getNextFrame()).image;
    final raw = await picture.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (raw == null) throw const FormatException('Cannot read image');
    return await compute(_jpeg, (
      width: picture.width,
      height: picture.height,
      rgba: Uint8List.sublistView(raw),
    ));
  } finally {
    picture?.dispose();
    codec?.dispose();
    d?.dispose();
    buffer.dispose();
  }
}

class _Photo extends StatefulWidget {
  const _Photo(this.data, {required this.size});
  final String data;
  final double size;
  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  Uint8List? bytes;
  void decode() {
    try {
      bytes = base64Decode(widget.data);
    } on FormatException {
      bytes = null;
    }
  }

  @override
  void initState() {
    super.initState();
    decode();
  }

  @override
  void didUpdateWidget(_Photo old) {
    super.didUpdateWidget(old);
    if (old.data != widget.data) decode();
  }

  @override
  Widget build(BuildContext context) {
    const fallback = Icon(Icons.broken_image_outlined, color: muted);
    return Container(
      width: widget.size,
      height: widget.size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        border: Border.all(color: line),
        color: white,
        borderRadius: radius(10),
      ),
      child: bytes == null
          ? fallback
          : Image.memory(
              bytes!,
              fit: BoxFit.contain,
              cacheWidth: (widget.size * 2).round(),
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

void _previewPhoto(BuildContext context, String data) {
  showDialog<void>(
    context: context,
    builder: (c) => Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 720),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                maxScale: 5,
                child: Image.memory(
                  base64Decode(data),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.broken_image_outlined),
                ),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: IconButton.filledTonal(
                onPressed: () => Navigator.pop(c),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Photos extends StatefulWidget {
  const _Photos({
    required this.w,
    required this.pictures,
    required this.busyChanged,
    this.onChanged,
  });
  final Workspace w;
  final List<String> pictures;
  final ValueChanged<bool> busyChanged;
  final VoidCallback? onChanged;
  @override
  State<_Photos> createState() => _PhotoStateEditor();
}

class _PhotoStateEditor extends State<_Photos> {
  bool busy = false;
  String? error;
  String t(String e, String m) => widget.w.t(e, m);
  Future<void> select() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    widget.busyChanged(true);
    try {
      final files = await widget.w.pick();
      if (!mounted || files.isEmpty) return;
      if (files.length + widget.pictures.length > StockBook.maxPhotos) {
        error = t(
          'Keep up to 4 photos on this variant.',
          'Нэг хувилбарт 4 хүртэл зураг хадгална.',
        );
        return;
      }
      final added = <String>[];
      for (final bytes in files) {
        added.add(await preparePhoto(bytes));
        if (!mounted) return;
      }
      widget.pictures.addAll(added);
      widget.onChanged?.call();
    } catch (_) {
      error = t(
        'Choose up to 4 valid JPG, PNG or WebP files, each up to 12 MB.',
        'JPG, PNG эсвэл WebP зураг сонгоно уу. Нэг зураг 12 МБ хүртэл, нийт 4 зураг.',
      );
    } finally {
      if (mounted) {
        setState(() => busy = false);
        widget.busyChanged(false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.pictures;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: label(
                t('Variant photos', 'Хувилбарын зураг'),
                weight: FontWeight.w700,
                size: 14,
              ),
            ),
            label('${photos.length} / 4', size: 12, color: muted),
          ],
        ),
        gap(9),
        Wrap(
          spacing: 9,
          runSpacing: 8,
          children: [
            for (int n = 0; n < photos.length; n++)
              Stack(
                clipBehavior: Clip.none,
                children: [
                  InkWell(
                    borderRadius: radius(9),
                    onTap: () => _previewPhoto(context, photos[n]),
                    child: _Photo(photos[n], size: 68),
                  ),
                  Positioned(
                    top: -4,
                    right: -4,
                    child: Material(
                      shape: const CircleBorder(),
                      color: ink,
                      child: InkWell(
                        key: ValueKey('remove-photo-$n'),
                        customBorder: const CircleBorder(),
                        onTap: busy
                            ? null
                            : () => setState(() {
                                photos.removeAt(n);
                                widget.onChanged?.call();
                                error = null;
                              }),
                        child: Tooltip(
                          message: t('Remove photo', 'Зураг хасах'),
                          child: const Padding(
                            padding: EdgeInsets.all(5),
                            child: Icon(
                              Icons.close_rounded,
                              size: 14,
                              color: white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            if (photos.length < StockBook.maxPhotos)
              Material(
                color: soft,
                borderRadius: radius(10),
                child: InkWell(
                  key: const ValueKey('choose-photos'),
                  borderRadius: radius(10),
                  onTap: busy ? null : select,
                  child: SizedBox(
                    width: photos.isEmpty ? double.infinity : 68,
                    height: photos.isEmpty ? 51 : 68,
                    child: Center(
                      child: busy
                          ? const SizedBox.square(
                              dimension: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.add_photo_alternate_outlined,
                                  size: 21,
                                  color: indigo,
                                ),
                                if (photos.isEmpty) ...[
                                  gap(8),
                                  label(
                                    t(
                                      'Add photos (optional)',
                                      'Зураг нэмэх (заавал биш)',
                                    ),
                                    color: indigo,
                                    size: 13,
                                    weight: FontWeight.w700,
                                  ),
                                ],
                              ],
                            ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        gap(7),
        Text(
          error ??
              t(
                'JPG, PNG or WebP  ·  12 MB per photo',
                'JPG, PNG, WebP  ·  Нэг зураг 12 МБ хүртэл',
              ),
          style: txt(12, FontWeight.w400, error == null ? muted : red),
        ),
      ],
    );
  }
}

extension _PictureEditor on _HomeState {
  Future<void> managePhotos(Item i, {bool returnToDetail = true}) async {
    if (w.connected) return editVariant(i.spec);
    await editVariantPhotos(i.spec);
    if (mounted && returnToDetail) await detail(i);
  }

  Future<void> editVariantPhotos(Variant spec) async {
    if (w.connected) return editVariant(spec);
    final photos = spec.photos.toList();
    var busy = false;
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, refresh) => _Sheet(
          title: t('Variant photos', 'Хувилбарын зураг'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              label(
                spec.product.name,
                weight: FontWeight.w700,
                lines: 2,
                size: 16,
              ),
              gap(5),
              label('${spec.ref}  ·  ${spec.label}', color: muted, lines: 2),
              gap(18),
              _Photos(
                w: w,
                pictures: photos,
                busyChanged: (v) => refresh(() => busy = v),
              ),
              gap(16),
              Text(
                t(
                  'Photos are shared by all lots of this variant in both branches.',
                  'Энэ хувилбарын зураг хоёр салбарын бүх цувралд харагдана.',
                ),
                style: txt(13, FontWeight.w400, muted),
              ),
              gap(18),
              FilledButton(
                key: const ValueKey('save-photos'),
                onPressed: busy ? null : () => Navigator.pop(c, true),
                child: Text(t('Save photos', 'Зураг хадгалах')),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      w.book.setPhotos(spec, photos);
      w.commit();
    }
  }
}
