import 'package:courier_app/features/payment/data/payment_initiate_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only a body status of 200 is accepted', () {
    expect(initiateBodyError({'status': 200, 'message': 'ok'}), isNull);
    expect(initiateBodyError({'status': '200'}), isNull);
  });

  test('missing, non-200 or non-object bodies are failures', () {
    final failed = initiateBodyError({'status': 'FAILED', 'message': 'Till closed'});
    expect(failed?.message, 'Till closed');
    expect(failed?.statusCode, 500);
    expect(initiateBodyError({'message': 'ok'}), isNotNull);
    expect(initiateBodyError({'status': 400, 'message': 'Bad'})?.statusCode, 400);
    expect(initiateBodyError('SUCCESS')?.message, 'Payment was not accepted');
  });
}
