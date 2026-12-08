import 'package:courier_app/features/add_shipment/model/payment_method_model.dart';
import 'package:courier_app/features/add_shipment/model/payment_mode_model.dart';
import 'package:courier_app/features/payment/method_change/payment_method_change_api.dart';
import 'package:courier_app/features/payment/method_change/payment_method_change_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TellerStatus.fromResponse', () {
    test('reads tellerId / tellerStatus / isOpen from data', () {
      final t = TellerStatus.fromResponse({
        'status': 200,
        'data': {'tellerId': 101, 'tellerStatus': 'open', 'isOpen': true},
      });
      expect(t.tellerId, 101);
      expect(t.status, 'OPEN');
      expect(t.isActive, isTrue);
    });

    test('falls back to id and teller.id, and to the first list item', () {
      expect(TellerStatus.fromResponse({'data': {'id': '7'}}).tellerId, 7);
      expect(
          TellerStatus.fromResponse({
            'data': {
              'teller': {'id': 9}
            }
          }).tellerId,
          9);
      expect(
          TellerStatus.fromResponse({
            'data': [
              {'tellerId': 3}
            ]
          }).tellerId,
          3);
    });

    test('closed, inactive or missing tellers are not active', () {
      expect(TellerStatus.fromResponse({'data': {'tellerId': 1, 'isOpen': false}}).isActive,
          isFalse);
      expect(
          TellerStatus.fromResponse({'data': {'tellerId': 1, 'tellerStatus': 'CLOSED'}})
              .isActive,
          isFalse);
      expect(TellerStatus.fromResponse({'data': null}).isActive, isFalse);
      expect(TellerStatus.fromResponse('x').isActive, isFalse);
    });
  });

  test('PaymentMethodChange.listFromResponse tolerates common shapes', () {
    final list = PaymentMethodChange.listFromResponse({
      'data': [
        {
          'oldPaymentMode': {'code': 'COD'},
          'oldPaymentMethod': {'method': 'CASH'},
          'newPaymentMode': 'CASH',
          'newPaymentMethod': 'CASH',
          'changedBy': {'firstName': 'Abebe', 'lastName': 'K'},
          'reason': 'Paid cash after delivery',
          'createdAt': '2026-12-01',
        }
      ]
    });
    expect(list.single.from, 'COD / CASH');
    expect(list.single.to, 'CASH / CASH');
    expect(list.single.changedBy, 'Abebe K');
    expect(PaymentMethodChange.listFromResponse({'data': {'content': []}}), isEmpty);
    expect(PaymentMethodChange.listFromResponse(null), isEmpty);
  });

  group('methodChangeBlockReason', () {
    final cashMode = PaymentModeModel(id: 1, code: 'CASH');
    final codMode = PaymentModeModel(id: 2, code: 'COD');
    final cash = PaymentMethodModel(id: 1, method: 'CASH');
    const activeTeller = TellerStatus(tellerId: 101, isOpen: true);

    String? reason({
      String status = 'DEL',
      PaymentModeModel? mode,
      PaymentMethodModel? method,
      String text = 'Customer paid cash',
      TellerStatus teller = activeTeller,
      String currentMode = 'COD',
      String currentMethod = 'CASH',
    }) =>
        methodChangeBlockReason(
          shipmentStatus: status,
          newMode: mode,
          newMethod: method,
          currentModeCode: currentMode,
          currentMethodCode: currentMethod,
          reason: text,
          teller: teller,
        );

    test('COD to CASH with an active teller is allowed', () {
      expect(reason(mode: cashMode, method: cash), isNull);
    });

    test('only delivered shipments', () {
      expect(reason(status: 'ARR', mode: cashMode, method: cash),
          contains('delivered'));
    });

    test('needs mode, method, a real change and a reason', () {
      expect(reason(method: cash), contains('mode'));
      expect(reason(mode: cashMode), contains('method'));
      expect(reason(mode: codMode, method: cash), contains('already'));
      expect(reason(mode: cashMode, method: cash, text: '  '), contains('reason'));
    });

    test('CASH needs an active teller account', () {
      expect(reason(mode: cashMode, method: cash, teller: TellerStatus.none),
          contains('teller'));
      expect(
          reason(
              mode: cashMode,
              method: cash,
              teller: const TellerStatus(tellerId: 5, isOpen: false)),
          contains('teller'));
    });
  });
}
