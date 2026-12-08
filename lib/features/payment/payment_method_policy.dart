import 'package:courier_app/features/add_shipment/model/payment_method_model.dart';

/// Which payment methods a teller may pick (spec section 3.1).
///
/// Mirrors the web dashboard's `utils/branch-payment-policy.js`, which is
/// kept in sync with the backend's `payments.cash-disabled-branch-ids`.
class PaymentMethodPolicy {
  PaymentMethodPolicy._();

  /// Digital-only branches: BOLE (23), JIGJIGA (24), Gode (25), Wajale (41),
  /// DIRE DAWA (44), DEGAHBUR (52), Dollo Cade (53), HARGELLE (55),
  /// Jarati (56), KABRIDEHAR (58).
  static const Set<int> cashDisabledBranchIds = {
    23, 24, 25, 41, 44, 52, 53, 55, 56, 58,
  };

  /// Upper-cased method code, preferring `method` then `code`.
  static String codeOf(PaymentMethodModel method) =>
      (method.method ?? method.code ?? '').trim().toUpperCase();

  static bool isCashDisabledBranch(int? branchId) =>
      branchId != null && cashDisabledBranchIds.contains(branchId);

  /// False for `DELIVERY` (set only by the HudHud Delivery callback) and for
  /// `CASH` at cash-disabled branches.
  static bool isSelectable(String code, {int? branchId}) {
    final c = code.trim().toUpperCase();
    if (c == 'DELIVERY') return false;
    if (c == 'CASH' && isCashDisabledBranch(branchId)) return false;
    return true;
  }
}
