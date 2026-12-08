import 'package:courier_app/features/payment/pesapal/pesapal_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('pesapalRedirectUrl', () {
    test('reads redirectUrl from a JSON-string message', () {
      final url = pesapalRedirectUrl({
        'status': 200,
        'message':
            '{"orderTrackingId":"abc","redirectUrl":"https://pay.pesapal.com/iframe/x?id=1"}',
      });
      expect(url.toString(), 'https://pay.pesapal.com/iframe/x?id=1');
    });

    test('reads redirectUrl from an object message', () {
      final url = pesapalRedirectUrl({
        'message': {'redirectUrl': ' https://pay.pesapal.com/y '}
      });
      expect(url.toString(), 'https://pay.pesapal.com/y');
    });

    test('null when missing, not JSON, or not an absolute http(s) URL', () {
      expect(pesapalRedirectUrl({'message': 'Payment initiated'}), isNull);
      expect(pesapalRedirectUrl({'message': '{}'}), isNull);
      expect(pesapalRedirectUrl({'message': {'redirectUrl': ''}}), isNull);
      expect(
          pesapalRedirectUrl({
            'message': {'redirectUrl': 'javascript:alert(1)'}
          }),
          isNull);
      expect(
          pesapalRedirectUrl({
            'message': {'redirectUrl': '/relative/path'}
          }),
          isNull);
      expect(pesapalRedirectUrl(null), isNull);
      expect(pesapalRedirectUrl('x'), isNull);
    });
  });
}
