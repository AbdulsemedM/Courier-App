import 'dart:convert';

import 'package:courier_app/configuration/api_constants.dart';
import 'package:courier_app/features/shipment_invoice/model/shipment_invoice_model.dart';
import 'package:courier_app/providers/api_exception.dart';
import 'package:courier_app/providers/api_provider.dart';
import 'package:courier_app/providers/provider_setup.dart';

import 'hudhud_delivery_models.dart';

/// HudHud Delivery endpoints (HUDHUD_DELIVERY_TRANSFER.md, "API Endpoints"),
/// served under `/hudhud-delivery` on the API host. HTTP errors surface as
/// [ApiException] with the decoded body; a JSON body whose `status` is
/// >= 400 is turned into one too.
class HudhudDeliveryApi {
  HudhudDeliveryApi({ApiProvider? api})
      : _api = api ?? ProviderSetup.getApiProvider(ApiConstants.baseUrl);

  final ApiProvider _api;
  static const _base = '/hudhud-delivery';

  static String _seg(String awb) => Uri.encodeComponent(awb.trim());
  static String _transfer(String awb) => '$_base/transfers/${_seg(awb)}';

  Object? _decode(String body) {
    if (body.trim().isEmpty) return null;
    final json = jsonDecode(body);
    if (json is Map) {
      final status = json['status'];
      if (status is int && status >= 400) {
        throw ApiException(
          status,
          (json['message'] ?? 'Request failed').toString(),
          body: Map<String, dynamic>.from(json),
        );
      }
    }
    return json;
  }

  /// The current transfer, or null when the AWB has none (404 or no data).
  Future<HudhudTransfer?> getTransfer(String awb) async {
    try {
      final res = await _api.getRequest(_transfer(awb));
      return HudhudTransfer.fromResponse(_decode(res.body), awb: awb);
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<HudhudTransfer?> createTransfer(
    String awb,
    TransferRequest request,
  ) async {
    final res = await _api.postRequest(_transfer(awb), request.toJson());
    return HudhudTransfer.fromResponse(_decode(res.body), awb: awb);
  }

  /// Validates the 6-digit driver OTP. The body is kept out of logs.
  Future<HudhudTransfer?> confirmHandoff(String awb, String otp) async {
    final res = await _api.postRequest(
      '${_transfer(awb)}/handoff',
      {'otp': otp.trim()},
      logBody: false,
    );
    return HudhudTransfer.fromResponse(_decode(res.body), awb: awb);
  }

  /// Asks the backend to poll HudHud Delivery, returning the fresh status.
  Future<HudhudTransfer?> refresh(String awb) async {
    final res = await _api.postRequest('${_transfer(awb)}/refresh', const {});
    return HudhudTransfer.fromResponse(_decode(res.body), awb: awb);
  }

  /// Confirms the return with the rider's 6-digit SMS code. Not logged.
  Future<HudhudTransfer?> confirmReturn(String awb, String code) async {
    final res = await _api.postRequest(
      '${_transfer(awb)}/return',
      {'returnCode': code.trim()},
      logBody: false,
    );
    return HudhudTransfer.fromResponse(_decode(res.body), awb: awb);
  }

  Future<HudhudTransfer?> cancelRecreate(String awb, String reason) async {
    final res = await _api.postRequest(
      '${_transfer(awb)}/cancel-recreate',
      {'reason': reason.trim()},
    );
    return HudhudTransfer.fromResponse(_decode(res.body), awb: awb);
  }

  /// Coverage for [awb]'s branch city. A 422 (`CITY_NOT_SERVED`) comes back
  /// as a non-deliverable [Coverage] instead of an error.
  Future<Coverage> coverage(String awb) async {
    try {
      final res =
          await _api.getRequest('$_base/coverage', params: {'awb': awb.trim()});
      final json = jsonDecode(res.body);
      if (json is! Map) return const Coverage(deliverable: true);
      return Coverage.fromJson(Map<String, dynamic>.from(json));
    } on ApiException catch (e) {
      final body = e.body;
      if (body != null && (e.statusCode == 422 || body.containsKey('deliverable'))) {
        final c = Coverage.fromJson(body);
        return Coverage(
          deliverable: false,
          sameCityAsBranch: c.sameCityAsBranch,
          code: c.code,
          message: c.message ?? e.message,
        );
      }
      rethrow;
    }
  }

  Future<DeliveryEstimate?> estimate({
    required double latitude,
    required double longitude,
    required double weight,
    String? awb,
  }) async {
    final res = await _api.postRequest('$_base/estimate', {
      'deliveryLatitude': latitude,
      'deliveryLongitude': longitude,
      'packageWeight': weight,
      if (awb != null && awb.trim().isNotEmpty) 'awb': awb.trim(),
    });
    return DeliveryEstimate.fromResponse(_decode(res.body));
  }

  Future<List<BundleCandidate>> bundleCandidates(String awb) async {
    final res = await _api.getRequest(
      '$_base/bundles/candidates',
      params: {'awb': awb.trim()},
    );
    return BundleCandidate.listFromResponse(_decode(res.body));
  }

  Future<BundleResult> createBundle(
    List<String> awbs,
    TransferRequest request,
  ) async {
    final res = await _api.postRequest('$_base/bundles', {
      'awbs': awbs.map((a) => a.trim()).toList(),
      'delivery': request.toJson(),
    });
    return BundleResult.fromResponse(_decode(res.body));
  }

  Future<List<PendingReturn>> pendingReturns({int? branchId}) async {
    final res = await _api.getRequest(
      '$_base/returns',
      params: branchId == null ? null : {'branchId': branchId},
    );
    return PendingReturn.listFromResponse(_decode(res.body));
  }

  /// Shipment fields that prefill the request form, from the existing
  /// `/api/v1/shipment-invoice?awb=` endpoint.
  Future<ShipmentPrefill> shipmentPrefill(String awb) async {
    final res = await _api.getRequest(
      '/api/v1/shipment-invoice',
      params: {'awb': awb.trim()},
    );
    final json = _decode(res.body);
    final data = json is Map && json['data'] is Map
        ? Map<String, dynamic>.from(json['data'] as Map)
        : const <String, dynamic>{};
    if (data.isEmpty) return const ShipmentPrefill();
    final invoice = ShipmentInvoiceModel.fromMap(data);
    final qty = data['qty'] ?? data['weight'];
    final cod = data['codAmount'];
    return ShipmentPrefill(
      description: invoice.shipmentDescription,
      qty: qty is num ? qty.toDouble() : double.tryParse('${qty ?? ''}'),
      unit: data['unit']?.toString(),
      paymentModeName: invoice.paymentModeName,
      paymentStatus: invoice.paymentStatus,
      netFee: invoice.netFee,
      totalAmount: invoice.totalAmount,
      codAmount: cod is num ? cod.toDouble() : double.tryParse('${cod ?? ''}'),
    );
  }
}
