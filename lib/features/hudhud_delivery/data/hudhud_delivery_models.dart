/// HudHud Delivery transfer contracts (HUDHUD_DELIVERY_TRANSFER.md), free of
/// Flutter so they can be unit-tested. Parsing is lenient: numbers may come
/// as strings, keys as camelCase or snake_case, and the record may be
/// wrapped in `data`.
library;

import 'package:courier_app/providers/api_exception.dart';

/// `res.data` when it is an object, otherwise `res` itself.
Map<String, dynamic> unwrapHudhudData(Object? response) {
  if (response is Map) {
    final data = response['data'];
    if (data is Map) return Map<String, dynamic>.from(data);
    return Map<String, dynamic>.from(response);
  }
  return const {};
}

Object? _pick(Map<String, dynamic> json, List<String> keys) {
  for (final k in keys) {
    final v = json[k];
    if (v != null && !(v is String && v.trim().isEmpty)) return v;
  }
  return null;
}

String? _str(Map<String, dynamic> json, List<String> keys) =>
    _pick(json, keys)?.toString().trim();

double? _num(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim());
  return null;
}

double? _dbl(Map<String, dynamic> json, List<String> keys) =>
    _num(_pick(json, keys));

int? _int(Object? v) => _num(v)?.toInt();

bool _bool(Object? v) => v == true || v?.toString().toLowerCase() == 'true';

/// Rounds to 2 decimals.
double round2(double amount) => (amount * 100).round() / 100;

/// A transfer record (`GET/POST /hudhud-delivery/transfers/{awb}` and
/// friends).
class HudhudTransfer {
  const HudhudTransfer({
    this.id,
    required this.awb,
    required this.status,
    this.handoffStatus,
    this.deliveryStatus,
    this.trackingNumber,
    this.riderName,
    this.riderPhone,
    this.vehiclePlate,
    this.riderStatus,
    this.deliveryFee,
    this.codAmount,
    this.totalDue,
    this.bundleId,
    this.failureReason,
    this.cancelReason,
    this.createdAt,
    this.handoffConfirmedAt,
    this.deliveredAt,
    this.returnConfirmedAt,
    this.returnConfirmedBy,
  });

  final int? id;
  final String awb;

  /// Upper-cased transfer status, e.g. `REQUESTED`, `HUDHUD_DELIVERY`.
  final String status;
  final String? handoffStatus;
  final String? deliveryStatus;
  final String? trackingNumber;
  final String? riderName;
  final String? riderPhone;
  final String? vehiclePlate;
  final String? riderStatus;
  final double? deliveryFee;
  final double? codAmount;
  final double? totalDue;
  final String? bundleId;
  final String? failureReason;
  final String? cancelReason;
  final String? createdAt;
  final String? handoffConfirmedAt;
  final String? deliveredAt;
  final String? returnConfirmedAt;
  final String? returnConfirmedBy;

  bool get hasRider =>
      (riderName?.isNotEmpty ?? false) || (riderPhone?.isNotEmpty ?? false);

  bool get handoffConfirmed =>
      handoffStatus?.toLowerCase() == 'confirmed' ||
      (handoffConfirmedAt?.isNotEmpty ?? false);

  /// COD + delivery fee, using [totalDue] when the backend sends it.
  double get total =>
      totalDue ?? round2((codAmount ?? 0) + (deliveryFee ?? 0));

  /// Null when the response carries no transfer (no `status`).
  static HudhudTransfer? fromResponse(Object? response, {String? awb}) {
    final json = unwrapHudhudData(response);
    if (json.isEmpty) return null;
    return HudhudTransfer.fromJson(json, awb: awb);
  }

  static HudhudTransfer? fromJson(Map<String, dynamic> json, {String? awb}) {
    final status = _str(json, const ['status', 'transferStatus', 'transfer_status']);
    if (status == null || status.isEmpty) return null;
    final rider = json['rider'] is Map
        ? Map<String, dynamic>.from(json['rider'] as Map)
        : const <String, dynamic>{};
    String? riderField(List<String> flat, List<String> nested) =>
        _str(json, flat) ?? _str(rider, nested);

    return HudhudTransfer(
      id: _int(json['id']),
      awb: _str(json, const ['awb']) ?? awb ?? '',
      status: status.toUpperCase(),
      handoffStatus: _str(json, const ['handoffStatus', 'handoff_status']),
      deliveryStatus: _str(json, const ['deliveryStatus', 'delivery_status']),
      trackingNumber: _str(json, const ['trackingNumber', 'tracking_number']),
      riderName: riderField(const ['riderName', 'rider_name'], const ['name']),
      riderPhone:
          riderField(const ['riderPhone', 'rider_phone'], const ['phone']),
      vehiclePlate: riderField(
        const ['vehiclePlate', 'vehicle_plate', 'plate'],
        const ['vehiclePlate', 'plate'],
      ),
      riderStatus:
          riderField(const ['riderStatus', 'rider_status'], const ['status']),
      deliveryFee: _dbl(json, const ['deliveryFee', 'delivery_fee']),
      codAmount: _dbl(json, const ['codAmount', 'cod_amount']),
      totalDue: _dbl(json, const ['totalDue', 'total_due']),
      bundleId: _str(json, const ['bundleId', 'bundle_id']),
      failureReason: _str(json, const ['failureReason', 'failure_reason']),
      cancelReason:
          _str(json, const ['cancelReason', 'cancel_reason', 'reason']),
      createdAt: _str(json, const ['createdAt', 'created_at']),
      handoffConfirmedAt:
          _str(json, const ['handoffConfirmedAt', 'handoff_confirmed_at']),
      deliveredAt: _str(json, const ['deliveredAt', 'delivered_at']),
      returnConfirmedAt:
          _str(json, const ['returnConfirmedAt', 'return_confirmed_at']),
      returnConfirmedBy:
          _str(json, const ['returnConfirmedBy', 'return_confirmed_by']),
    );
  }
}

