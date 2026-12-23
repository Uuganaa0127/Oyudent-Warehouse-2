import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'brand_reader.dart';

/// The product translator owns both preferences. The invoice reader may
/// independently use a different vision model or stay switched off.
class BrandModelControls extends StatefulWidget {
  const BrandModelControls({
    super.key,
    required this.mn,
    required this.enabled,
    required this.model,
    required this.onChanged,
    this.disabled = false,
    this.probe,
  });

  final bool mn, enabled, disabled;
  final String model;
  final void Function(bool enabled, String model) onChanged;
  final Future<Map<String, dynamic>> Function(String)? probe;

  @override
  State<BrandModelControls> createState() => _BrandModelControlsState();
}

class _BrandModelControlsState extends State<BrandModelControls> {
  String t(String en, String mn) => widget.mn ? mn : en;
  bool get available => brandSearchAvailable || widget.probe != null;
  bool get cpu => widget.model.startsWith('cpu:');
  String get selected => cpu
      ? widget.model.substring(4)
      : widget.model.isEmpty
      ? 'auto'
      : widget.model;
  Map<String, dynamic>? status;
  bool checking = false, picking = false, showPath = false;
  String? error;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    if (available) unawaited(refresh());
  }

  @override
  void didUpdateWidget(BrandModelControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (available && oldWidget.model != widget.model) unawaited(refresh());
  }

  Future<void> refresh() async {
    final request = ++generation;
    setState(() {
      checking = true;
      error = null;
    });
    try {
      final data = await (widget.probe ?? brandModelStatus)(widget.model);
      if (mounted && request == generation) setState(() => status = data);
    } catch (e) {
      if (mounted && request == generation) {
        setState(() {
          status = null;
          error = e is FormatException
              ? e.message
              : t(
                  'Could not check local models.',
                  'Дотоод загвар шалгаж чадсангүй.',
                );
        });
      }
    } finally {
      if (mounted && request == generation) setState(() => checking = false);
    }
  }

  void choose(String id, {bool? useCpu}) {
    final model = (useCpu ?? cpu) ? 'cpu:$id' : id;
    widget.onChanged(widget.enabled, model);
    if (model == widget.model) unawaited(refresh());
  }

  Future<void> pick() async {
    setState(() {
      picking = true;
      error = null;
    });
    try {
      final path = await pickBrandModel();
      if (mounted && path != null) choose(path);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is FormatException
              ? e.message
              : t(
                  'Could not read the selected model.',
                  'Сонгосон загварыг уншиж чадсангүй.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  static const muted = Color(0xff64728c),
      ink = Color(0xff19233c),
      indigo = Color(0xff554bdb),
      amber = Color(0xffa35209),
      teal = Color(0xff008978);
  static const small = TextStyle(fontSize: 12, height: 1.45, color: muted);

  String message(Map<String, dynamic> d) {
    if (d['model'] == null) {
      return t(
        'Choose an installed model or a local GGUF file.',
        'Суулгасан загвар эсвэл GGUF файл сонгоно уу.',
      );
    }
    if (d['eligible'] != true) {
      return t(
        'Requires NVIDIA RTX 3060 or better.',
        'NVIDIA RTX 3060 эсвэл түүнээс дээш карт шаардлагатай.',
      );
    }
    if (d['runtime'] != true) {
      return t(
        'llama-server.exe is missing. Install a local llama.cpp runtime.',
        'llama-server.exe олдсонгүй. llama.cpp суулгана уу.',
      );
    }
    if (d['ready'] != true) {
      if (!cpu && d['cuda'] == true) {
        return t(
          'GPU needs ${d['requiredMiB']} MiB free. Choose CPU or free video memory.',
          'GPU-д ${d['requiredMiB']} МиБ сул зай хэрэгтэй. CPU сонгох эсвэл санах ой суллана уу.',
        );
      }
      return t(
        'CUDA unavailable. Choose CPU or check your NVIDIA driver.',
        'CUDA боломжгүй. CPU сонгох эсвэл NVIDIA драйвераа шалгана уу.',
      );
    }
    if (cpu) {
      return t(
        'CPU ready · Translation may take a minute or more.',
        'CPU бэлэн · Орчуулга нэг минут эсвэл түүнээс удаан үргэлжилж болно.',
      );
    }
    return t(
      'GPU ready · Translations stay on this PC.',
      'GPU бэлэн · Орчуулгыг энэ төхөөрөмж дээр хийнэ.',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!available) {
      return Text(
        t(
          'Local models require Windows. Approved translations still work offline.',
          'Дотоод загвар Windows дээр ажиллана. Баталсан орчуулгыг офлайнаар ашиглаж болно.',
        ),
        style: small,
      );
    }
    final d = status;
    final ready = d?['ready'] == true;
    final options = <String, String>{'auto': t('Automatic', 'Автомат')};
    for (final row in (d?['models'] as List? ?? const []).whereType<Map>()) {
      options[row['id'] as String] = row['name'] as String;
    }
    if (!options.containsKey(selected)) {
      final name = selected.split(RegExp(r'[\\/]')).last;
      options[selected] = '$name · ${t("Missing", "Олдсонгүй")}';
    }
    final locked = widget.disabled || picking;
    final path = d?['location'] as String?;
    final free = d?['freeMiB'], total = d?['totalMiB'];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xfff6f8fc),
        border: Border.all(color: const Color(0xffe3e7f0)),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.memory_rounded, size: 20, color: indigo),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    t('Product AI', 'Барааны AI'),
                    style: const TextStyle(
                      color: ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                ),
                Switch(
                  key: const ValueKey('brand-model-enabled'),
                  value: widget.enabled,
                  onChanged:
                      locked ||
                          (!widget.enabled &&
                              (d?['eligible'] != true ||
                                  path == null ||
                                  d?['runtime'] != true))
                      ? null
                      : (enabled) => widget.onChanged(
                          enabled,
                          widget.model.isEmpty ? 'auto' : widget.model,
                        ),
                ),
              ],
            ),
            if (d != null && d['model'] != null)
              Text(
                d['model'],
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: ink,
                ),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: DropdownButton<String>(
                    key: const ValueKey('brand-model-select'),
                    isExpanded: true,
                    isDense: true,
                    value: selected,
                    items: [
                      for (final e in options.entries)
                        DropdownMenuItem(
                          value: e.key,
                          child: Text(
                            e.value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, color: ink),
                          ),
                        ),
                    ],
                    onChanged: locked || checking
                        ? null
                        : (id) {
                            if (id != null) choose(id);
                          },
                  ),
                ),
                IconButton(
                  tooltip: t('Refresh model status', 'Загварын төлөв шинэчлэх'),
                  onPressed: locked || checking ? null : refresh,
                  icon: const Icon(Icons.refresh_rounded, size: 19),
                ),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final processor in ['GPU', 'CPU'])
                  ChoiceChip(
                    key: ValueKey('brand-model-$processor'),
                    label: Text(processor),
                    selected: cpu == (processor == 'CPU'),
                    onSelected: locked || checking
                        ? null
                        : (v) {
                            if (v) choose(selected, useCpu: processor == 'CPU');
                          },
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (d != null) ...[
              Text(d['gpu'] ?? '', style: small),
              if (free != null && total != null)
                Text(
                  t(
                    'VRAM · $free / $total MiB free',
                    'VRAM · $free / $total МиБ сул',
                  ),
                  style: small,
                ),
            ],
            if (checking)
              Text(
                t('Checking local models…', 'Загвар шалгаж байна…'),
                style: small,
              )
            else if (d != null)
              Text(
                message(d),
                style: small.copyWith(color: ready ? teal : amber),
              ),
            if (error != null)
              Text(error!, style: small.copyWith(color: amber)),
            Wrap(
              spacing: 6,
              runSpacing: 2,
              children: [
                TextButton.icon(
                  key: const ValueKey('brand-model-pick'),
                  onPressed: locked || checking ? null : pick,
                  icon: const Icon(Icons.folder_open_outlined, size: 17),
                  label: Text(t('Choose GGUF', 'GGUF сонгох')),
                ),
                if (path != null)
                  TextButton(
                    onPressed: () => setState(() => showPath = !showPath),
                    child: Text(
                      t(
                        showPath ? 'Hide path' : 'Location',
                        showPath ? 'Нуух' : 'Байршил',
                      ),
                    ),
                  ),
              ],
            ),
            if (showPath && path != null) SelectableText(path, style: small),
            if (path == null && !checking)
              Text(
                t(
                  'Choose a trusted single-file GGUF. No copy or download is required.',
                  'Нэг файлтай, итгэмжлэгдсэн GGUF сонгоно уу. Хуулах, татах шаардлагагүй.',
                ),
                style: small,
              ),
          ],
        ),
      ),
    );
  }
}
