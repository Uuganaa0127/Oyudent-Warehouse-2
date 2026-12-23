part of 'main.dart';

Future<bool> _confirmDiscard(BuildContext context, Workspace w) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(w.t('Discard this draft?', 'Нооргийг устгах уу?')),
        content: Text(
          w.t(
            'This clears the unsaved lines on this device. Saved products and stock stay unchanged.',
            'Энэ төхөөрөмж дээр хадгалсан нооргийг устгана. Бүртгэлтэй бараа, үлдэгдэл өөрчлөгдөхгүй.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(w.t('Keep', 'Үлдээх')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(w.t('Discard', 'Устгах')),
          ),
        ],
      ),
    ) ??
    false;

class _RestoredNotice extends StatelessWidget {
  const _RestoredNotice(this.w, this.discard);
  final Workspace w;
  final VoidCallback? discard;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 3, 4, 3),
    margin: const EdgeInsets.only(bottom: 9, top: 4),
    decoration: BoxDecoration(color: soft, borderRadius: radius(10)),
    child: Row(
      children: [
        const Icon(Icons.restore_rounded, color: indigo, size: 17),
        gap(8),
        Expanded(
          child: label(
            w.t('Draft restored', 'Нооргийг сэргээлээ'),
            color: indigo,
            size: 13,
            lines: 2,
          ),
        ),
        TextButton(
          key: const ValueKey('clear-local-draft'),
          onPressed: discard,
          child: Text(w.t('Discard draft', 'Ноорог устгах')),
        ),
      ],
    ),
  );
}
