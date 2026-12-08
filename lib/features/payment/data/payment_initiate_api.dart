import 'dart:convert';

import 'package:courier_app/configuration/api_constants.dart';
import 'package:courier_app/providers/api_exception.dart';
import 'package:courier_app/providers/api_provider.dart';
import 'package:courier_app/providers/provider_setup.dart';

/// `POST /payment/initiate` for CASH, eBirr and other wallets (spec 6, 8.1).
///
/// Called directly rather than through `AddShipmentBloc`: the bloc is
/// app-wide, so its payment states would also reach listeners on screens
/// further down the navigation stack.
///
/// Send once per user action: initiate is not idempotent.
class PaymentInitiateApi {
  PaymentInitiateApi({ApiProvider? api})
      : _api = api ?? ProviderSetup.getApiProvider(ApiConstants.baseUrl);

  final ApiProvider _api;

  /// Returns the decoded body. Throws [ApiException] on an HTTP error or
  /// unless the body's `status` is 200 (callers treat a return as accepted,
  /// and for CASH as paid).
  Future<Object?> initiate({
    required String awb,
    required String paymentMethod,
    required String payerAccount,
    required int addedBy,
  }) async {
    final res = await _api.postRequest('/api/v1/payment/initiate', {
      'awb': awb,
      'paymentMethod': paymentMethod.trim().toUpperCase(),
      'payerAccount': payerAccount,
      'addedBy': addedBy,
    });
    final body = jsonDecode(res.body);
    final error = initiateBodyError(body);
    if (error != null) throw error;
    return body;
  }
}

/// Null when an initiate response body reports `status` 200; otherwise the
/// error to throw. A missing or non-200 status is a failure, as in the
/// original `AddShipmentRepository.initiatePayment`.
ApiException? initiateBodyError(Object? body) {
  final status = body is Map ? body['status'] : null;
  final code = status is int ? status : int.tryParse('${status ?? ''}');
  if (code == 200) return null;
  final message = body is Map ? body['message'] : null;
  return ApiException(
    code ?? 500,
    message is String && message.trim().isNotEmpty
        ? message
        : 'Payment was not accepted',
  );
}
