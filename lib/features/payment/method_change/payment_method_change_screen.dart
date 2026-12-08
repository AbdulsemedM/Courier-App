import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:courier_app/configuration/auth_service.dart';
import 'package:courier_app/core/theme/app_palette.dart';
import 'package:courier_app/core/utils/shipment_status_helper.dart';
import 'package:courier_app/features/add_shipment/bloc/add_shipment_bloc.dart';
import 'package:courier_app/features/add_shipment/model/payment_invoice_model.dart';
import 'package:courier_app/features/add_shipment/model/payment_method_model.dart';
import 'package:courier_app/features/add_shipment/model/payment_mode_model.dart';
import 'package:courier_app/features/payment/payment_method_policy.dart';

import 'payment_method_change_api.dart';

/// Why the change cannot be submitted, or null if it can (spec section 9).
String? methodChangeBlockReason({
  required String? shipmentStatus,
  required PaymentModeModel? newMode,
  required PaymentMethodModel? newMethod,
  required String? currentModeCode,
  required String? currentMethodCode,
  required String reason,
  required TellerStatus teller,
}) {
  if (!ShipmentStatusHelper.isAlreadyDelivered(
      shipmentStatusCode: shipmentStatus,
      shipmentStatusLabel: shipmentStatus)) {
    return 'Only delivered shipments can change payment method.';
  }
  if (newMode?.id == null) return 'Choose the new payment mode.';
  if (newMethod?.id == null) return 'Choose the new payment method.';
  final mode = (newMode!.code ?? '').trim().toUpperCase();
  final method = PaymentMethodPolicy.codeOf(newMethod!);
  if (mode == (currentModeCode ?? '').trim().toUpperCase() &&
      method == (currentMethodCode ?? '').trim().toUpperCase()) {
    return 'That is already the payment mode and method.';
  }
  if (reason.trim().isEmpty) return 'Enter the reason for the change.';
  if (mode == 'CASH' && !teller.isActive) {
    return 'Changing to CASH needs an active teller account for you.';
  }
  return null;
}

/// Changes the payment mode/method of a delivered (`DEL`) shipment, e.g. a
/// COD shipment the customer paid in cash after delivery, and shows the
/// change history.
class PaymentMethodChangeScreen extends StatefulWidget {
  const PaymentMethodChangeScreen({super.key, required this.awb});

  final String awb;

  @override
  State<PaymentMethodChangeScreen> createState() =>
      _PaymentMethodChangeScreenState();
}

class _PaymentMethodChangeScreenState extends State<PaymentMethodChangeScreen> {
  final _api = PaymentMethodChangeApi();
  final _reasonCtrl = TextEditingController();

  bool _loading = true;
  String? _loadError;
  PaymentInvoiceModel? _invoice;
  List<PaymentModeModel> _modes = [];
  List<PaymentMethodModel> _methods = [];
  int? _userId;
  int? _branchId;
  TellerStatus _teller = TellerStatus.none;
  String? _tellerError;
  List<PaymentMethodChange>? _history;

  PaymentModeModel? _mode;
  PaymentMethodModel? _method;
  bool _saving = false;