/// Body for `POST /transfers/{awb}` and the `delivery` part of
/// `POST /bundles`. Pickup coordinates are left out when unknown so the
/// backend falls back to the branch's own.
class TransferRequest {
  const TransferRequest({
    required this.deliveryLocation,
    required this.deliveryLatitude,
    required this.deliveryLongitude,
    this.pickupLatitude,
    this.pickupLongitude,
    required this.packageValue,
    required this.packageWeight,
    required this.packageDescription,
    this.specialInstructions,
  });

  final String deliveryLocation;
  final double deliveryLatitude;
  final double deliveryLongitude;
  final double? pickupLatitude;
  final double? pickupLongitude;
  final double packageValue;
  final double packageWeight;
  final String packageDescription;
  final String? specialInstructions;

  Map<String, dynamic> toJson() {
    final instructions = specialInstructions?.trim();
    return {
      'deliveryLocation': deliveryLocation.trim(),
      'deliveryLatitude': deliveryLatitude,
      'deliveryLongitude': deliveryLongitude,
      if (pickupLatitude != null && pickupLongitude != null) ...{
        'pickupLatitude': pickupLatitude,
        'pickupLongitude': pickupLongitude,
      },
      'packageValue': round2(packageValue),
      'packageWeight': packageWeight,
      'packageDescription': packageDescription.trim(),
      if (instructions != null && instructions.isNotEmpty)
        'specialInstructions': instructions,
    };
  }
}

/// `GET /coverage?awb=`.
class Coverage {
  const Coverage({
    required this.deliverable,
    this.sameCityAsBranch,
    this.code,
    this.message,
  });

  final bool deliverable;
  final bool? sameCityAsBranch;
  final String? code;
  final String? message;

  /// Reads the success body or a 422 error body; both carry `deliverable`.
  factory Coverage.fromJson(Map<String, dynamic> json) {
    final data = json['data'] is Map
        ? {...json, ...Map<String, dynamic>.from(json['data'] as Map)}
        : json;
    final code = _str(data, const ['code']);
    final status = _int(data['status']);
    final deliverable = data.containsKey('deliverable')
        ? _bool(data['deliverable'])
        : (code == null && (status == null || status < 400));
    final same = data['same_city_as_branch'] ?? data['sameCityAsBranch'];
    return Coverage(
      deliverable: deliverable,
      sameCityAsBranch: same == null ? null : _bool(same),
      code: code,
      message: _str(data, const ['message']),
    );
  }
}

/// `POST /estimate`.
class DeliveryEstimate {
  const DeliveryEstimate({
    required this.cost,
    this.currency = 'ETB',
    this.distanceKm,
    this.durationMin,
  });

  final double cost;
  final String currency;
  final double? distanceKm;
  final double? durationMin;

  static DeliveryEstimate? fromResponse(Object? response) {
    final json = unwrapHudhudData(response);
    final cost = _dbl(json, const [
      'estimated_cost',
      'estimatedCost',
      'deliveryFee',
      'cost',
    ]);
    if (cost == null) return null;
    return DeliveryEstimate(
      cost: cost,
      currency: _str(json, const ['currency']) ?? 'ETB',
      distanceKm:
          _dbl(json, const ['estimated_distance', 'estimatedDistance']),
      durationMin:
          _dbl(json, const ['estimated_duration', 'estimatedDuration']),
    );
  }
}

/// One entry of `GET /bundles/candidates`.
class BundleCandidate {
  const BundleCandidate({
    required this.awb,
    this.description,
    this.codAmount = 0,
    this.receiverName,
    this.receiverMobile,
    this.packageWeight,
  });

  final String awb;
  final String? description;
  final double codAmount;
  final String? receiverName;
  final String? receiverMobile;
  final double? packageWeight;

