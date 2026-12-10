import 'package:courier_app/features/add_shipment/model/payment_method_model.dart';

/// Which payment methods a teller may pick (spec section 3.1).
///
/// Branch rules (e.g. no CASH at digital-only branches) live on the backend:
/// `GET /api/v1/payment-methods` already leaves out what the logged-in user's
/// branch may not use, so the app keeps no branch list of its own.
class PaymentMethodPolicy {
  PaymentMethodPolicy._();

  /// Upper-cased method code, preferring `method` then `code`.
  static String codeOf(PaymentMethodModel method) =>
      (method.method ?? method.code ?? '').trim().toUpperCase();

  /// False for `DELIVERY`, which only the HudHud Delivery callback sets.
  static bool isSelectable(String code) => code.trim().toUpperCase() != 'DELIVERY';
}
