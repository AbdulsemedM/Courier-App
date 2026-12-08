import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:courier_app/core/theme/app_palette.dart';
import 'package:courier_app/features/add_shipment/presentation/screens/print_shipment_screen.dart';
import 'package:courier_app/features/payment/data/payment_methods_kill_switch.dart';
import 'package:courier_app/features/payment/data/payment_status_api.dart';
import 'package:courier_app/features/payment/payment_status_poller.dart';
import 'package:courier_app/providers/api_exception.dart';

import 'qpay_api.dart';
import 'qpay_models.dart';

enum _Option { qr, rtp }

/// QPay payment for one AWB (spec section 5): Scan QR, Split QR when the
/// amount exceeds the per-transfer cap or is partly paid, and
/// Request-to-Pay. Payment is confirmed by polling
/// `GET /payment/qpay/status/{awb}`; on SUCCESS it opens the printout.
///
/// The screen is bound to a single AWB for its whole life and stops every
/// timer on dispose, which is what the web's AWB guard protects against.
class QpayPaymentScreen extends StatefulWidget {
  const QpayPaymentScreen({super.key, required this.awb, this.onPaid});

  final String awb;

  /// Called on SUCCESS. Defaults to replacing this screen with the printout.
  final void Function(BuildContext context)? onPaid;

  @override
  State<QpayPaymentScreen> createState() => _QpayPaymentScreenState();
}

