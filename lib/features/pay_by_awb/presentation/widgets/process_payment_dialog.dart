import 'package:courier_app/core/theme/app_palette.dart';
import 'package:courier_app/features/add_shipment/bloc/add_shipment_bloc.dart';
import 'package:courier_app/core/utils/ethiopian_phone_normalizer.dart';
import 'package:courier_app/features/add_shipment/model/payment_method_model.dart';
import 'package:courier_app/features/payment/data/payment_methods_kill_switch.dart';
import 'package:courier_app/features/payment/payment_method_policy.dart';
import 'package:courier_app/features/payment/qpay/qpay_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class ProcessPaymentResult {
  final String paymentMethod;
  final String payerAccount;

  const ProcessPaymentResult({
    required this.paymentMethod,
    required this.payerAccount,
  });
}

/// Wallets push a prompt to the payer's phone, so it is required.
/// CASH and QPAY need none; Pesapal takes it optionally (spec 7.1).
bool processPaymentRequiresPayerAccount(String method) {
  final m = method.trim().toUpperCase();
  return m != 'CASH' && m != 'QPAY' && m != 'PESAPAL';
}

bool processPaymentAcceptsPayerAccount(String method) {
  final m = method.trim().toUpperCase();
  return m != 'CASH' && m != 'QPAY';
}

/// Methods allowed to finish an AWB already partly paid via QPay (5.2.2).
const qpayRemainderMethods = {'QPAY', 'EBIRRCOOP', 'EBIRRKAAFI'};

/// Use `collectShipmentPayment`, which loads [userBranchId], [killSwitch]
/// and [splitPlan] and routes the result.
Future<ProcessPaymentResult?> showProcessPaymentDialog({
  required BuildContext context,
  required String awb,
  int? userBranchId,
  PaymentMethodsKillSwitch killSwitch = PaymentMethodsKillSwitch.failSafe,
  QpaySplitPlan? splitPlan,
}) {
  return showDialog<ProcessPaymentResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ProcessPaymentDialog(
      awb: awb,
      userBranchId: userBranchId,
      killSwitch: killSwitch,
      splitPlan: splitPlan,
    ),
  );
}

class ProcessPaymentDialog extends StatefulWidget {
  final String awb;
  final int? userBranchId;
  final PaymentMethodsKillSwitch killSwitch;
  final QpaySplitPlan? splitPlan;

  const ProcessPaymentDialog({
    super.key,
    required this.awb,
    this.userBranchId,
    this.killSwitch = PaymentMethodsKillSwitch.failSafe,
    this.splitPlan,
  });

  @override
  State<ProcessPaymentDialog> createState() => _ProcessPaymentDialogState();
}

class _ProcessPaymentDialogState extends State<ProcessPaymentDialog> {
  static final _palette = AppPalette.light;
  static const _accent = BrandColors.purple;
  static const _fieldFill = BrandColors.neutral100;

