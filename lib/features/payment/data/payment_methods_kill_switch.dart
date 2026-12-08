import 'dart:convert';

import 'package:http/http.dart' as http;

/// Remote payment-method kill-switch (spec section 3.2).
///
/// Entries are matched case-insensitively:
/// * `QPAY` disables QPay entirely (QR and Request-to-Pay);
/// * `QPAY_QR` / `QPAY_RTP` disable only that QPay option;
/// * any other code (e.g. `EBIRRCOOP`) disables that method.
class PaymentMethodsKillSwitch {
  const PaymentMethodsKillSwitch({
    this.disabled = const {},
    this.message = defaultMessage,
  });

  static const defaultMessage = 'Temporarily unavailable — collect cash';

  /// Used when the config cannot be fetched or parsed.
  static const failSafe = PaymentMethodsKillSwitch(disabled: {'QPAY'});

  /// Upper-cased codes.
  final Set<String> disabled;
  final String message;

  factory PaymentMethodsKillSwitch.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('Expected a JSON object');
    final list = json['disabled'];
    if (list != null && list is! List) {
      throw const FormatException('"disabled" must be a list');
    }
    final message = json['message']?.toString().trim();
    return PaymentMethodsKillSwitch(
      disabled: {
        for (final item in (list as List?) ?? const [])
          if (item.toString().trim().isNotEmpty)
            item.toString().trim().toUpperCase(),
      },
      message: message == null || message.isEmpty ? defaultMessage : message,
    );
  }

  bool get qpayQrDisabled =>
      disabled.contains('QPAY') || disabled.contains('QPAY_QR');
  bool get qpayRtpDisabled =>
      disabled.contains('QPAY') || disabled.contains('QPAY_RTP');

  /// Whether the whole method is off. QPay counts as off only when both of
  /// its options are.
  bool isMethodDisabled(String code) {
    final c = code.trim().toUpperCase();
    if (c == 'QPAY') return qpayQrDisabled && qpayRtpDisabled;
    return disabled.contains(c);
  }
}

/// Fetches the kill-switch fresh each time a payment form opens.
class PaymentMethodsKillSwitchService {
  /// Absolute URL of the web dashboard's `/config/payment-methods.json`.
  /// While empty, no remote switch-off exists and every method is on
  /// (QPay included). Once set, a failed fetch applies the fail-safe.
  static const configUrl = '';

  PaymentMethodsKillSwitchService({
    http.Client? client,
    String url = configUrl,
    this.timeout = const Duration(seconds: 10),
  })  : _client = client ?? http.Client(),
        _url = url;

  final http.Client _client;
  final String _url;
  final Duration timeout;

  /// Never throws: with no URL every method is on; with a URL, any failure
  /// returns [PaymentMethodsKillSwitch.failSafe].
  Future<PaymentMethodsKillSwitch> fetch() async {
    if (_url.isEmpty) return const PaymentMethodsKillSwitch();
    try {
      // Bypass HTTP caches, as the web does with `cache: 'no-store'`.
      final uri = Uri.parse(_url).replace(queryParameters: {
        ...Uri.parse(_url).queryParameters,
        't': DateTime.now().millisecondsSinceEpoch.toString(),
      });
      final res = await _client.get(uri, headers: const {
        'Cache-Control': 'no-cache, no-store',
        'Pragma': 'no-cache',
      }).timeout(timeout);
      if (res.statusCode != 200) return PaymentMethodsKillSwitch.failSafe;
      return PaymentMethodsKillSwitch.fromJson(jsonDecode(res.body));
    } catch (_) {
      return PaymentMethodsKillSwitch.failSafe;
    }
  }
}
