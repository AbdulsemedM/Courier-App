import 'package:courier_app/features/pay_by_awb/presentation/widgets/process_payment_dialog.dart';
import 'package:courier_app/features/payment/collect_payment.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('collectPaymentBlockReason', () {
    String? reason({
      String? status = 'PENDING',
      String? mode = 'CASH',
      int? user = 10,
      int? receiver = 20,
      bool qpayDone = false,
    }) =>
        collectPaymentBlockReason(
          paymentStatus: status,
          paymentMode: mode,
          userBranchId: user,
          receiverBranchId: receiver,
          fullyPaidViaQpay: qpayDone,
        );

    test('already paid is blocked', () {
      expect(reason(status: 'SUCCESS'), contains('already paid'));
      expect(reason(status: 'paid'), contains('already paid'));
      expect(reason(qpayDone: true), contains('already paid'));
    });

    test('pending or failed non-COD can be paid from any branch', () {
      expect(reason(status: 'PENDING'), isNull);
      expect(reason(status: 'FAILED'), isNull);
      expect(reason(status: null), isNull);
    });

    test('COD only at the destination branch', () {
      expect(reason(mode: 'COD', user: 20, receiver: 20), isNull);
      expect(reason(mode: 'COD', user: 10, receiver: 20),
          contains('destination branch'));
      expect(reason(mode: 'Cash on Delivery', user: 10, receiver: 20),
          contains('destination branch'));
      expect(reason(mode: 'COD', user: null, receiver: 20), isNotNull);
      expect(reason(mode: 'COD', user: 20, receiver: null), isNotNull);
    });
  });

  test('payer phone: required for wallets, optional for Pesapal, none for CASH/QPAY',
      () {
    for (final m in ['EBIRRCOOP', 'ebirrkaafi', 'WAAFI']) {
      expect(processPaymentRequiresPayerAccount(m), isTrue, reason: m);
      expect(processPaymentAcceptsPayerAccount(m), isTrue, reason: m);
    }
    expect(processPaymentRequiresPayerAccount('PESAPAL'), isFalse);
    expect(processPaymentAcceptsPayerAccount('PESAPAL'), isTrue);
    for (final m in ['CASH', 'qpay']) {
      expect(processPaymentRequiresPayerAccount(m), isFalse, reason: m);
      expect(processPaymentAcceptsPayerAccount(m), isFalse, reason: m);
    }
  });

  test('remainder methods after a QPay partial payment', () {
    expect(qpayRemainderMethods, {'QPAY', 'EBIRRCOOP', 'EBIRRKAAFI'});
  });
}
