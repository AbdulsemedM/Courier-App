import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_models.dart';
import 'package:courier_app/features/hudhud_delivery/logic/transfer_rules.dart';
import 'package:courier_app/providers/api_exception.dart';
import 'package:flutter_test/flutter_test.dart';

HudhudTransfer _t(String status, {String? handoffStatus}) =>
    HudhudTransfer(awb: 'HE1', status: status, handoffStatus: handoffStatus);

void main() {
  group('stepFor', () {
    test('maps every documented status', () {
      expect(stepFor(null), TransferStep.request);
      expect(stepFor(_t('RETURNED')), TransferStep.request);
      expect(stepFor(_t('CREATE_PENDING')), TransferStep.awaitingRider);
      expect(stepFor(_t('REQUESTED')), TransferStep.awaitingRider);
      expect(stepFor(_t('RIDER_ASSIGNED')), TransferStep.awaitingRider);
      expect(stepFor(_t('HUDHUD_DELIVERY')), TransferStep.inTransit);
      expect(stepFor(_t('HANDOFF_CONFIRMED')), TransferStep.inTransit);
      expect(stepFor(_t('FAILED')), TransferStep.returnPending);
      expect(stepFor(_t('RETURN_PENDING')), TransferStep.returnPending);
      expect(stepFor(_t('DELIVERED')), TransferStep.delivered);
      expect(stepFor(_t('CANCELLED')), TransferStep.cancelled);
      expect(stepFor(_t('SOMETHING_NEW')), TransferStep.unknown);
    });

    test('a confirmed handoff counts as in transit before the status moves',
        () {
      expect(
        stepFor(_t('RIDER_ASSIGNED', handoffStatus: 'confirmed')),
        TransferStep.inTransit,
      );
    });
  });

  test('shouldPoll only while waiting for a rider or delivering', () {
    final polled =
        TransferStep.values.where(shouldPoll).toSet();
    expect(polled, {TransferStep.awaitingRider, TransferStep.inTransit});
  });

  group('codAmountFor (payment matrix)', () {
    double cod(String? mode, String? status, {double? codAmount}) =>
        codAmountFor(
          paymentModeName: mode,
          paymentStatus: status,
          totalAmount: 1500,
          netFee: 100,
          codAmount: codAmount,
        );

    test('unpaid COD: codAmount, else total', () {
      expect(cod('COD', 'PENDING', codAmount: 1200), 1200);
      expect(cod('COD', null), 1500);
      expect(cod('Cash on Delivery', 'UNPAID'), 1500);
    });
    test('unpaid CASH: the Express fee', () {
      expect(cod('CASH', 'PENDING'), 100);
    });
    test('paid or credit: nothing', () {
      expect(cod('COD', 'SUCCESS'), 0);
      expect(cod('CASH', 'PAID'), 0);
      expect(cod('CREDIT', 'PENDING'), 0);
      expect(cod(null, null), 0);
    });
  });

  test('isValidCoordinate', () {
    expect(isValidCoordinate(9.0192, 38.7525), isTrue);
    expect(isValidCoordinate(0, 38.7), isFalse);
    expect(isValidCoordinate(9, 0), isFalse);
    expect(isValidCoordinate(91, 38), isFalse);
    expect(isValidCoordinate(9, 181), isFalse);
    expect(isValidCoordinate(null, 38), isFalse);
    expect(isValidCoordinate(double.nan, 38), isFalse);
  });

  test('isSixDigitCode', () {
    expect(isSixDigitCode('123456'), isTrue);
    expect(isSixDigitCode(' 123456 '), isTrue);
    expect(isSixDigitCode('12345'), isFalse);
    expect(isSixDigitCode('12345a'), isFalse);
  });

  test('splitFee adds up exactly, extra cents first', () {
    expect(splitFee(50, 3), [16.67, 16.67, 16.66]);
    expect(splitFee(50, 1), [50]);
    expect(splitFee(10, 4), [2.5, 2.5, 2.5, 2.5]);
    expect(splitFee(10, 0), isEmpty);
  });

  group('HudhudError.from', () {
    test('reads code and attempts from the error body', () {
      final e = HudhudError.from(const ApiException(
        400,
        'Invalid OTP code',
        body: {
          'status': 400,
          'code': 'INVALID_OTP',
          'message': 'Invalid OTP code',
          'attempts_remaining': 4,
        },
      ));
      expect(e.code, HudhudError.invalidOtp);
      expect(e.attemptsRemaining, 4);
      expect(e.statusCode, 400);
      expect(e.locked, isFalse);
      expect(e.message, 'Invalid OTP code');
    });

    test('falls back to the attempts in the message', () {
      final e = HudhudError.from(const ApiException(
          400, 'Invalid return code. 0 attempts remaining.'));
      expect(e.attemptsRemaining, 0);
      expect(e.locked, isTrue);
      expect(e.code, isNull);
    });

    test('strips the Exception: prefix from other errors', () {
      expect(HudhudError.from(Exception('Offline')).message, 'Offline');
      expect(HudhudError.from('plain').message, 'plain');
    });
  });
}
