import 'package:courier_app/core/theme/app_palette.dart';
import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_api.dart';
import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_models.dart';
import 'package:courier_app/features/hudhud_delivery/logic/hudhud_transfer_poller.dart';
import 'package:courier_app/features/hudhud_delivery/logic/transfer_rules.dart';
import 'package:courier_app/features/hudhud_delivery/presentation/widgets/hudhud_common.dart';
import 'package:courier_app/features/hudhud_delivery/presentation/widgets/hudhud_request_form.dart';
import 'package:flutter/material.dart';

/// Bottom sheet for one AWB's HudHud Delivery transfer: request, driver OTP
/// at pickup, delivery tracking, and return confirmation
/// (HUDHUD_DELIVERY_TRANSFER.md, "Dialog States").
class HudhudDeliverySheet extends StatefulWidget {
  const HudhudDeliverySheet({super.key, required this.awb, this.api});

  final String awb;
  final HudhudDeliveryApi? api;

  /// Opens the sheet. Resolves to true when the transfer changed, so the
  /// caller can reload its list.
  static Future<bool> show(BuildContext context, {required String awb}) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => HudhudDeliverySheet(awb: awb),
    );
    return changed ?? false;
  }

  @override
  State<HudhudDeliverySheet> createState() => _HudhudDeliverySheetState();
}