class _QpayPaymentScreenState extends State<QpayPaymentScreen>
    with WidgetsBindingObserver {
  static const _syncInterval = Duration(seconds: 4);
  static const _rtpWarnAfter = Duration(minutes: 2);

  final _api = QpayApi();
  final _statusApi = PaymentStatusApi();
  late final PaymentStatusPoller _poller;

  // Loaded on open.
  bool _loading = true;
  String? _loadError;
  double? _amount;
  QpaySplitPlan? _plan;
  PaymentMethodsKillSwitch _killSwitch = PaymentMethodsKillSwitch.failSafe;

  _Option? _option; // No default (spec 3.4).
  bool _busy = false;
  String? _error;
  String? _notice;

  // Polling outcome.
  bool _polling = false;
  bool _canCheckAgain = false;
  bool _rtpWarning = false;

  // QR / split.
  QpayQr? _qr;
  final List<TextEditingController> _partCtrls = [];
  Timer? _syncTimer;
  bool _backgrounded = false;
  bool _syncing = false;

  // RTP. The account number lives only in this controller: never stored
  // or logged (spec 5.3.2).
  List<RtpInstitution>? _banks;
  String? _bankCode;
  final _accountCtrl = TextEditingController();
  bool _rtpSent = false;

  bool get _splitMode => _option == _Option.qr && (_plan?.needsSplitFlow ?? false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poller = PaymentStatusPoller(
      fetch: () => _statusApi.qpayStatus(widget.awb),
      onSuccess: (_) => _onPaid(),
      onFailed: (_) => _stopped(
        _option == _Option.rtp
            ? 'The customer declined or the request failed. Send a new request or use another method.'
            : 'The QPay payment failed. Generate a new QR or use another method.',
        retryable: true,
      ),
      onTimeout: () => _stopped(
          'No confirmation after 10 minutes. Check again before starting a '
          'new payment — the customer may already have paid.'),
      onError: (e) => _stopped(_text(e)),
      onPending: (elapsed) {
        if (_option == _Option.rtp && !_rtpWarning && elapsed >= _rtpWarnAfter) {
          setState(() => _rtpWarning = true);
        }
      },
    );
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _backgrounded = true;
        _poller.pause();
        _syncTimer?.cancel();
        _syncTimer = null;
      case AppLifecycleState.resumed:
        _backgrounded = false;
        _poller.resume();
        if (_needsSync) _startSync(immediate: true);
      default:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poller.stop();
    _syncTimer?.cancel();
    for (final c in _partCtrls) {
      c.dispose();
    }
    _accountCtrl.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- loading

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final results = await Future.wait<Object?>([
        PaymentMethodsKillSwitchService().fetch(),
        _api.invoiceAmount(widget.awb),
        _api.splitPlan(widget.awb).then<QpaySplitPlan?>((p) => p,
            onError: (_) => null),
      ]);
      if (!mounted) return;
      setState(() {
        _killSwitch = results[0] as PaymentMethodsKillSwitch;
        _amount = results[1] as double;
        _plan = results[2] as QpaySplitPlan?;
        _loading = false;
      });
      if (_plan?.fullyPaid ?? false) _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = _text(e);
      });
    }
  }

  // ---------------------------------------------------------- option choice

  bool get _qrBlocked => _killSwitch.qpayQrDisabled;
  bool get _rtpBlocked =>
      _killSwitch.qpayRtpDisabled || (_plan?.partiallyPaid ?? false);

  void _choose(_Option option) {
    if (_option == option || _busy) return;
    _poller.stop();
    _syncTimer?.cancel();
    _syncTimer = null;
    setState(() {
      _option = option;
      _qr = null;
      _error = null;
      _notice = null;
      _polling = false;
      _canCheckAgain = false;
      _rtpWarning = false;
      _rtpSent = false;
    });
    if (option == _Option.qr) {
      _startQr();
    } else {
      _loadBanks();
    }
  }

  // --------------------------------------------------------------- QR flows

  Future<void> _startQr() async {
    await _run(() async {
      final plan = await _api.splitPlan(widget.awb);
      if (!mounted) return;
      setState(() => _plan = plan);
      if (plan.fullyPaid) {
        _startPolling();
      } else if (plan.needsSplitFlow) {
        _resetPartInputs(plan);
        if (plan.hasPendingPart) _startSync();
      } else {
        await _generateSingleQr();
      }
    });
  }

  Future<void> _generateSingleQr() async {
    final amount = _amount;
    if (amount == null) return;
    await _run(() async {
      try {
        final qr = await _api.generateQr(widget.awb, amount);
        if (!mounted) return;
        setState(() {
          _qr = qr;
          if (qr.previousAttemptReplaced) {
            _notice = 'Previous QPay request replaced';
          }
        });
        _startPolling();
      } on ApiException catch (e) {
        if (e.statusCode == 409) {
          // Already paid: never leave an old QR on screen; confirm status.
          setState(() {
            _qr = null;
            _notice = 'Already paid';
          });
          _startPolling();
          return;
        }
        rethrow;
      }
    });
  }

  void _resetPartInputs(QpaySplitPlan plan) {
    _disposeLater(List.of(_partCtrls));
    _partCtrls.clear();
    final amounts = plan.suggestedParts.isNotEmpty
        ? plan.suggestedParts
        : [plan.remaining];
    for (final a in amounts) {
      _partCtrls.add(TextEditingController(text: round2(a).toStringAsFixed(2)));
    }
  }

  /// Controllers may still be attached to fields in this frame.
  void _disposeLater(List<TextEditingController> ctrls) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in ctrls) {
        c.dispose();
      }
    });
  }

  List<double?> get _partAmounts =>
      _partCtrls.map((c) => double.tryParse(c.text.trim())).toList();

  Future<void> _generatePartQr(double amount) async {
    await _run(() async {
      try {
        final qr = await _api.splitQr(widget.awb, amount);
        if (!mounted) return;
        setState(() {
          _qr = qr;
          _notice =
              qr.previousAttemptReplaced ? 'Previous QPay request replaced' : null;
        });
        _startSync();
      } on ApiException catch (e) {
        if (e.statusCode == 409) {
          setState(() {
            _qr = null;
            _notice = 'Already paid';
          });
          _startSync(immediate: true);
          return;
        }
        rethrow;
      }
    });
  }

  bool get _needsSync =>
      _splitMode && (_qr != null || (_plan?.hasPendingPart ?? false));

  /// Split sync loop (spec 5.2.5): nudge QPay reconciliation, then refresh
  /// the plan, every 4 seconds while a part QR is shown or pending.
  void _startSync({bool immediate = false}) {
    _syncTimer?.cancel();
    _syncTimer = Timer(immediate ? Duration.zero : _syncInterval, _syncOnce);
  }

  Future<void> _syncOnce() async {
    if (!mounted || _syncing) return;
    _syncing = true;
    try {
      try {
        await _statusApi.qpayStatus(widget.awb);
      } catch (_) {
        // Best effort only.
      }
      final plan = await _api.splitPlan(widget.awb);
      if (!mounted) return;
      final before = _plan;
      setState(() => _plan = plan);

      if (plan.fullyPaid) {
        _syncTimer?.cancel();
        setState(() => _qr = null);
        _startPolling(); // Finalize through the normal SUCCESS handler.
        return;
      }
      if (before == null || (plan.paid - before.paid).abs() > 0.009) {
        // A part was paid: drop its QR and re-plan what is left.
        setState(() {
          _qr = null;
          _notice = 'Part paid. Remaining: ${plan.remaining.toStringAsFixed(2)} ETB';
          _resetPartInputs(plan);
        });
      }
    } catch (_) {
      // Network hiccup: try again next tick.
    } finally {
      _syncing = false;
    }
    if (mounted && _needsSync && !_backgrounded) _startSync();
  }

  // -------------------------------------------------------------------- RTP

  Future<void> _loadBanks() async {
    if (_banks != null) return;
    await _run(() async {
      final banks = await _api.rtpInstitutions();
      if (mounted) setState(() => _banks = banks);
    });
  }

  Future<void> _sendRtp() async {
    final code = _bankCode;
    if (code == null) {
      setState(() => _error = 'Choose the customer\'s bank');
      return;
    }
    if (!RtpRules.isValidAccount(_accountCtrl.text)) {
      setState(() => _error = 'Account number must be 6–20 digits');
      return;
    }
    await _run(() async {
      try {
        final replaced = await _api.rtpInitiate(
          awb: widget.awb,
          institutionCode: code,
          accountNumber: _accountCtrl.text,
        );
        if (!mounted) return;
        setState(() {
          _rtpSent = true;
          _rtpWarning = false;
          _notice = replaced
              ? 'Previous QPay request replaced'
              : 'Request sent — ask the customer to approve it in their bank app';
        });
        _startPolling();
      } on ApiException catch (e) {
        if (e.statusCode == 503) {
          // Do not poll: no request reached the customer.
          setState(() => _error =
              e.message.trim().isEmpty ? 'QPay not available' : e.message);
          return;
        }
        rethrow;
      }
    });
  }

  // ---------------------------------------------------------------- polling

  void _startPolling() {
    setState(() {
      _polling = true;
      _canCheckAgain = false;
      _error = null;
    });
    _poller.start();
  }

  void _stopped(String message, {bool retryable = false}) {
    if (!mounted) return;
    setState(() {
      _polling = false;
      _canCheckAgain = !retryable;
      _error = message;
      if (retryable) {
        _qr = null;
        _rtpSent = false;
        _rtpWarning = false;
      }
    });
  }

  void _onPaid() {
    if (!mounted) return;
    final onPaid = widget.onPaid;
    if (onPaid != null) {
      _syncTimer?.cancel();
      onPaid(context);
      return;
    }
    _syncTimer?.cancel();
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => PrintShipmentScreen(trackingNumber: widget.awb),
      ),
    );
  }

  // ---------------------------------------------------------------- helpers

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on QpayUnavailableException catch (e) {
      if (mounted) setState(() => _qr = null);
      if (mounted) setState(() => _error = e.message);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _error =
            e.statusCode == 503 ? qpayUnavailableMessage : e.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = _text(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _text(Object e) {
    final t = e.toString();
    return t.startsWith('Exception: ') ? t.substring(11) : t;
  }

  static String _etb(double v) => '${v.toStringAsFixed(2)} ETB';

  // --------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.palette.background,
      appBar: AppBar(
        title: const Text('QPay Payment',
            style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: context.palette.appBarBackground,
        elevation: 0,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? _buildLoadError()
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _buildHeader(),
                    const SizedBox(height: 16),
                    _buildOptions(),
                    if (_plan?.partiallyPaid ?? false) ...[
                      const SizedBox(height: 12),
                      _banner(
                        'Partly paid: ${_etb(_plan!.paid)} of ${_etb(_plan!.total)}. '
                        'Finish with QPay QR parts, or with eBirr for the '
                        'remaining ${_etb(_plan!.remaining)}. Cash and '
                        'Request to Pay are locked.',
                        BrandColors.warning,
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (_option == _Option.qr && !_splitMode) _buildSingleQr(),
                    if (_splitMode) _buildSplit(),
                    if (_option == _Option.rtp) _buildRtp(),
                    if (_notice != null) ...[
                      const SizedBox(height: 12),
                      _banner(_notice!, BrandColors.info),
                    ],
                    if (_rtpWarning) ...[
                      const SizedBox(height: 12),
                      _banner(
                        'Customer may have paid — waiting for bank '
                        'confirmation. Do NOT collect cash or start a new '
                        'request.',
                        BrandColors.danger,
                        bold: true,
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      _banner(_error!, BrandColors.danger),
                    ],
                    if (_polling) ...[
                      const SizedBox(height: 16),
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2)),
                          SizedBox(width: 12),
                          Text('Waiting for payment confirmation...'),
                        ],
                      ),
                    ],
                    if (_canCheckAgain) ...[
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _startPolling,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Check again'),
                      ),
                    ],
                  ],
                ),
    );
  }

  Widget _buildLoadError() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline,
                  size: 56, color: BrandColors.danger),
              const SizedBox(height: 12),
              Text(_loadError!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        ),
      );

  Widget _buildHeader() => Card(
        color: context.palette.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('AWB',
                        style: TextStyle(color: context.palette.textSecondary)),
                    Text(widget.awb,
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('Amount',
                      style: TextStyle(color: context.palette.textSecondary)),
                  Text(_etb(_amount ?? 0),
                      style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: BrandColors.purple)),
                ],
              ),
            ],
          ),
        ),
      );

  Widget _buildOptions() {
    final locked = _busy || _polling;
    Widget chip(_Option o, String label, IconData icon, bool blocked) =>
        Expanded(
          child: ChoiceChip(
            avatar: Icon(icon, size: 18),
            label: Text(label),
            selected: _option == o,
            onSelected: blocked || locked ? null : (_) => _choose(o),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            chip(_Option.qr, 'Scan QR', Icons.qr_code_2, _qrBlocked),
            const SizedBox(width: 12),
            chip(_Option.rtp, 'Request to Pay', Icons.send_to_mobile,
                _rtpBlocked),
          ],
        ),
        if (_qrBlocked || _killSwitch.qpayRtpDisabled) ...[
          const SizedBox(height: 8),
          Text(
            '${_qrBlocked && _killSwitch.qpayRtpDisabled ? 'QPay' : _qrBlocked ? 'Scan QR' : 'Request to Pay'}: ${_killSwitch.message}',
            style: TextStyle(color: context.palette.textSecondary),
          ),
        ],
      ],
    );
  }

  Widget _qrCard(QpayQr qr, double? amount) => Card(
        color: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              QrImageView(
                data: qr.payload,
                size: 240,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
                backgroundColor: Colors.white,
              ),
              const SizedBox(height: 12),
              Text('Scan with any QPay-enabled bank app',
                  style: TextStyle(color: BrandColors.neutral600)),
              if (amount != null)
                Text(_etb(amount),
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: BrandColors.purple)),
            ],
          ),
        ),
      );

  Widget _buildSingleQr() {
    if (_busy && _qr == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_qr != null) return _qrCard(_qr!, _amount);
    if (_polling) return const SizedBox.shrink();
    return ElevatedButton.icon(
      onPressed: _busy ? null : _startQr,
      icon: const Icon(Icons.qr_code_2),
      label: const Text('Generate QR'),
    );
  }

  Widget _buildSplit() {
    final plan = _plan!;
    final amounts = _partAmounts;
    final errors = QpaySplitRules.partErrors(amounts,
        maxPart: plan.maxPart, remaining: plan.remaining);
    final totalOk = QpaySplitRules.totalMatches(amounts, plan.remaining);
    final allOk = totalOk && errors.every((e) => e == null);
    final locked = _busy || _polling;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _banner(
          'This amount must be paid in parts (max ${_etb(plan.maxPart)} per '
          'transfer). Use a different amount for each part.',
          BrandColors.info,
        ),
        const SizedBox(height: 12),
        Text('Paid ${_etb(plan.paid)} · Remaining ${_etb(plan.remaining)}',
            style: const TextStyle(fontWeight: FontWeight.bold)),
        for (final p in plan.parts) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(
                p.isPaid
                    ? Icons.check_circle
                    : p.isPending
                        ? Icons.hourglass_empty
                        : Icons.radio_button_unchecked,
                size: 18,
                color: p.isPaid ? BrandColors.success : BrandColors.neutral500,
              ),
              const SizedBox(width: 8),
              Text('${_etb(p.amount)}  ${p.status}'),
            ],
          ),
        ],
        if (_qr != null) ...[
          const SizedBox(height: 12),
          _qrCard(_qr!, _qr!.amount),
        ],
        const SizedBox(height: 16),
        const Text('Parts to collect',
            style: TextStyle(fontWeight: FontWeight.bold)),
        for (var i = 0; i < _partCtrls.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _partCtrls[i],
                    enabled: !locked,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Part ${i + 1} (ETB)',
                      errorText: errors[i],
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: allOk && !locked
                      ? () => _generatePartQr(amounts[i]!)
                      : null,
                  child: const Text('QR'),
                ),
                if (_partCtrls.length > 1)
                  IconButton(
                    tooltip: 'Remove part',
                    onPressed: locked
                        ? null
                        : () => setState(
                            () => _disposeLater([_partCtrls.removeAt(i)])),
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
              ],
            ),
          ),
        if (!totalOk)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Parts must add up to ${_etb(plan.remaining)}',
              style: const TextStyle(color: BrandColors.danger),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: locked
                ? null
                : () => setState(() => _partCtrls.add(TextEditingController())),
            icon: const Icon(Icons.add),
            label: const Text('Add part'),
          ),
        ),
      ],
    );
  }

  Widget _buildRtp() {
    final banks = _banks;
    if (banks == null) {
      return _busy
          ? const Center(child: CircularProgressIndicator())
          : OutlinedButton(
              onPressed: _loadBanks, child: const Text('Load banks'));
    }
    final locked = _busy || _polling || _rtpSent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _bankCode,
          isExpanded: true,
          decoration: const InputDecoration(
              labelText: 'Customer\'s bank', border: OutlineInputBorder()),
          items: [
            for (final b in banks)
              DropdownMenuItem(value: b.code, child: Text(b.name)),
          ],
          onChanged: locked ? null : (v) => setState(() => _bankCode = v),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _accountCtrl,
          enabled: !locked,
          keyboardType: TextInputType.number,
          autocorrect: false,
          enableSuggestions: false,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(20),
          ],
          decoration: const InputDecoration(
            labelText: 'Customer\'s account number',
            helperText: '6–20 digits',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        InputDecorator(
          decoration: const InputDecoration(
              labelText: 'Amount', border: OutlineInputBorder()),
          child: Text(_etb(_amount ?? 0)),
        ),
        const SizedBox(height: 16),
        ElevatedButton.icon(
          onPressed: locked ? null : _sendRtp,
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.send),
          label: Text(_rtpSent ? 'Request sent' : 'Send payment request'),
        ),
      ],
    );
  }

  Widget _banner(String text, Color color, {bool bold = false}) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          border: Border.all(color: color.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: Color.lerp(color, Colors.black, 0.3),
            fontWeight: bold ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      );
}
