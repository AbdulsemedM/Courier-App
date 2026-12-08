/// QPay contracts and validation rules (spec section 5), free of Flutter so
/// they can be unit-tested.
library;

const qpayUnavailableMessage =
    'QR payment is not available right now. Please use another method.';

/// The QR cannot be used (unsafe payload, missing payload, or HTTP 503).
class QpayUnavailableException implements Exception {
  const QpayUnavailableException([this.message = qpayUnavailableMessage]);
  final String message;

  @override
  String toString() => message;
}

/// `res.data || res`, as the web does for QPay responses.
Map<String, dynamic> unwrapData(Object? response) {
  if (response is Map) {
    final data = response['data'];
    if (data is Map) return Map<String, dynamic>.from(data);
    return Map<String, dynamic>.from(response);
  }
  return const {};
}

double? _num(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim());
  return null;
}

bool _bool(Object? v) => v == true || v.toString().toLowerCase() == 'true';

/// Rounds to 2 decimals, like `Math.round(amount * 100) / 100`.
double round2(double amount) => (amount * 100).round() / 100;

/// Payable amount from a `/shipment-invoice` record (spec 4.4): the first
/// positive finite value of netFee, totalAmount, discountedTotal,
/// finalPrice, amount, price.
double? payableAmount(Map<String, dynamic> invoice) {
  for (final key in const [
    'netFee',
    'totalAmount',
    'discountedTotal',
    'finalPrice',
    'amount',
    'price',
  ]) {
    final v = _num(invoice[key]);
    if (v != null && v.isFinite && v > 0) return v;
  }
  return null;
}

/// A QR to show: from `POST /payment/qr/generate` or
/// `POST /payment/qpay/split/qr`.
class QpayQr {
  const QpayQr({
    required this.payload,
    this.amount,
    this.partnerReference,
    this.previousAttemptReplaced = false,
  });

  /// String to encode into the QR (EMVCo payload preferred).
  final String payload;
  final double? amount;
  final String? partnerReference;
  final bool previousAttemptReplaced;

  /// Throws [QpayUnavailableException] if any QR field starts with
  /// `hudhud://` (spec 5.1.3) or no payload is present.
  factory QpayQr.fromResponse(Object? response) {
    final data = unwrapData(response);
    final candidates = [
      data['qrValue'],
      data['qrCode'],
      data['qrCodeUrl'],
    ].map((v) => v?.toString().trim() ?? '').toList();

    if (candidates.any((v) => v.toLowerCase().startsWith('hudhud://'))) {
      throw const QpayUnavailableException();
    }
    final payload =
        candidates.firstWhere((v) => v.isNotEmpty, orElse: () => '');
    if (payload.isEmpty) throw const QpayUnavailableException();

    return QpayQr(
      payload: payload,
      amount: _num(data['amount']),
      partnerReference: data['partnerQrReferenceCode']?.toString(),
      previousAttemptReplaced: _bool(data['previousAttemptReplaced']),
    );
  }
}

class QpaySplitPart {
  const QpaySplitPart({
    required this.amount,
    this.partnerReference,
    this.status = '',
    this.paid = false,
  });

  final double amount;
  final String? partnerReference;

  /// Upper-cased.
  final String status;
  final bool paid;

  bool get isPaid => paid || status == 'PART_PAID' || status == 'SUCCESS';
  bool get isPending => !isPaid && status == 'PENDING';

  factory QpaySplitPart.fromJson(Map<String, dynamic> json) => QpaySplitPart(
        amount: _num(json['amount']) ?? 0,
        partnerReference: json['partnerReference']?.toString(),
        status: (json['status'] ?? '').toString().trim().toUpperCase(),
        paid: _bool(json['paid']),
      );
}

/// `GET /payment/qpay/split/{awb}`.
class QpaySplitPlan {
  const QpaySplitPlan({
    required this.total,
    required this.paid,
    required this.remaining,
    required this.maxPart,
    required this.splitRequired,
    required this.fullyPaid,
    this.suggestedParts = const [],
    this.parts = const [],
  });

  final double total;
  final double paid;
  final double remaining;
  final double maxPart;
  final bool splitRequired;
  final bool fullyPaid;
  final List<double> suggestedParts;
  final List<QpaySplitPart> parts;