class _HudhudDeliverySheetState extends State<HudhudDeliverySheet>
    with WidgetsBindingObserver {
  late final HudhudDeliveryApi _api = widget.api ?? HudhudDeliveryApi();
  late final HudhudTransferPoller _poller = HudhudTransferPoller(
    fetch: () => _api.refresh(widget.awb),
    onUpdate: (t) {
      if (mounted && t != null) _setTransfer(t);
    },
  );

  final _otp = TextEditingController();
  final _returnCode = TextEditingController();

  bool _loading = true;
  String? _loadError;
  HudhudTransfer? _transfer;

  // Request-form inputs, loaded only when a request can be made.
  bool _formDataLoaded = false;
  Coverage? _coverage;
  String? _coverageError;
  ShipmentPrefill? _prefill;
  List<BundleCandidate> _candidates = const [];

  bool _busy = false;
  HudhudError? _actionError;
  String? _notice;
  bool _returnLocked = false;
  bool _changed = false;

  TransferStep get _step => stepFor(_transfer);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poller.stop();
    _otp.dispose();
    _returnCode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _poller.resume();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _poller.pause();
    }
  }

  // ---- Data --------------------------------------------------------------

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final t = await _api.getTransfer(widget.awb);
      if (!mounted) return;
      _transfer = t;
      if (stepFor(t) == TransferStep.request) await _loadFormData();
      if (!mounted) return;
      setState(() => _loading = false);
      _syncPoller();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = HudhudError.from(e).message;
      });
    }
  }

  Future<void> _loadFormData() async {
    if (_formDataLoaded) return;
    final awb = widget.awb;
    await Future.wait([
      _api.coverage(awb).then((c) => _coverage = c).catchError((Object e) {
        _coverageError = HudhudError.from(e).message;
        return const Coverage(deliverable: true);
      }),
      _api
          .shipmentPrefill(awb)
          .then<void>((p) => _prefill = p)
          .catchError((Object _) {}),
      _api
          .bundleCandidates(awb)
          .then<void>((c) => _candidates = c.where((x) => x.awb != awb).toList())
          .catchError((Object _) {}),
    ]);
    _formDataLoaded = true;
  }

  void _setTransfer(HudhudTransfer? t) {
    final before = _transfer;
    if (before?.status != t?.status || before?.id != t?.id) _changed = true;
    setState(() => _transfer = t);
    _syncPoller();
  }

  void _syncPoller() {
    if (shouldPoll(_step)) {
      if (!_poller.isRunning) _poller.start();
    } else {
      _poller.stop();
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _notice = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _actionError = HudhudError.from(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---- Actions -----------------------------------------------------------

  Future<void> _onCreated(HudhudTransfer? t, String message) async {
    _changed = true;
    final fresh = t ?? await _api.getTransfer(widget.awb).catchError((_) => null);
    if (!mounted) return;
    _notice = message;
    _setTransfer(fresh ??
        HudhudTransfer(awb: widget.awb, status: 'REQUESTED'));
  }

  Future<void> _refresh() => _run(() async {
        final t = await _api.refresh(widget.awb);
        if (mounted) _setTransfer(t ?? await _api.getTransfer(widget.awb));
      });

  Future<void> _confirmOtp() async {
    final otp = _otp.text.trim();
    if (!isSixDigitCode(otp)) {
      setState(() => _actionError =
          const HudhudError(message: 'Enter the 6-digit code from the rider\'s app'));
      return;
    }
    await _run(() async {
      try {
        final t = await _api.confirmHandoff(widget.awb, otp);
        if (!mounted) return;
        _otp.clear();
        _notice = 'Driver OTP validated. The parcel can go with the rider.';
        _setTransfer(t ?? await _api.getTransfer(widget.awb));
      } catch (e) {
        final err = HudhudError.from(e);
        if (err.code == HudhudError.handoffAlreadyConfirmed) {
          _otp.clear();
          _notice = 'This handoff was already confirmed.';
          final t = await _api.refresh(widget.awb);
          if (mounted) _setTransfer(t ?? await _api.getTransfer(widget.awb));
          return;
        }
        rethrow;
      }
    });
  }

  Future<void> _confirmReturn() async {
    final code = _returnCode.text.trim();
    if (!isSixDigitCode(code)) {
      setState(() => _actionError =
          const HudhudError(message: 'Enter the 6-digit return code from the rider\'s SMS'));
      return;
    }
    await _run(() async {
      try {
        final t = await _api.confirmReturn(widget.awb, code);
        if (!mounted) return;
        _returnCode.clear();
        _notice = 'Return confirmed. The parcel is back in branch custody.';
        _formDataLoaded = false;
        final fresh = t ?? await _api.getTransfer(widget.awb);
        if (stepFor(fresh) == TransferStep.request) await _loadFormData();
        if (mounted) _setTransfer(fresh);
      } catch (e) {
        final err = HudhudError.from(e);
        if (err.locked && mounted) setState(() => _returnLocked = true);
        rethrow;
      }
    });
  }

  Future<void> _cancelRecreate() async {
    final reason = await _askReason();
    if (reason == null || !mounted) return;
    await _run(() async {
      final t = await _api.cancelRecreate(widget.awb, reason);
      if (!mounted) return;
      _otp.clear();
      _notice = 'Request cancelled and sent again.';
      _changed = true;
      _setTransfer(t ?? await _api.getTransfer(widget.awb));
    });
  }

  Future<String?> _askReason() {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel & re-create'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Reason',
            hintText: 'e.g. Incorrect COD amount',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Back'),
          ),
          TextButton(
            onPressed: () {
              final text = controller.text.trim();
              if (text.isNotEmpty) Navigator.pop(ctx, text);
            },
            child: const Text('Cancel & re-create'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  // ---- UI ----------------------------------------------------------------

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
          maxHeight: MediaQuery.of(context).size.height * 0.92,
        ),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _header(p),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  20,
                  4,
                  20,
                  MediaQuery.of(context).viewInsets.bottom + 24,
                ),
                child: _body(p),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(AppPalette p) {
    final t = _transfer;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
      child: Row(
        children: [
          Icon(Icons.two_wheeler, color: p.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'HudHud Delivery',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                Text(
                  [
                    'AWB ${widget.awb}',
                    if (t?.trackingNumber != null) t!.trackingNumber!,
                    if (t != null) t.status,
                  ].join(' · '),
                  style: TextStyle(color: p.textSecondary, fontSize: 13),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(_changed),
          ),
        ],
      ),
    );
  }

  Widget _body(AppPalette p) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_loadError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HudhudBanner(tone: HudhudTone.danger, text: _loadError!),
          const SizedBox(height: 16),
          HudhudPrimaryButton(label: 'Try again', onPressed: _load),
        ],
      );
    }

    final children = <Widget>[
      if (_notice != null) ...[
        HudhudBanner(tone: HudhudTone.success, text: _notice!),
        const SizedBox(height: 12),
      ],
      switch (_step) {
        TransferStep.request => HudhudRequestForm(
            key: ValueKey('form-${_transfer?.id}'),
            api: _api,
            awb: widget.awb,
            coverage: _coverage,
            coverageError: _coverageError,
            prefill: _prefill,
            candidates: _candidates,
            previous: _transfer,
            onCreated: _onCreated,
          ),
        TransferStep.awaitingRider => _awaitingRider(p),
        TransferStep.inTransit => _inTransit(p),
        TransferStep.returnPending => _returnPending(p),
        TransferStep.delivered => _delivered(p),
        TransferStep.cancelled => _cancelled(p),
        TransferStep.unknown => _unknown(p),
      },
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _errorBox() => _actionError == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 12),
          child: HudhudBanner(
            tone: HudhudTone.danger,
            text: hudhudErrorText(_actionError!),
          ),
        );

  Widget _paymentSummary(HudhudTransfer t, {required bool atHandoff}) {
    final cod = t.codAmount ?? 0;
    return HudhudSection(
      title: 'PAYMENT',
      children: [
        HudhudSummaryRow(label: 'COD', value: formatEtb(cod)),
        HudhudSummaryRow(label: 'Delivery fee', value: formatEtb(t.deliveryFee)),
        const Divider(),
        HudhudSummaryRow(
          label: 'Total due from customer',
          value: formatEtb(t.total),
          emphasis: true,
        ),
        if (atHandoff && cod > 0) ...[
          const SizedBox(height: 8),
          HudhudBanner(
            tone: HudhudTone.warning,
            icon: Icons.payments_outlined,
            text: 'Collect ${formatEtb(cod)} COD from the rider before '
                'validating the OTP.',
          ),
        ],
      ],
    );
  }

  Widget _awaitingRider(AppPalette p) {
    final t = _transfer!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HudhudRiderCard(transfer: t),
        if (t.bundleId != null) ...[
          const SizedBox(height: 8),
          Text(
            'Part of bundle ${t.bundleId}. Validate each AWB\'s OTP separately.',
            style: TextStyle(color: p.textSecondary, fontSize: 12),
          ),
        ],
        const SizedBox(height: 12),
        _paymentSummary(t, atHandoff: true),
        const SizedBox(height: 16),
        Text(
          'Driver at pickup',
          style: TextStyle(fontWeight: FontWeight.w600, color: p.textPrimary),
        ),
        const SizedBox(height: 4),
        Text(
          'Read the 6-digit code from the rider\'s HudHud Delivery app. '
          'The rider must be here in person; never accept a code over the '
          'phone or by message.',
          style: TextStyle(color: p.textSecondary, fontSize: 13),
        ),
        const SizedBox(height: 10),
        HudhudCodeField(
          controller: _otp,
          label: 'Driver OTP',
          onSubmitted: _confirmOtp,
        ),
        _errorBox(),
        const SizedBox(height: 12),
        HudhudPrimaryButton(
          label: 'Validate driver OTP',
          busy: _busy,
          onPressed: _confirmOtp,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextButton.icon(
                onPressed: _busy ? null : _refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh'),
              ),
            ),
            Expanded(
              child: TextButton.icon(
                onPressed: _busy ? null : _cancelRecreate,
                icon: Icon(Icons.restart_alt, color: p.danger),
                label: Text('Cancel & re-create', style: TextStyle(color: p.danger)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _inTransit(AppPalette p) {
    final t = _transfer!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const HudhudBanner(
          tone: HudhudTone.info,
          icon: Icons.local_shipping_outlined,
          title: 'Driver handoff confirmed',
          text: 'The rider is delivering the parcel. This updates every 30 '
              'seconds; the shipment moves to Delivered when HudHud Delivery '
              'confirms.',
        ),
        const SizedBox(height: 12),
        HudhudRiderCard(transfer: t),
        const SizedBox(height: 12),
        _paymentSummary(t, atHandoff: false),
        _errorBox(),
        const SizedBox(height: 16),
        HudhudPrimaryButton(
          label: 'Refresh delivery status',
          busy: _busy,
          onPressed: _refresh,
        ),
      ],
    );
  }

  Widget _returnPending(AppPalette p) {
    final t = _transfer!;
    final failed = t.status == 'FAILED';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HudhudBanner(
          tone: HudhudTone.warning,
          title: failed
              ? 'HudHud Delivery could not deliver this parcel'
              : 'Returned by the rider, awaiting your confirmation',
          text: [
            if (t.failureReason != null) 'Reason: ${_humanize(t.failureReason!)}.',
            failed
                ? 'The rider is bringing it back to the branch.'
                : 'The branch does not have custody until you confirm.',
          ].join(' '),
        ),
        const SizedBox(height: 12),
        HudhudRiderCard(transfer: t),
        const SizedBox(height: 16),
        Text(
          'Confirm return',
          style: TextStyle(fontWeight: FontWeight.w600, color: p.textPrimary),
        ),
        const SizedBox(height: 4),
        Text(
          'With the rider at the counter: check the parcel and the AWB, ask '
          'for the 6-digit return code from their SMS, and read it back to '
          'them. Never accept a code over the phone.',
          style: TextStyle(color: p.textSecondary, fontSize: 13),
        ),
        const SizedBox(height: 10),
        HudhudCodeField(
          controller: _returnCode,
          label: 'Return code',
          enabled: !_returnLocked,
          onSubmitted: _confirmReturn,
        ),
        if (_returnLocked) ...[
          const SizedBox(height: 12),
          const HudhudBanner(
            tone: HudhudTone.danger,
            icon: Icons.lock_outline,
            title: 'Locked after too many wrong codes',
            text: 'Call HudHud Delivery support to verify the return.',
          ),
        ] else
          _errorBox(),
        const SizedBox(height: 12),
        HudhudPrimaryButton(
          label: 'Confirm return',
          busy: _busy,
          onPressed: _returnLocked ? null : _confirmReturn,
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: _busy ? null : _refresh,
          icon: const Icon(Icons.refresh),
          label: const Text('Refresh'),
        ),
      ],
    );
  }

  Widget _delivered(AppPalette p) {
    final t = _transfer!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HudhudBanner(
          tone: HudhudTone.success,
          title: 'Delivered',
          text: 'HudHud Delivery completed; the shipment moved to Delivered'
              '${t.deliveredAt != null ? ' (${t.deliveredAt})' : ''}.',
        ),
        const SizedBox(height: 16),
        HudhudPrimaryButton(
          label: 'Close',
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }

  Widget _cancelled(AppPalette p) {
    final t = _transfer!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HudhudBanner(
          tone: HudhudTone.danger,
          title: 'Cancelled by HudHud Delivery',
          text: '${t.cancelReason != null ? 'Reason: ${t.cancelReason}. ' : ''}'
              'The parcel is still at the branch. Cancel & re-create sends a '
              'new request with the same details.',
        ),
        _errorBox(),
        const SizedBox(height: 16),
        HudhudPrimaryButton(
          label: 'Cancel & re-create',
          busy: _busy,
          onPressed: _cancelRecreate,
        ),
      ],
    );
  }

  Widget _unknown(AppPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HudhudBanner(
          tone: HudhudTone.info,
          text: 'Transfer status: ${_transfer!.status}',
        ),
        _errorBox(),
        const SizedBox(height: 16),
        HudhudPrimaryButton(label: 'Refresh', busy: _busy, onPressed: _refresh),
      ],
    );
  }

  static String _humanize(String code) {
    final s = code.replaceAll('_', ' ').toLowerCase();
    return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  }
}
