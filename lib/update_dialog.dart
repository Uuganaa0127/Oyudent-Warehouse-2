part of 'main.dart';

class _UpdateButton extends StatelessWidget {
  const _UpdateButton(
    this.w, {
    this.login = false,
    this.rail = false,
    this.disabled = false,
  });
  final Workspace w;
  final bool login, rail, disabled;

  @override
  Widget build(BuildContext context) {
    final updates = w.updates!;
    final t = w.t;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final version = updates.release?.version;
        final caption = version == null
            ? t('Check for updates', 'Шинэчлэлт шалгах')
            : t('Update to $version', '$version руу шинэчлэх');
        void show() {
          if (!updates.busy && updates.release == null) {
            unawaited(updates.check());
          }
          showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (_) => _UpdateDialog(w),
          );
        }

        if (login) {
          return TextButton.icon(
            key: const ValueKey('warehouse-update'),
            icon: Icon(
              version == null
                  ? Icons.system_update_alt_rounded
                  : Icons.download_rounded,
              size: 18,
            ),
            onPressed: disabled ? null : show,
            label: Text(caption),
          );
        }
        return IconButton(
          key: const ValueKey('warehouse-update'),
          tooltip: caption,
          onPressed: show,
          icon: Badge(
            isLabelVisible: version != null,
            backgroundColor: const Color(0xff65e5be),
            child: rail && version == null
                ? const CustomPaint(size: Size.square(32), painter: _Mark())
                : Icon(
                    Icons.system_update_alt_rounded,
                    size: 21,
                    color: version == null ? onNavyMuted : white,
                  ),
          ),
        );
      },
    );
  }
}

class _UpdateDialog extends StatelessWidget {
  const _UpdateDialog(this.w);
  final Workspace w;

  @override
  Widget build(BuildContext context) {
    final updates = w.updates!;
    final t = w.t;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final next = updates.release;
        final phase = updates.phase;
        final active = updates.busy && phase != UpdatePhase.checking;
        final canInstall =
            next != null &&
            !updates.busy &&
            phase != UpdatePhase.invalid &&
            phase != UpdatePhase.offline;
        final message = switch (phase) {
          UpdatePhase.idle || UpdatePhase.checking => t(
            'Checking for updates…',
            'Шинэчлэлт шалгаж байна…',
          ),
          UpdatePhase.current => t(
            'Warehouse is up to date.',
            'Хамгийн сүүлийн хувилбарыг ашиглаж байна.',
          ),
          UpdatePhase.available => t(
            'Finish your work first. Warehouse will check the download, save drafts and restart. Your data and local AI stay on this PC.',
            'Ажлаа дуусгаад шинэчилнэ үү. Татсан файлыг шалгаж, нооргийг хадгалаад програмыг дахин нээнэ. Өгөгдөл болон дотоод AI хэвээр үлдэнэ.',
          ),
          UpdatePhase.downloading => t('Downloading…', 'Татаж байна…'),
          UpdatePhase.verifying => t(
            'Checking the installer and saving drafts…',
            'Суулгацыг шалгаж, нооргийг хадгалж байна…',
          ),
          UpdatePhase.restarting => t(
            'Opening setup. Close Warehouse if it stays open.',
            'Суулгацыг нээж байна. Програм хаагдахгүй бол өөрөө хаана уу.',
          ),
          UpdatePhase.blocked => t(
            'Update paused. Finish syncing and check pending receipts, transfers and unsaved drafts before retrying.',
            'Шинэчлэл түр зогслоо. Синкийг дуусгаж, хүлээгдэж буй падаан, шилжүүлэг, хадгалаагүй нооргоо шалгаад дахин оролдоно уу.',
          ),
          UpdatePhase.offline => t(
            'Could not reach GitHub. Check your connection or try later. You can keep working.',
            'GitHub-тэй холбогдож чадсангүй. Холболтоо шалгаад дахин оролдоно уу. Ажлаа үргэлжлүүлж болно.',
          ),
          UpdatePhase.invalid => t(
            'The release or installer could not be verified. Nothing was installed.',
            'Шинэ хувилбар эсвэл суулгацыг баталгаажуулж чадсангүй. Шинэчлэл хийгдээгүй.',
          ),
          UpdatePhase.failed => t(
            'Could not download or open setup. Check your connection and free disk space.',
            'Суулгацыг татаж эсвэл нээж чадсангүй. Холболт болон дискний сул зайгаа шалгана уу.',
          ),
        };
        return PopScope(
          canPop: !active,
          child: AlertDialog(
            title: Text(t('Warehouse updates', 'Агуулахын шинэчлэлт')),
            scrollable: true,
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    next == null
                        ? 'Oyudent Warehouse · v${updates.version}'
                        : 'v${updates.version}  →  v${next.version}   ·   ${(next.size / 1000000).toStringAsFixed(1)} MB',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  gap(12),
                  Text(message),
                  if (updates.busy) ...[
                    gap(16),
                    LinearProgressIndicator(
                      value: phase == UpdatePhase.downloading && next != null
                          ? updates.received / next.size
                          : null,
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              if (phase == UpdatePhase.downloading)
                TextButton(
                  onPressed: updates.cancel,
                  child: Text(t('Cancel download', 'Таталтыг цуцлах')),
                ),
              if (!active)
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    next == null ? t('Close', 'Хаах') : t('Later', 'Дараа'),
                  ),
                ),
              if (canInstall)
                FilledButton.icon(
                  key: const ValueKey('warehouse-update-confirm'),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(t('Update and restart', 'Шинэчлээд дахин нээх')),
                  onPressed: () async {
                    final started = await updates.install(
                      () async =>
                          context.mounted &&
                          await w.prepareForUpdate() &&
                          context.mounted,
                    );
                    if (started) {
                      await ServicesBinding.instance.exitApplication(
                        ui.AppExitType.cancelable,
                      );
                    }
                  },
                )
              else if (!updates.busy && phase != UpdatePhase.current)
                FilledButton(
                  onPressed: updates.check,
                  child: Text(t('Retry', 'Дахин оролдох')),
                ),
            ],
          ),
        );
      },
    );
  }
}
