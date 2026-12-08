import 'package:courier_app/features/payment/qpay/qpay_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('payableAmount', () {
    test('takes the first positive finite field in priority order', () {
      expect(payableAmount({'netFee': 0, 'totalAmount': '400.5', 'price': 9}),
          400.5);
      expect(payableAmount({'netFee': 120, 'totalAmount': 400}), 120);
      expect(payableAmount({'discountedTotal': -1, 'finalPrice': 'x', 'amount': 7}),
          7);
      expect(payableAmount({}), isNull);
    });
  });

  group('QpayQr.fromResponse', () {
    test('prefers qrValue and reads data envelope', () {
      final qr = QpayQr.fromResponse({
        'status': 200,
        'data': {
          'qrValue': '000201010211abc',
          'qrCodeUrl': 'https://x/qr.png',
          'previousAttemptReplaced': true,
        },
      });
      expect(qr.payload, '000201010211abc');
      expect(qr.previousAttemptReplaced, isTrue);
    });

    test('split response: qrCode, amount, partner reference, no envelope', () {
      final qr = QpayQr.fromResponse({
        'qrCode': '0002010102xyz',
        'amount': 24500,
        'partnerQrReferenceCode': 'REF1',
      });
      expect(qr.payload, '0002010102xyz');
      expect(qr.amount, 24500);
      expect(qr.partnerReference, 'REF1');
      expect(qr.previousAttemptReplaced, isFalse);
    });

    test('rejects hudhud:// in any QR field, and empty payloads', () {
      expect(
          () => QpayQr.fromResponse({
                'data': {'qrValue': '0002...', 'qrCodeUrl': 'HudHud://pay/1'}
              }),
          throwsA(isA<QpayUnavailableException>()));
      expect(() => QpayQr.fromResponse({'data': {'qrValue': ' '}}),
          throwsA(isA<QpayUnavailableException>()));
    });
  });

  group('QpaySplitPlan', () {
    QpaySplitPlan plan(Map<String, dynamic> d) =>
        QpaySplitPlan.fromResponse({'data': d});

    test('parses fields and part paid/pending status', () {
      final p = plan({
        'total': 60000,
        'paid': '24500',
        'remaining': 35500,
        'maxPart': 25000,
        'splitRequired': true,
        'fullyPaid': false,
        'suggestedParts': [24900, 10600],
        'parts': [
          {'amount': 24500, 'status': 'part_paid'},
          {'amount': 100, 'status': 'PENDING'},
          {'amount': 50, 'paid': true, 'status': 'PENDING'},
        ],
      });
      expect(p.paid, 24500);
      expect(p.suggestedParts, [24900, 10600]);
      expect(p.parts.map((x) => x.isPaid), [true, false, true]);
      expect(p.hasPendingPart, isTrue);
      expect(p.needsSplitFlow, isTrue);
      expect(p.partiallyPaid, isTrue);
    });

    test('split flow when required or partly paid, never when fully paid', () {
      expect(plan({'splitRequired': true}).needsSplitFlow, isTrue);
      expect(plan({'paid': 10}).needsSplitFlow, isTrue);
      expect(plan({'splitRequired': false, 'paid': 0}).needsSplitFlow, isFalse);
      expect(plan({'splitRequired': true, 'paid': 10, 'fullyPaid': true})
          .needsSplitFlow, isFalse);
    });
  });

  group('QpaySplitRules', () {
    test('flags empty, over-cap, over-remaining and duplicate parts', () {
      final errors = QpaySplitRules.partErrors(
        [null, 0, 26000, 30000, 1000, 1000, 500],
        maxPart: 25000,
        remaining: 28000,
      );
      expect(errors[0], isNotNull);
      expect(errors[1], isNotNull);
      expect(errors[2], contains('Max'));
      expect(errors[3], contains('Max'));
      expect(errors[4], 'Same amount as another part');
      expect(errors[5], 'Same amount as another part');
      expect(errors[6], isNull);
    });

    test('over remaining when cap is higher', () {
      final e = QpaySplitRules.partErrors([600],
          maxPart: 25000, remaining: 500);
      expect(e.single, 'More than the remaining amount');
    });

    test('total must equal remaining within 0.01', () {
      expect(QpaySplitRules.totalMatches([24900, 10600], 35500), isTrue);
      expect(QpaySplitRules.totalMatches([24900, 10600.01], 35500), isTrue);
      expect(QpaySplitRules.totalMatches([24900, 10500], 35500), isFalse);
      expect(QpaySplitRules.totalMatches([24900, null], 24900), isFalse);
    });
  });

  group('RtpInstitution.listFromResponse', () {
    test('reads data only, normalizes, drops empties, sorts by name', () {
      final list = RtpInstitution.listFromResponse({
        'status': 200,
        'data': [
          {'name': 'Zemen', 'code': 'ZEMEETAA'},
          {'institutionName': 'Addis', 'institutionCode': 'ABSCETAA'},
          {'name': '', 'code': 'X'},
          {'name': 'NoCode'},
        ],
      });
      expect(list.map((b) => b.name), ['Addis', 'Zemen']);
      expect(list.first.code, 'ABSCETAA');
    });

    test('rejects bare arrays and institutions key', () {
      expect(() => RtpInstitution.listFromResponse([]), throwsFormatException);
      expect(
          () => RtpInstitution.listFromResponse({'institutions': []}),
          throwsFormatException);
    });
  });

  test('RTP account number must be 6-20 digits after stripping', () {
    expect(RtpRules.isValidAccount('1000 123-456'), isTrue);
    expect(RtpRules.isValidAccount('12345'), isFalse);
    expect(RtpRules.isValidAccount('1' * 21), isFalse);
    expect(RtpRules.digitsOnly('10-00 12'), '100012');
  });
}
