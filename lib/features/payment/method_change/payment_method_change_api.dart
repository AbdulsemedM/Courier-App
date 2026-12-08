import 'dart:convert';

import 'package:courier_app/configuration/api_constants.dart';
import 'package:courier_app/providers/api_exception.dart';
import 'package:courier_app/providers/api_provider.dart';
import 'package:courier_app/providers/provider_setup.dart';

/// The user's teller account, from `GET /teller/status/{userId}`.
///
/// The response shape is not in the spec. Parsed defensively from the same
/// fields as `/teller/{id}/account-status` (`tellerId`, `tellerStatus`,
/// `isOpen`), with `id` / `teller.id` fallbacks.
class TellerStatus {
  const TellerStatus({required this.tellerId, this.status = '', this.isOpen});

  final int? tellerId;

  /// Upper-cased, may be empty.
  final String status;
  final bool? isOpen;

  /// A teller exists and is not reported closed or inactive.
  bool get isActive {
    if (tellerId == null) return false;
    if (isOpen == false) return false;
    return !const {'CLOSED', 'INACTIVE', 'SUSPENDED', 'BLOCKED', 'DISABLED'}
        .contains(status);
  }

  static const none = TellerStatus(tellerId: null);

  factory TellerStatus.fromResponse(Object? response) {
    Object? d = response;
    if (d is Map && d['data'] != null) d = d['data'];
    if (d is List) d = d.isEmpty ? null : d.first;
    if (d is! Map) return none;
    final teller = d['teller'];
    final id = _int(d['tellerId']) ??
        _int(d['id']) ??
        (teller is Map ? _int(teller['id']) : null);
    final openRaw = d['isOpen'] ?? d['open'];
    return TellerStatus(
      tellerId: id,
      status: (d['tellerStatus'] ?? d['status'] ?? '')
          .toString()
          .trim()
          .toUpperCase(),
      isOpen: openRaw is bool
          ? openRaw
          : openRaw == null
              ? null
              : openRaw.toString().toLowerCase() == 'true',
    );
  }
}

/// One row of `GET /shipment/{id}/payment-method/history`. The row shape
/// is not in the spec, so common field names are tried.
class PaymentMethodChange {
  const PaymentMethodChange({
    this.from = '',
    this.to = '',
    this.changedBy = '',
    this.reason = '',
    this.at = '',
  });

  final String from;
  final String to;
  final String changedBy;
  final String reason;
  final String at;

  static String _label(Object? v) {
    if (v == null) return '';
    if (v is Map) {
      return (v['method'] ?? v['code'] ?? v['description'] ?? v['name'] ?? '')
          .toString();
    }
    return v.toString();
  }

  static String _person(Object? v) {
    if (v is Map) {
      final name = [v['firstName'], v['lastName']]
          .where((p) => p != null && p.toString().trim().isNotEmpty)
          .join(' ');
      return name.isNotEmpty ? name : (v['email'] ?? v['id'] ?? '').toString();
    }
    return v?.toString() ?? '';
  }

  factory PaymentMethodChange.fromJson(Map<String, dynamic> j) {
    String pair(Object? method, Object? mode) {
      final m = _label(method), d = _label(mode);
      if (m.isEmpty) return d;
      if (d.isEmpty) return m;
      return '$d / $m';
    }

    return PaymentMethodChange(
      from: pair(j['oldPaymentMethod'] ?? j['previousPaymentMethod'],
          j['oldPaymentMode'] ?? j['previousPaymentMode']),
      to: pair(j['newPaymentMethod'], j['newPaymentMode']),
      changedBy: _person(j['changedBy'] ?? j['changedByUser']),
      reason: (j['reason'] ?? '').toString(),
      at: (j['changedAt'] ?? j['createdAt'] ?? '').toString(),
    );
  }

  static List<PaymentMethodChange> listFromResponse(Object? response) {
    Object? d = response;
    if (d is Map) d = d['data'];
    if (d is Map) d = d['content'] ?? d['history'];
    if (d is! List) return const [];
    return [
      for (final row in d)
        if (row is Map) PaymentMethodChange.fromJson(Map<String, dynamic>.from(row)),
    ];
  }
}

/// Post-delivery payment method change (spec section 9).
class PaymentMethodChangeApi {
  PaymentMethodChangeApi({ApiProvider? api})
      : _api = api ?? ProviderSetup.getApiProvider(ApiConstants.baseUrl);

  final ApiProvider _api;
  static const _base = '/api/v1';

  Object? _decode(String body) {
    final json = jsonDecode(body);
    if (json is Map && json['status'] is int && (json['status'] as int) >= 400) {
      throw ApiException(
          json['status'] as int, (json['message'] ?? 'Request failed').toString());
    }
    return json;
  }

  /// [TellerStatus.none] when the user has no teller account (404).
  Future<TellerStatus> tellerStatus(int userId) async {
    try {
      final res = await _api.getRequest('$_base/teller/status/$userId');
      return TellerStatus.fromResponse(_decode(res.body));
    } on ApiException catch (e) {
      if (e.statusCode == 404) return TellerStatus.none;
      rethrow;
    }
  }

  /// `PATCH /shipment/{id}/payment-method`. Returns the server message.
  Future<String> change({
    required int shipmentId,
    required int newPaymentMethodId,
    required int newPaymentModeId,
    required int changedBy,
    required String reason,
    int? tellerId,
  }) async {
    final res = await _api.patchRequest('$_base/shipment/$shipmentId/payment-method', {
      'newPaymentMethodId': newPaymentMethodId,
      'newPaymentModeId': newPaymentModeId,
      'changedBy': changedBy,
      'reason': reason,
      if (tellerId != null) 'tellerId': tellerId,
    });
    final json = _decode(res.body);
    return json is Map ? (json['message'] ?? 'Payment method changed').toString() : 'Payment method changed';
  }

  Future<List<PaymentMethodChange>> history(int shipmentId) async {
    final res =
        await _api.getRequest('$_base/shipment/$shipmentId/payment-method/history');
    return PaymentMethodChange.listFromResponse(_decode(res.body));
  }
}

int? _int(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}