  final TextEditingController _payerPhoneController = TextEditingController();
  List<PaymentMethodModel> _methods = [];
  String? _selectedMethod;
  bool _requestedMethods = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensurePaymentMethods());
  }

  @override
  void dispose() {
    _payerPhoneController.dispose();
    super.dispose();
  }

  void _ensurePaymentMethods() {
    if (_requestedMethods) return;
    _requestedMethods = true;

    final bloc = context.read<AddShipmentBloc>();
    final state = bloc.state;
    if (state is FetchPaymentMethodsSuccess &&
        state.paymentMethods.isNotEmpty) {
      _applyMethods(state.paymentMethods);
      return;
    }

    bloc.add(FetchPaymentMethods(false));
  }

  bool get _partlyPaid => widget.splitPlan?.partiallyPaid ?? false;

  /// Branch policy (no DELIVERY, no CASH at cash-disabled branches) and the
  /// QPay partial-payment lock. Kill-switched methods stay, disabled.
  void _applyMethods(List<PaymentMethodModel> methods) {
    final usable = methods.where((m) {
      final code = PaymentMethodPolicy.codeOf(m);
      if (code.isEmpty || m.method == null) return false;
      if (!PaymentMethodPolicy.isSelectable(code,
          branchId: widget.userBranchId)) {
        return false;
      }
      return !_partlyPaid || qpayRemainderMethods.contains(code);
    }).toList();

    setState(() {
      _methods = usable;
      // No default selection (spec 3.4).
      if (_selectedMethod != null &&
          !usable.any((m) => m.method!.trim() == _selectedMethod)) {
        _selectedMethod = null;
      }
    });
  }

  bool _isOff(String code) => widget.killSwitch.isMethodDisabled(code);

  InputDecoration _fieldDecoration({required String label}) {
    return InputDecoration(
      labelText: label,
      labelStyle: TextStyle(
        color: _palette.textSecondary,
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      floatingLabelStyle: TextStyle(
        color: _palette.textSecondary,
        fontSize: 13,
      ),
      filled: true,
      fillColor: _fieldFill,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: _palette.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: _palette.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _accent, width: 1.5),
      ),
    );
  }

  void _onPayNow() {
    final method = _selectedMethod?.trim();
    if (method == null || method.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a payment method.')),
      );
      return;
    }

    var payerAccount = '';
    final typed = _payerPhoneController.text.trim();
    if (processPaymentRequiresPayerAccount(method) && typed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter payer phone number.')),
      );
      return;
    }
    if (processPaymentAcceptsPayerAccount(method) && typed.isNotEmpty) {
      try {
        payerAccount = EthiopianPhoneNormalizer.normalize(typed);
      } catch (e) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
        return;
      }
    }

    Navigator.of(context).pop(
      ProcessPaymentResult(
        paymentMethod: method,
        payerAccount: payerAccount,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<AddShipmentBloc, AddShipmentState>(
      listenWhen: (previous, current) =>
          current is FetchPaymentMethodsSuccess ||
          current is FetchPaymentMethodsFailure,
      listener: (context, state) {
        if (state is FetchPaymentMethodsSuccess) {
          _applyMethods(state.paymentMethods);
        } else if (state is FetchPaymentMethodsFailure) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(state.errorMessage)),
          );
        }
      },
      child: Dialog(
        backgroundColor: _palette.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Process Payment',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: _palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'AWB: ${widget.awb}',
                  style: TextStyle(
                    fontSize: 14,
                    color: _palette.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 20),
                BlocBuilder<AddShipmentBloc, AddShipmentState>(
                  buildWhen: (previous, current) =>
                      current is FetchPaymentMethodsLoading ||
                      current is FetchPaymentMethodsSuccess ||
                      current is FetchPaymentMethodsFailure,
                  builder: (context, state) {
                    if (state is FetchPaymentMethodsLoading &&
                        _methods.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: Center(
                          child: CircularProgressIndicator(color: _accent),
                        ),
                      );
                    }

                    if (_methods.isEmpty) {
                      return Text(
                        'No payment methods available.',
                        style: TextStyle(color: _palette.textSecondary),
                      );
                    }

                    final selected = _selectedMethod?.toUpperCase();
                    final showPhone = selected != null &&
                        processPaymentAcceptsPayerAccount(selected);
                    final plan = widget.splitPlan;

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DropdownButtonFormField<String>(
                          value: _selectedMethod,
                          isExpanded: true,
                          dropdownColor: _palette.surface,
                          style: TextStyle(
                            color: _palette.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                          iconEnabledColor: _palette.textSecondary,
                          decoration: _fieldDecoration(label: 'Payment Method'),
                          hint: const Text('Select a payment method'),
                          items: _methods.map((method) {
                            final code = method.method!.trim();
                            final off = _isOff(code);
                            return DropdownMenuItem<String>(
                              value: code,
                              enabled: !off,
                              child: Text(
                                off
                                    ? '$code — ${widget.killSwitch.message}'
                                    : code,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: off
                                      ? _palette.textSecondary
                                      : _palette.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            );
                          }).toList(),
                          onChanged: (value) {
                            setState(() {
                              _selectedMethod = value;
                              if (value != null &&
                                  !processPaymentAcceptsPayerAccount(
                                      value)) {
                                _payerPhoneController.clear();
                              }
                            });
                          },
                        ),
                        if (_partlyPaid && plan != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            'Partly paid via QPay (${plan.paid.toStringAsFixed(2)} of '
                            '${plan.total.toStringAsFixed(2)} ETB). Finish with QPay QR '
                            'parts or eBirr.'
                            '${selected != null && selected.startsWith('EBIRR') ? ' eBirr will request only ${plan.remaining.toStringAsFixed(2)} ETB.' : ''}',
                            style: const TextStyle(
                              color: BrandColors.warningDeep,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        if (showPhone) ...[
                          const SizedBox(height: 16),
                          TextField(
                            controller: _payerPhoneController,
                            keyboardType: TextInputType.phone,
                            style: TextStyle(
                              color: _palette.textPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                            decoration: _fieldDecoration(
                              label: processPaymentRequiresPayerAccount(
                                      selected)
                                  ? 'Payer phone number'
                                  : 'Payer phone number (optional)',
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: TextButton.styleFrom(
                        foregroundColor: _accent,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: _methods.isEmpty ? null : _onPayNow,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _accent,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: _palette.border,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      child: const Text(
                        'Pay Now',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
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
}
