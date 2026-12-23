import 'package:courier_app/core/utils/shipment_status_helper.dart';
import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_models.dart';

/// Which screen of the HudHud Delivery sheet a transfer belongs on.
enum TransferStep {
  /// No transfer yet, or the last one was returned: show the request form.
  request,

  /// Request sent; waiting for a rider, then the driver OTP at the counter.
  awaitingRider,

  /// Handoff confirmed; the rider is delivering.
  inTransit,

  /// Delivery failed; the rider is bringing it back (return code).
  returnPending,
  delivered,
  cancelled,

  /// A status this app does not know.
  unknown,
}

const _awaitingRider = {
  'CREATE_PENDING',
  'REQUESTED',
  'RIDER_ASSIGNED',
  'PENDING',
};
const _inTransit = {'HUDHUD_DELIVERY', 'HANDOFF_CONFIRMED', 'IN_TRANSIT'};
const _returnPending = {'FAILED', 'RETURN_PENDING'};

TransferStep stepFor(HudhudTransfer? transfer) {
  if (transfer == null) return TransferStep.request;
  final s = transfer.status.toUpperCase();
  if (s == 'RETURNED') return TransferStep.request;
  if (s == 'DELIVERED') return TransferStep.delivered;
  if (s == 'CANCELLED' || s == 'CANCELED') return TransferStep.cancelled;
  if (_returnPending.contains(s)) return TransferStep.returnPending;
  if (_inTransit.contains(s)) return TransferStep.inTransit;
  if (_awaitingRider.contains(s)) {
    // The handoff may be confirmed before the status catches up.
    return transfer.handoffConfirmed
        ? TransferStep.inTransit
        : TransferStep.awaitingRider;
  }
  return TransferStep.unknown;
}

/// Polling runs while waiting for a rider and while the rider is delivering.
bool shouldPoll(TransferStep step) =>
    step == TransferStep.awaitingRider || step == TransferStep.inTransit;

/// COD the rider pays at handoff and collects from the customer (doc,
/// "Payment Calculation Matrix"): unpaid COD → `codAmount` or the total;
/// unpaid CASH → the Express fee; paid or anything else (CREDIT) → 0.
double codAmountFor({
  required String? paymentModeName,
  required String? paymentStatus,
  required double totalAmount,
  required double netFee,
  double? codAmount,
}) {
  if (ShipmentStatusHelper.isPaymentFulfilled(paymentStatus)) return 0;
  if (ShipmentStatusHelper.isCodPaymentMode(paymentModeName)) {
    if (codAmount != null && codAmount > 0) return round2(codAmount);
    return round2(totalAmount);
  }
  if (paymentModeName?.trim().toUpperCase() == 'CASH') return round2(netFee);
  return 0;
}

double codAmountForShipment(ShipmentPrefill s) => codAmountFor(
      paymentModeName: s.paymentModeName,
      paymentStatus: s.paymentStatus,
      totalAmount: s.totalAmount,
      netFee: s.netFee,
      codAmount: s.codAmount,
    );

/// The doc's coordinate check: in range and not (0, 0).
bool isValidCoordinate(double? lat, double? lng) {
  if (lat == null || lng == null) return false;
  if (!lat.isFinite || !lng.isFinite) return false;
  return lat >= -90 &&
      lat <= 90 &&
      lng >= -180 &&
      lng <= 180 &&
      lat.abs() > 0.000001 &&
      lng.abs() > 0.000001;
}

/// A 6-digit OTP or return code.
bool isSixDigitCode(String value) => RegExp(r'^\d{6}$').hasMatch(value.trim());

/// Splits [total] over [count] AWBs in cents so the parts add up exactly
/// (50 over 3 → 16.67, 16.67, 16.66), as the bundle endpoint does.
List<double> splitFee(double total, int count) {
  if (count <= 0) return const [];
  final cents = (total * 100).round();
  final base = cents ~/ count;
  final extra = cents - base * count;
  return List.generate(count, (i) => (base + (i < extra ? 1 : 0)) / 100);
}