  /// Use the split flow instead of a single QR (spec 5.1.1).
  bool get needsSplitFlow => !fullyPaid && (splitRequired || paid > 0);

  /// Partly paid via QPay: only QR parts or eBirr may finish it; cash and
  /// RTP are locked (spec 5.2.2).
  bool get partiallyPaid => !fullyPaid && paid > 0;

  bool get hasPendingPart => parts.any((p) => p.isPending);

  factory QpaySplitPlan.fromResponse(Object? response) {
    final d = unwrapData(response);
    return QpaySplitPlan(
      total: _num(d['total']) ?? 0,
      paid: _num(d['paid']) ?? 0,
      remaining: _num(d['remaining']) ?? 0,
      maxPart: _num(d['maxPart']) ?? 0,
      splitRequired: _bool(d['splitRequired']),
      fullyPaid: _bool(d['fullyPaid']),
      suggestedParts: [
        for (final v in (d['suggestedParts'] as List?) ?? const [])
          if (_num(v) != null) _num(v)!,
      ],
      parts: [
        for (final p in (d['parts'] as List?) ?? const [])
          if (p is Map) QpaySplitPart.fromJson(Map<String, dynamic>.from(p)),
      ],
    );
  }
}

/// Validation of the teller-edited split part amounts (spec 5.2.3).
class QpaySplitRules {
  QpaySplitRules._();

  /// One error (or null) per amount; null amounts are unparsable input.
  static List<String?> partErrors(
    List<double?> amounts, {
    required double maxPart,
    required double remaining,
  }) {
    final rounded = amounts.map((a) => a == null ? null : round2(a)).toList();
    return [
      for (var i = 0; i < rounded.length; i++)
        _partError(rounded, i, maxPart: maxPart, remaining: remaining),
    ];
  }

  static String? _partError(List<double?> amounts, int i,
      {required double maxPart, required double remaining}) {
    final a = amounts[i];
    if (a == null || a <= 0) return 'Enter an amount above 0';
    if (maxPart > 0 && a > maxPart + 0.001) {
      return 'Max ${maxPart.toStringAsFixed(2)} per transfer';
    }
    if (a > remaining + 0.001) return 'More than the remaining amount';
    for (var j = 0; j < amounts.length; j++) {
      if (j != i && amounts[j] != null && (amounts[j]! - a).abs() < 0.005) {
        return 'Same amount as another part';
      }
    }
    return null;
  }

  /// Parts must add up to [remaining] within 0.01.
  static bool totalMatches(List<double?> amounts, double remaining) {
    if (amounts.any((a) => a == null)) return false;
    // Compare in whole cents to avoid floating-point drift.
    final sumCents = amounts.fold<int>(0, (s, a) => s + (a! * 100).round());
    return (sumCents - (remaining * 100).round()).abs() <= 1;
  }
}

/// A bank for Request-to-Pay.
class RtpInstitution {
  const RtpInstitution({required this.name, required this.code});
  final String name;
  final String code;

  /// Strictly from `payload.data` (bare arrays or `institutions` are
  /// rejected), normalized, empty entries dropped, sorted by name.
  static List<RtpInstitution> listFromResponse(Object? payload) {
    if (payload is! Map || payload['data'] is! List) {
      throw const FormatException('Unexpected bank list response');
    }
    final list = <RtpInstitution>[
      for (final item in payload['data'] as List)
        if (item is Map)
          RtpInstitution(
            name: (item['name'] ?? item['institutionName'] ?? '')
                .toString()
                .trim(),
            code: (item['code'] ?? item['institutionCode'] ?? '')
                .toString()
                .trim(),
          ),
    ]..removeWhere((i) => i.name.isEmpty || i.code.isEmpty);
    list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }
}

class RtpRules {
  RtpRules._();

  static final _account = RegExp(r'^\d{6,20}$');

  static String digitsOnly(String input) => input.replaceAll(RegExp(r'\D'), '');

  /// 6–20 digits after stripping non-digits.
  static bool isValidAccount(String input) =>
      _account.hasMatch(digitsOnly(input));
}
