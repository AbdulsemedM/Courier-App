import 'dart:convert';

import 'package:courier_app/features/add_shipment/model/payment_method_model.dart';
import 'package:courier_app/features/payment/data/payment_methods_kill_switch.dart';
import 'package:courier_app/features/payment/payment_method_policy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('PaymentMethodPolicy', () {
    test('DELIVERY is never selectable', () {
      expect(PaymentMethodPolicy.isSelectable('DELIVERY'), isFalse);
      expect(PaymentMethodPolicy.isSelectable(' delivery ', branchId: 1),
          isFalse);
    });

    test('CASH is hidden only at cash-disabled branches', () {
      for (final id in [23, 24, 25, 41, 44, 52, 53, 55, 56, 58]) {
        expect(PaymentMethodPolicy.isSelectable('cash', branchId: id), isFalse,
            reason: 'branch $id');
      }
      expect(PaymentMethodPolicy.isSelectable('CASH', branchId: 1), isTrue);
      expect(PaymentMethodPolicy.isSelectable('CASH'), isTrue);
      expect(PaymentMethodPolicy.isSelectable('QPAY', branchId: 23), isTrue);
    });

    test('codeOf prefers method, then code', () {
      expect(
          PaymentMethodPolicy.codeOf(
              PaymentMethodModel(method: ' qpay ', code: 'X')),
          'QPAY');
      expect(PaymentMethodPolicy.codeOf(PaymentMethodModel(code: 'cash')),
          'CASH');
    });
  });

  group('PaymentMethodsKillSwitch', () {
    test('parses case-insensitively and keeps the message', () {
      final ks = PaymentMethodsKillSwitch.fromJson({
        'disabled': ['ebirrcoop', ' qpay_rtp '],
        'message': 'Down for maintenance',
      });
      expect(ks.isMethodDisabled('EBIRRCOOP'), isTrue);
      expect(ks.isMethodDisabled('EBIRRKAAFI'), isFalse);
      expect(ks.qpayRtpDisabled, isTrue);
      expect(ks.qpayQrDisabled, isFalse);
      expect(ks.isMethodDisabled('QPAY'), isFalse,
          reason: 'QR is still available');
      expect(ks.message, 'Down for maintenance');
    });

    test('QPAY disables both QPay options; both options disable QPAY', () {
      final all = PaymentMethodsKillSwitch.fromJson({'disabled': ['QPAY']});
      expect(all.qpayQrDisabled && all.qpayRtpDisabled, isTrue);
      expect(all.isMethodDisabled('qpay'), isTrue);

      final both = PaymentMethodsKillSwitch.fromJson({
        'disabled': ['QPAY_QR', 'QPAY_RTP']
      });
      expect(both.isMethodDisabled('QPAY'), isTrue);
    });

    test('empty config enables everything with the default message', () {
      final ks = PaymentMethodsKillSwitch.fromJson({'disabled': []});
      expect(ks.disabled, isEmpty);
      expect(ks.message, PaymentMethodsKillSwitch.defaultMessage);
    });

    test('malformed config throws', () {
      expect(() => PaymentMethodsKillSwitch.fromJson([]), throwsFormatException);
      expect(() => PaymentMethodsKillSwitch.fromJson({'disabled': 'QPAY'}),
          throwsFormatException);
    });
  });

  group('PaymentMethodsKillSwitchService', () {
    PaymentMethodsKillSwitchService service(MockClient client) =>
        PaymentMethodsKillSwitchService(
            client: client, url: 'https://dash.example/config/pm.json');

    test('returns the fetched config and bypasses caches', () async {
      late http.Request seen;
      final ks = await service(MockClient((req) async {
        seen = req;
        return http.Response(jsonEncode({'disabled': ['EBIRRKAAFI']}), 200);
      })).fetch();

      expect(ks.isMethodDisabled('EBIRRKAAFI'), isTrue);
      expect(ks.isMethodDisabled('QPAY'), isFalse);
      expect(seen.url.queryParameters, contains('t'));
      expect(seen.headers['Cache-Control'], contains('no-store'));
    });

    test('falls back to QPay-off on HTTP error, bad JSON or network error',
        () async {
      final responses = <Future<http.Response> Function()>[
        () async => http.Response('nope', 404),
        () async => http.Response('<html>', 200),
        () async => throw http.ClientException('offline'),
      ];
      for (final respond in responses) {
        final ks = await service(MockClient((_) => respond())).fetch();
        expect(ks.isMethodDisabled('QPAY'), isTrue);
        expect(ks.message, PaymentMethodsKillSwitch.defaultMessage);
      }
    });

    test('empty URL enables every method without a request', () async {
      var calls = 0;
      final ks = await PaymentMethodsKillSwitchService(
        url: '',
        client: MockClient((_) async {
          calls++;
          return http.Response('{}', 200);
        }),
      ).fetch();
      expect(calls, 0);
      expect(ks.isMethodDisabled('QPAY'), isFalse);
      expect(ks.qpayQrDisabled, isFalse);
      expect(ks.qpayRtpDisabled, isFalse);
    });
  });
}
