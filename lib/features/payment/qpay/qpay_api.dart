import 'dart:convert';

import 'package:courier_app/configuration/api_constants.dart';
import 'package:courier_app/providers/api_exception.dart';
import 'package:courier_app/providers/api_provider.dart';
import 'package:courier_app/providers/provider_setup.dart';

import 'qpay_models.dart';

/// QPay endpoints (spec section 5). HTTP errors surface as [ApiException];
/// a JSON body whose `status` is >= 400 is turned into one too.
class QpayApi {
  QpayApi({ApiProvider? api})
      : _api = api ?? ProviderSetup.getApiProvider(ApiConstants.baseUrl);

  final ApiProvider _api;
  static const _base = '/api/v1';

  static String _seg(String awb) => Uri.encodeComponent(awb);

  Object? _decode(String body) {
    final json = jsonDecode(body);
    if (json is Map) {
      final status = json['status'];
      if (status is int && status >= 400) {
        throw ApiException(status, (json['message'] ?? 'Request failed').toString());
      }
    }
    return json;
  }

  /// Payable amount for [awb] (spec 4.4). Falls back to `?subAwb=` unless
  /// the error points at the main AWB.
  Future<double> invoiceAmount(String awb) async {
    Object? json;
    try {
      final res = await _api
          .getRequest('$_base/shipment-invoice', params: {'awb': awb});
      json = _decode(res.body);
    } catch (e) {
      if (e.toString().toLowerCase().contains('main awb')) rethrow;
      try {
        final res = await _api
            .getRequest('$_base/shipment-invoice', params: {'subAwb': awb});
        json = _decode(res.body);
      } catch (_) {
        throw e;
      }
    }
    final amount = payableAmount(unwrapData(json));
    if (amount == null) {
      throw Exception('Could not find the amount to pay for $awb.');
    }
    return amount;
  }

  /// `POST /payment/qr/generate`.
  Future<QpayQr> generateQr(String awb, double amount) async {
    final res = await _api.postRequest(
        '$_base/payment/qr/generate', {'awb': awb, 'amount': round2(amount)});
    return QpayQr.fromResponse(_decode(res.body));
  }

  /// `GET /payment/qpay/split/{awb}`.
  Future<QpaySplitPlan> splitPlan(String awb) async {
    final res = await _api.getRequest('$_base/payment/qpay/split/${_seg(awb)}');
    return QpaySplitPlan.fromResponse(_decode(res.body));
  }

  /// `POST /payment/qpay/split/qr`.
  Future<QpayQr> splitQr(String awb, double amount) async {
    final res = await _api.postRequest(
        '$_base/payment/qpay/split/qr', {'awb': awb, 'amount': round2(amount)});
    return QpayQr.fromResponse(_decode(res.body));
  }

  /// `GET /payment/qpay/rtp/institutions`.
  Future<List<RtpInstitution>> rtpInstitutions() async {
    final res = await _api.getRequest('$_base/payment/qpay/rtp/institutions');
    return RtpInstitution.listFromResponse(_decode(res.body));
  }

  /// `POST /payment/qpay/rtp/initiate`. Never sends `amount`: the backend
  /// derives it. The body is kept out of logs. Returns whether a previous
  /// QPay request was replaced.
  Future<bool> rtpInitiate({
    required String awb,
    required String institutionCode,
    required String accountNumber,
  }) async {
    final res = await _api.postRequest(
      '$_base/payment/qpay/rtp/initiate',
      {
        'awb': awb,
        'payerInstitution': institutionCode,
        'payerAccountNumber': RtpRules.digitsOnly(accountNumber),
      },
      logBody: false,
    );
    final json = _decode(res.body);
    if (json is! Map) return false;
    final data = json['data'];
    return json['previousAttemptReplaced'] == true ||
        (data is Map && data['previousAttemptReplaced'] == true);
  }
}
