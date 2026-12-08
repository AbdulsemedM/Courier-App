import 'dart:convert';

import 'package:courier_app/configuration/api_constants.dart';
import 'package:courier_app/providers/api_provider.dart';
import 'package:courier_app/providers/provider_setup.dart';

/// Raw payment-status endpoints for [PaymentStatusPoller].
///
/// Returns the decoded JSON body untouched: the poller decides what the
/// status means. HTTP errors surface as `ApiException` (with status code)
/// from the shared `ErrorInterceptor`.
class PaymentStatusApi {
  PaymentStatusApi({ApiProvider? api})
      : _api = api ?? ProviderSetup.getApiProvider(ApiConstants.baseUrl);

  final ApiProvider _api;

  /// `GET /payment/status?awb=` — eBirr, Pesapal, other wallets.
  Future<Object?> generalStatus(String awb) async {
    final res = await _api
        .getRequest('/api/v1/payment/status', params: {'awb': awb});
    return jsonDecode(res.body);
  }

  /// `GET /payment/qpay/status/{awb}` — QPay QR / split / RTP.
  Future<Object?> qpayStatus(String awb) async {
    final res = await _api
        .getRequest('/api/v1/payment/qpay/status/${Uri.encodeComponent(awb)}');
    return jsonDecode(res.body);
  }
}