  /// Bumped to reset the dropdowns, which only read `initialValue` once.
  int _formGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final repo = context.read<AddShipmentBloc>().addShipmentRepository;
    try {
      final auth = AuthService();
      final results = await Future.wait<Object?>([
        repo.fetchShipmentDetails(widget.awb),
        repo.fetchPaymentModes(false),
        repo.fetchPaymentMethods(false),
        auth.getUserId(),
        auth.getBranch(),
      ]);
      final invoice = results[0] as PaymentInvoiceModel;
      final userId = int.tryParse((results[3] as String?) ?? '');
      if (invoice.id == null) throw Exception('Shipment id missing for ${widget.awb}');

      // Teller check only matters for CASH; a failure here must not block
      // other changes, so it is reported separately.
      TellerStatus teller = TellerStatus.none;
      String? tellerError;
      if (userId != null) {
        try {
          teller = await _api.tellerStatus(userId);
        } catch (e) {
          tellerError = _text(e);
        }
      }
      if (!mounted) return;
      setState(() {
        _invoice = invoice;
        _modes = (results[1] as List<PaymentModeModel>)
            .where((m) => m.id != null && (m.code ?? '').isNotEmpty)
            .toList();
        _methods = results[2] as List<PaymentMethodModel>;
        _userId = userId;
        _branchId = int.tryParse((results[4] as String?) ?? '');
        _teller = teller;
        _tellerError = tellerError;
        _loading = false;
      });
      _loadHistory();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = _text(e);
      });
    }
  }

  Future<void> _loadHistory() async {
    final id = _invoice?.id;
    if (id == null) return;
    try {
      final h = await _api.history(id);
      if (mounted) setState(() => _history = h);
    } catch (_) {
      if (mounted) setState(() => _history = const []);
    }
  }

  /// No DELIVERY; no CASH at cash-disabled branches.
  List<PaymentMethodModel> get _selectableMethods => _methods
      .where((m) =>
          m.id != null &&
          PaymentMethodPolicy.isSelectable(PaymentMethodPolicy.codeOf(m),
              branchId: _branchId))
      .toList();

  PaymentMethodModel? get _cashMethod {
    for (final m in _methods) {
      if (m.id != null && PaymentMethodPolicy.codeOf(m) == 'CASH') return m;
    }
    return null;
  }

  void _selectMode(PaymentModeModel? mode) {
    setState(() {
      _mode = mode;
      // COD / CREDIT carry the CASH method as placeholder (spec 4.2).
      _method = mode == null || mode.isCash ? null : _cashMethod;
    });
  }

  String? get _blockReason => methodChangeBlockReason(
        shipmentStatus: _invoice?.shipmentStatus,
        newMode: _mode,
        newMethod: _method,
        currentModeCode: _invoice?.paymentMode,
        currentMethodCode: _invoice?.paymentMethod,
        reason: _reasonCtrl.text,
        teller: _teller,
      );

  Future<void> _submit() async {
    if (_blockReason != null || _userId == null) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      final msg = await _api.change(
        shipmentId: _invoice!.id!,
        newPaymentMethodId: _method!.id!,
        newPaymentModeId: _mode!.id!,
        changedBy: _userId!,
        reason: _reasonCtrl.text.trim(),
        tellerId: _mode!.isCash ? _teller.tellerId : null,
      );
      messenger.showSnackBar(SnackBar(content: Text(msg)));
      if (!mounted) return;
      setState(() {
        _mode = null;
        _method = null;
        _reasonCtrl.clear();
        _formGeneration++;
      });
      _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text(_text(e)), backgroundColor: BrandColors.danger));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static String _text(Object e) {
    final t = e.toString();
    return t.startsWith('Exception: ') ? t.substring(11) : t;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.palette.background,
      appBar: AppBar(
        title: const Text('Change Payment Method',
            style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: context.palette.appBarBackground,
        elevation: 0,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_loadError!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        ElevatedButton(
                            onPressed: _load, child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _buildCurrent(),
                    const SizedBox(height: 16),
                    _buildForm(),
                    const SizedBox(height: 24),
                    _buildHistory(),
                  ],
                ),
    );
  }

  Widget _buildCurrent() {
    final inv = _invoice!;
    return Card(
      color: context.palette.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.awb,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Status: ${inv.shipmentStatus ?? '—'}'),
            Text('Current mode: ${inv.paymentMode ?? '—'}'),
            Text('Current method: ${inv.paymentMethod ?? '—'}'),
            Text('Payment status: ${inv.paymentStatus ?? '—'}'),
          ],
        ),
      ),
    );
  }

  Widget _buildForm() {
    final isCashMode = _mode?.isCash ?? false;
    final block = _blockReason;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<int>(
          key: ValueKey('mode-$_formGeneration'),
          initialValue: _mode?.id,
          isExpanded: true,
          hint: const Text('New payment mode'),
          decoration: const InputDecoration(
              labelText: 'New payment mode', border: OutlineInputBorder()),
          items: [
            for (final m in _modes)
              DropdownMenuItem(value: m.id, child: Text(m.code ?? '')),
          ],
          onChanged: _saving
              ? null
              : (id) => _selectMode(
                  _modes.where((m) => m.id == id).firstOrNull),
        ),
        const SizedBox(height: 12),
        if (isCashMode)
          DropdownButtonFormField<int>(
            key: ValueKey('method-$_formGeneration-${_mode?.id}'),
            initialValue: _method?.id,
            isExpanded: true,
            hint: const Text('New payment method'),
            decoration: const InputDecoration(
                labelText: 'New payment method', border: OutlineInputBorder()),
            items: [
              for (final m in _selectableMethods)
                DropdownMenuItem(value: m.id, child: Text(m.method ?? '')),
            ],
            onChanged: _saving
                ? null
                : (id) => setState(() => _method =
                    _selectableMethods.where((m) => m.id == id).firstOrNull),
          )
        else if (_mode != null)
          Text('Method: ${_method?.method ?? 'CASH (not available)'}',
              style: TextStyle(color: context.palette.textSecondary)),
        if (isCashMode) ...[
          const SizedBox(height: 8),
          Text(
            _tellerError != null
                ? 'Could not check your teller account: $_tellerError'
                : _teller.isActive
                    ? 'Teller account #${_teller.tellerId} will record this cash.'
                    : 'You have no active teller account, so you cannot change to CASH.',
            style: TextStyle(
              color: _teller.isActive
                  ? context.palette.textSecondary
                  : BrandColors.danger,
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _reasonCtrl,
          enabled: !_saving,
          maxLines: 2,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Reason',
            hintText: 'e.g. Customer paid cash after delivery',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        if (block != null && _mode != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(block,
                style: const TextStyle(color: BrandColors.danger)),
          ),
        ElevatedButton.icon(
          onPressed: block == null && !_saving ? _submit : null,
          icon: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.swap_horiz),
          label: const Text('Change payment method'),
        ),
      ],
    );
  }

  Widget _buildHistory() {
    final h = _history;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Change history',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (h == null)
          const Center(child: CircularProgressIndicator())
        else if (h.isEmpty)
          Text('No changes yet.',
              style: TextStyle(color: context.palette.textSecondary))
        else
          for (final c in h)
            Card(
              color: context.palette.surface,
              child: ListTile(
                title: Text(
                    '${c.from.isEmpty ? '?' : c.from} → ${c.to.isEmpty ? '?' : c.to}'),
                subtitle: Text([
                  if (c.reason.isNotEmpty) c.reason,
                  [c.changedBy, c.at].where((s) => s.isNotEmpty).join(' · '),
                ].where((s) => s.isNotEmpty).join('\n')),
              ),
            ),
      ],
    );
  }
}
