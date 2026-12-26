part of 'main.dart';

extension _BranchNotes on Workspace {
  String _planId(String site) => '$branchId:$site';
  void _restorePlans() {
    for (final site in locations.warehouses(branch)) {
      final id = remote?.warehouseId(site);
      final local = _plans[_planId(site)];
      final shared = remote?.layouts[id];
      // Older servers can send a drawing without supporting layout writes.
      // In that case keep the user's saved changes across refreshes.
      final saved = remote?.layoutVersions[id] == null
          ? local ?? shared
          : shared ?? local;
      if (saved is! Map<String, dynamic>) continue;
      try {
        final plan = WarehousePlan.fromJson(saved)
          ..sync(locations.shelves(branch, book, warehouse: site));
        locations._plans[branch]![site] = plan;
      } catch (_) {
        // Keep malformed local geometry out of the authoritative shelf list.
      }
    }
  }
}

class _LoadingBranch extends StatelessWidget {
  const _LoadingBranch(this.w);
  final Workspace w;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Panel(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (w.needsBranch && w.onlineError.isEmpty && !w.onlineBusy) ...[
                tileIcon(Icons.warehouse_outlined, indigo),
                gap(14),
                label(
                  w.t('Choose your branch', 'Салбараа сонгоно уу'),
                  weight: FontWeight.w700,
                  size: 18,
                  lines: 2,
                ),
                gap(12),
                for (final choice in w.branchChoices)
                  ListTile(
                    key: ValueKey('choose-branch-${choice.id}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(choice.name, style: txt(15, FontWeight.w600)),
                    subtitle: Text(
                      choice.id,
                      style: txt(12, FontWeight.w400, muted),
                    ),
                    trailing: const Icon(
                      Icons.chevron_right_rounded,
                      color: indigo,
                    ),
                    onTap: () => w.chooseBranch(choice.branch, id: choice.id),
                  ),
              ] else if (w.onlineBusy)
                const LinearProgressIndicator()
              else
                const Icon(Icons.cloud_off_outlined, size: 30, color: muted),
              gap(16),
              Text(
                w.onlineBusy
                    ? w.t(
                        'Loading your warehouse…',
                        'Агуулахын мэдээлэл татаж байна…',
                      )
                    : w.onlineError,
                textAlign: TextAlign.center,
                style: txt(15, FontWeight.w600),
              ),
              gap(16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: w.signOut,
                    child: Text(w.t('Sign out', 'Гарах')),
                  ),
                  if (!w.onlineBusy &&
                      (!w.needsBranch || w.onlineError.isNotEmpty))
                    FilledButton.icon(
                      key: const ValueKey('retry-warehouse'),
                      onPressed: () => w.refreshOnline(),
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(w.t('Retry', 'Дахин оролдох')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SyncNotice extends StatelessWidget {
  const _SyncNotice(this.w);
  final Workspace w;

  @override
  Widget build(BuildContext context) {
    final errors = [
      if (w.onlineError.isNotEmpty) w.onlineError,
      if (w.invoiceError.isNotEmpty) w.invoiceError,
      ...?w.remote?.warnings,
    ];
    if (w.onlineBusy) return const LinearProgressIndicator();
    if (errors.isEmpty) return const SizedBox.shrink();
    return Material(
      color: const Color(0xfffff1d6),
      child: Row(
        children: [
          const SizedBox(width: 12),
          Expanded(
            child: Tooltip(
              message: errors.join('\n'),
              child: Text(
                errors.first,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: txt(13),
              ),
            ),
          ),
          TextButton(
            onPressed: () => w.refreshOnline(),
            child: Text(w.t('Retry', 'Дахин оролдох')),
          ),
        ],
      ),
    );
  }
}

/// Prevent double submissions and leave the local stock untouched on error.
Future<bool> _saveToServer(
  BuildContext context,
  Workspace w,
  Future<void> Function(WarehouseApi api, String branch) send, {
  bool refresh = true,
  ValueChanged<String>? onFailure,
}) async {
  final owner = w.session, branch = w.branch;
  try {
    await _savingOnline(context, w, (source) => send(source.api, source.scope));
    if (w.session != owner || w.branch != branch) return false;
    if (refresh) await w.refreshOnline();
    return w.session == owner && w.branch == branch;
  } on InvoiceSignInExpired {
    if (w.session == owner) w.signOut();
  } catch (e) {
    if (context.mounted && w.session == owner) {
      final message = _submissionError(w, e);
      onFailure?.call(message);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
  return false;
}

enum CountAccess {
  none,
  read,
  decide;

  static CountAccess fromUser(Map<String, dynamic> profile) {
    final roles = profile['roles'], permissions = profile['perms'];
    if (profile['roleCode'] == 'SUPER_ADMIN' ||
        (roles is List && roles.contains('SUPER_ADMIN'))) {
      return decide;
    }
    if (permissions is! List ||
        !permissions.contains('GET_API_V1_WAREHOUSE_COUNTS_REVIEW')) {
      return none;
    }
    return permissions.contains('POST_API_V1_WAREHOUSE_COUNTS_DECISION')
        ? decide
        : read;
  }
}
