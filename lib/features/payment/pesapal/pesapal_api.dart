import 'dart:convert';

import 'package:courier_app/configuration/api_constants.dart';
import 'package:courier_app/providers/api_exception.dart';
import 'package:courier_app/providers/api_provider.dart';
import 'package:courier_app/providers/provider_setup.dart';

const pesapalNoRedirectMessage = 'Redirect URL not found in response';

/// The initiate call succeeded but gave no usable checkout URL.
class PesapalRedirectMissing implements Exception {
  const PesapalRedirectMissing();
  @override
  String toString() => pesapalNoRedirectMessage;
}

/// Checkout URL from a `/payment/initiate` response (spec 7.2): `message`
/// is either a JSON string or an object holding `redirectUrl`. Only
/// absolute http(s) URLs are accepted. Returns null when absent.
Uri? pesapalRedirectUrl(Object? body) {
  if (body is! Map) return null;
  Object? msg = body['message'];
  if (msg is String) {
    try {
      msg = jsonDecode(msg);
    } on FormatException {
      return null;
    }
  }
  if (msg is! Map) return null;
  final raw = msg['redirectUrl']?.toString().trim() ?? '';
  final uri = Uri.tryParse(raw);
  if (uri == null || !uri.hasAuthority) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  return uri;
}

class PesapalApi {
  PesapalApi({ApiProvider? api})
      : _api = api ?? ProviderSetup.getApiProvider(ApiConstants.baseUrl);

  final ApiProvider _api;

  /// `POST /payment/initiate` with `PESAPAL`. Sent once: initiate is not
  /// idempotent. Throws [PesapalRedirectMissing] without a checkout URL.
  Future<Uri> initiate({
    required String awb,
    required String payerAccount,
    required int addedBy,
  }) async {
    final res = await _api.postRequest('/api/v1/payment/initiate', {
      'awb': awb,
      'paymentMethod': 'PESAPAL',
      'payerAccount': payerAccount,
      'addedBy': addedBy,
    });
    final body = jsonDecode(res.body);
    if (body is Map && body['status'] is int && body['status'] >= 400) {
      throw ApiException(
          body['status'] as int, (body['message'] ?? 'Request failed').toString());
    }
    final url = pesapalRedirectUrl(body);
    if (url == null) throw const PesapalRedirectMissing();
    return url;
  }
}