  /// Empty when bundling is disabled (`enabled: false`).
  static List<BundleCandidate> listFromResponse(Object? response) {
    if (response is! Map) return const [];
    if (response.containsKey('enabled') && !_bool(response['enabled'])) {
      return const [];
    }
    final data = response['data'];
    final raw = response['candidates'] ??
        (data is Map ? data['candidates'] : data);
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .map((m) => BundleCandidate(
              awb: _str(m, const ['awb']) ?? '',
              description:
                  _str(m, const ['description', 'shipmentDescription']),
              codAmount: _dbl(m, const ['codAmount', 'cod_amount']) ?? 0,
              receiverName: _str(m, const ['receiverName']),
              receiverMobile: _str(m, const ['receiverMobile']),
              packageWeight: _dbl(m, const ['packageWeight', 'weight']),
            ))
        .where((c) => c.awb.isNotEmpty)
        .toList();
  }
}

/// `POST /bundles`.
class BundleResult {
  const BundleResult({this.bundleId, this.message, required this.shipments});

  final String? bundleId;
  final String? message;
  final List<HudhudTransfer> shipments;

  factory BundleResult.fromResponse(Object? response) {
    if (response is! Map) return const BundleResult(shipments: []);
    final json = Map<String, dynamic>.from(response);
    final data = json['data'] is Map
        ? Map<String, dynamic>.from(json['data'] as Map)
        : const <String, dynamic>{};
    final raw = json['shipments'] ?? data['shipments'] ?? json['data'];
    final shipments = raw is List
        ? raw
            .whereType<Map>()
            .map((m) => HudhudTransfer.fromJson(Map<String, dynamic>.from(m)))
            .whereType<HudhudTransfer>()
            .toList()
        : <HudhudTransfer>[];
    return BundleResult(
      bundleId: _str(json, const ['bundleId']) ?? _str(data, const ['bundleId']),
      message: _str(json, const ['message']),
      shipments: shipments,
    );
  }
}

/// One entry of `GET /returns`.
class PendingReturn {
  const PendingReturn({
    required this.awb,
    required this.status,
    this.riderName,
    this.riderPhone,
    this.returnRecordedBy,
    this.failureReason,
  });

  final String awb;
  final String status;
  final String? riderName;
  final String? riderPhone;
  final String? returnRecordedBy;
  final String? failureReason;

  static List<PendingReturn> listFromResponse(Object? response) {
    final raw = response is Map ? response['data'] : response;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .map((m) => PendingReturn(
              awb: _str(m, const ['awb']) ?? '',
              status: (_str(m, const ['status']) ?? '').toUpperCase(),
              riderName: _str(m, const ['riderName', 'rider_name']),
              riderPhone: _str(m, const ['riderPhone', 'rider_phone']),
              returnRecordedBy: _str(m, const ['returnRecordedBy']),
              failureReason: _str(m, const ['failureReason', 'failure_reason']),
            ))
        .where((r) => r.awb.isNotEmpty)
        .toList();
  }
}

/// Fields of the shipment that prefill the request form, read from the
/// existing `/api/v1/shipment-invoice?awb=` record.
class ShipmentPrefill {
  const ShipmentPrefill({
    this.description = '',
    this.qty,
    this.unit,
    this.paymentModeName,
    this.paymentStatus,
    this.netFee = 0,
    this.totalAmount = 0,
    this.codAmount,
  });

  final String description;
  final double? qty;
  final String? unit;
  final String? paymentModeName;
  final String? paymentStatus;
  final double netFee;
  final double totalAmount;

  /// `codAmount` when the record has one (doc: `codAmount || totalAmount`).
  final double? codAmount;

  /// Weight in kg when the shipment quantity is measured in kg.
  double? get weightKg {
    final u = unit?.trim().toLowerCase();
    if (qty == null || qty! <= 0) return null;
    if (u == null || u.isEmpty || u == 'kg' || u == 'kgs' || u.startsWith('kilo')) {
      return qty;
    }
    return null;
  }
}

/// Error details from the HudHud Delivery endpoints.
class HudhudError {
  const HudhudError({
    required this.message,
    this.statusCode,
    this.code,
    this.attemptsRemaining,
  });

  final String message;
  final int? statusCode;
  final String? code;
  final int? attemptsRemaining;

  static const invalidOtp = 'INVALID_OTP';
  static const handoffAlreadyConfirmed = 'HANDOFF_ALREADY_CONFIRMED';
  static const cityNotServed = 'CITY_NOT_SERVED';

  bool get locked => attemptsRemaining != null && attemptsRemaining! <= 0;

  static final _attemptsPattern =
      RegExp(r'(\d+)\s+attempts?\s+(?:remaining|left)', caseSensitive: false);

  factory HudhudError.from(Object error) {
    int? statusCode;
    Map<String, dynamic>? body;
    String message;
    if (error is ApiException) {
      statusCode = error.statusCode;
      body = error.body;
      message = error.message;
    } else {
      message = error.toString();
    }
    message = message.replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
    if (message.isEmpty) message = 'Something went wrong. Please try again.';

    var attempts = body == null
        ? null
        : _int(body['attempts_remaining'] ?? body['attemptsRemaining']);
    attempts ??= _int(_attemptsPattern.firstMatch(message)?.group(1));

    return HudhudError(
      message: message,
      statusCode: statusCode,
      code: body == null ? null : _str(body, const ['code', 'errorCode']),
      attemptsRemaining: attempts,
    );
  }

  @override
  String toString() => message;
}
