import 'package:courier_app/core/theme/app_palette.dart';
import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_api.dart';
import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_models.dart';
import 'package:courier_app/features/hudhud_delivery/presentation/hudhud_delivery_sheet.dart';
import 'package:courier_app/features/hudhud_delivery/presentation/widgets/hudhud_common.dart';
import 'package:flutter/material.dart';

/// Parcels HudHud Delivery could not deliver that are waiting for the branch
/// to confirm the return (`GET /hudhud-delivery/returns`). Tapping one opens
/// its transfer sheet on the return-code step.
class PendingReturnsSheet extends StatefulWidget {
  const PendingReturnsSheet({super.key, this.branchId, this.api});

  final int? branchId;
  final HudhudDeliveryApi? api;

  /// Resolves to true when a transfer changed.
  static Future<bool> show(BuildContext context, {int? branchId}) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PendingReturnsSheet(branchId: branchId),
    );
    return changed ?? false;
  }

  @override
  State<PendingReturnsSheet> createState() => _PendingReturnsSheetState();
}

class _PendingReturnsSheetState extends State<PendingReturnsSheet> {
  late final HudhudDeliveryApi _api = widget.api ?? HudhudDeliveryApi();
  late Future<List<PendingReturn>> _future = _fetch();
  bool _changed = false;

  Future<List<PendingReturn>> _fetch() =>
      _api.pendingReturns(branchId: widget.branchId);

  void _reload() => setState(() => _future = _fetch());

  Future<void> _open(PendingReturn r) async {
    final changed = await HudhudDeliverySheet.show(context, awb: r.awb);
    if (!mounted) return;
    if (changed) {
      _changed = true;
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.8,
        ),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(
                children: [
                  Icon(Icons.assignment_return_outlined, color: p.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Pending HudHud returns',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    icon: const Icon(Icons.refresh),
                    onPressed: _reload,
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(_changed),
                  ),
                ],
              ),
            ),
            Flexible(
              child: FutureBuilder<List<PendingReturn>>(
                future: _future,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (snap.hasError) {
                    return Padding(
                      padding: const EdgeInsets.all(20),
                      child: HudhudBanner(
                        tone: HudhudTone.danger,
                        text: HudhudError.from(snap.error!).message,
                      ),
                    );
                  }
                  final items = snap.data ?? const [];
                  if (items.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(40),
                      child: Text(
                        'No parcels waiting for return confirmation',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.textSecondary),
                      ),
                    );
                  }
                  return ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final r = items[i];
                      return ListTile(
                        onTap: () => _open(r),
                        leading: Icon(Icons.inventory_2_outlined, color: p.warning),
                        title: Text(
                          r.awb,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        subtitle: Text(
                          [
                            if (r.status.isNotEmpty) r.status.replaceAll('_', ' '),
                            if (r.riderName != null) r.riderName!,
                            if (r.riderPhone != null) r.riderPhone!,
                            if (r.failureReason != null)
                              r.failureReason!.replaceAll('_', ' ').toLowerCase(),
                          ].join(' · '),
                          style: TextStyle(color: p.textSecondary),
                        ),
                        trailing: Icon(Icons.chevron_right, color: p.textSecondary),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
