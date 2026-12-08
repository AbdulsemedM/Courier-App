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

  /// Returns the decoded body. Throws [ApiException] on an HTTP error or a
  /// body `status` >= 400.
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
    if (body is Map && body['status'] is int && (body['status'] as int) >= 400) {
      throw ApiException(
          body['status'] as int, (body['message'] ?? 'Request failed').toString());
    }
    return body;
  }
}
