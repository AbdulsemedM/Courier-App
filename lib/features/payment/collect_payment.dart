import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:courier_app/configuration/auth_service.dart';
import 'package:courier_app/core/utils/shipment_status_helper.dart';
import 'package:courier_app/features/add_shipment/bloc/add_shipment_bloc.dart';
import 'package:courier_app/features/add_shipment/model/payment_invoice_model.dart';
import 'package:courier_app/features/add_shipment/presentation/screens/payment_waiting_screen.dart';
import 'package:courier_app/features/pay_by_awb/presentation/widgets/process_payment_dialog.dart';

import 'data/payment_initiate_api.dart';
import 'data/payment_methods_kill_switch.dart';
import 'pesapal/pesapal_payment_screen.dart';
import 'qpay/qpay_api.dart';
import 'qpay/qpay_models.dart';
import 'qpay/qpay_payment_screen.dart';

class CollectPaymentResult {
  const CollectPaymentResult({required this.paid, this.isCod = false});

  static const notPaid = CollectPaymentResult(paid: false);

  /// Payment reached SUCCESS (or CASH was accepted).
  final bool paid;

  /// The shipment is Cash on Delivery: once paid, the caller should go on
  /// to the Deliver workflow (spec 8.2) rather than the printout.
  final bool isCod;
}

/// Collects payment for an existing shipment (PAR at origin, or COD at the
/// destination branch), from any Pay button.
///
/// Loads the invoice, user branch, kill-switch and QPay split plan; applies
/// the eligibility rules; asks for the method; then runs the matching flow:
/// CASH → `/payment/initiate` (complete on 200); QPAY → [QpayPaymentScreen];
/// PESAPAL → [PesapalPaymentScreen]; wallets → [PaymentWaitingScreen].
Future<CollectPaymentResult> collectShipmentPayment(
  BuildContext context, {
  required String awb,
}) async {
  final repository = context.read<AddShipmentBloc>().addShipmentRepository;
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  // showDialog uses the root navigator; dismiss the spinner there.
  final rootNavigator = Navigator.of(context, rootNavigator: true);
  void snack(String text) =>
      messenger.showSnackBar(SnackBar(content: Text(text)));

  // ---- Load everything the rules need.
  _showBlockingSpinner(context);
  PaymentInvoiceModel invoice;
  int? branchId;
  int userId;
  PaymentMethodsKillSwitch killSwitch;
  QpaySplitPlan? plan;
  try {
    final auth = AuthService();
    final results = await Future.wait<Object?>([
      repository.fetchShipmentDetails(awb),
      auth.getBranch(),
      auth.getUserId(),
      PaymentMethodsKillSwitchService().fetch(),
      QpayApi().splitPlan(awb).then<QpaySplitPlan?>((p) => p,
          onError: (_) => null),
    ]);
    invoice = results[0] as PaymentInvoiceModel;
    branchId = int.tryParse((results[1] as String?) ?? '');
    userId = int.tryParse((results[2] as String?) ?? '') ?? 0;
    killSwitch = results[3] as PaymentMethodsKillSwitch;
    plan = results[4] as QpaySplitPlan?;
  } catch (e) {
    rootNavigator.pop();
    snack(_text(e));
    return CollectPaymentResult.notPaid;
  }
  rootNavigator.pop();

  // ---- Eligibility.
  final block = collectPaymentBlockReason(
    paymentStatus: invoice.paymentStatus,
    paymentMode: invoice.paymentMode,
    userBranchId: branchId,
    receiverBranchId: invoice.receiverBranchId,
    fullyPaidViaQpay: plan?.fullyPaid ?? false,
  );
  if (block != null) {
    snack(block);
    return CollectPaymentResult.notPaid;
  }
  final isCod = ShipmentStatusHelper.isCodPaymentMode(invoice.paymentMode);

  if (!context.mounted) return CollectPaymentResult.notPaid;
  final choice = await showProcessPaymentDialog(
    context: context,
    awb: awb,
    userBranchId: branchId,
    killSwitch: killSwitch,
    splitPlan: plan,
  );
  if (choice == null || !context.mounted) return CollectPaymentResult.notPaid;

  // ---- Run the flow for the chosen method.
  final method = choice.paymentMethod.trim().toUpperCase();
  bool paid;
  switch (method) {
    case 'CASH':
      _showBlockingSpinner(context);
      try {
        await PaymentInitiateApi().initiate(
          awb: awb,
          paymentMethod: 'CASH',
          payerAccount: '',
          addedBy: userId,
        );
        paid = true; // HTTP 200 completes a cash payment (spec 8.1).
      } catch (e) {
        snack(_text(e));
        paid = false;
      } finally {
        rootNavigator.pop();
      }
    case 'QPAY':
      paid = await navigator.push<bool>(MaterialPageRoute(
            builder: (_) =>
                QpayPaymentScreen(awb: awb, onPaid: _popPaid),
          )) ??
          false;
    case 'PESAPAL':
      paid = await navigator.push<bool>(MaterialPageRoute(
            builder: (_) => PesapalPaymentScreen(
              awb: awb,
              payerAccount: choice.payerAccount,
              addedBy: userId,
              onPaid: _popPaid,
            ),
          )) ??
          false;
    default:
      paid = await navigator.push<bool>(MaterialPageRoute(
            builder: (_) => PaymentWaitingScreen(
              trackingNumber: awb,
              paymentMethod: method,
              payerAccount: choice.payerAccount,
              addedBy: userId,
              onPaid: _popPaid,
            ),
          )) ??
          false;
  }

  if (paid) snack('Payment received for $awb');
  return CollectPaymentResult(paid: paid, isCod: isCod);
}

/// Why payment cannot be collected now, or null if it can.
///
/// * Already paid (SUCCESS/PAID, or a fully paid QPay split) → blocked.
/// * COD may only be collected by the destination branch (spec 8.2).
String? collectPaymentBlockReason({
  required String? paymentStatus,
  required String? paymentMode,
  required int? userBranchId,
  required int? receiverBranchId,
  bool fullyPaidViaQpay = false,
}) {
  if (ShipmentStatusHelper.isPaymentFulfilled(paymentStatus) ||
      fullyPaidViaQpay) {
    return 'This shipment is already paid.';
  }
  if (ShipmentStatusHelper.isCodPaymentMode(paymentMode) &&
      (userBranchId == null ||
          receiverBranchId == null ||
          userBranchId != receiverBranchId)) {
    return 'Only the destination branch can collect a COD payment.';
  }
  return null;
}

void _popPaid(BuildContext context) => Navigator.of(context).pop(true);

void _showBlockingSpinner(BuildContext context) {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: Center(child: CircularProgressIndicator()),
    ),
  );
}

String _text(Object e) {
  final t = e.toString();
  return t.startsWith('Exception: ') ? t.substring(11) : t;
}
