import 'package:courier_app/features/hudhud_delivery/data/hudhud_delivery_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HudhudTransfer', () {
    test('parses the documented transfer response', () {
      final t = HudhudTransfer.fromResponse({
        'status': 200,
        'data': {
          'id': 123,
          'awb': 'HE20240001',
          'status': 'hudhud_delivery',
          'handoffStatus': 'confirmed',
          'deliveryStatus': 'in_transit',
          'trackingNumber': 'HD202400001',
          'riderName': 'John Doe',
          'riderPhone': '+251911234567',
          'vehiclePlate': 'AA-12345',
          'riderStatus': 'En route to delivery',
          'deliveryFee': 50.00,
          'codAmount': '1500',
          'totalDue': 1550.00,
          'bundleId': null,
          'handoffConfirmedAt': '2024-01-15T11:00:00Z',
        },
      })!;
      expect(t.id, 123);
      expect(t.status, 'HUDHUD_DELIVERY');
      expect(t.trackingNumber, 'HD202400001');
      expect(t.hasRider, isTrue);
      expect(t.handoffConfirmed, isTrue);
      expect(t.vehiclePlate, 'AA-12345');
      expect(t.codAmount, 1500);
      expect(t.total, 1550);
      expect(t.bundleId, isNull);
    });

    test('reads snake_case and a nested rider; computes total', () {
      final t = HudhudTransfer.fromJson({
        'transfer_status': 'RIDER_ASSIGNED',
        'rider': {'name': 'Abebe', 'phone': '0911', 'plate': 'B-1'},
        'delivery_fee': 40,
        'cod_amount': 100,
      }, awb: 'HE9')!;
      expect(t.awb, 'HE9');
      expect(t.riderName, 'Abebe');
      expect(t.riderPhone, '0911');
      expect(t.vehiclePlate, 'B-1');
      expect(t.handoffConfirmed, isFalse);
      expect(t.total, 140);
    });

    test('null when there is no status', () {
      expect(HudhudTransfer.fromResponse({'status': 200, 'data': {}}), isNull);
      expect(HudhudTransfer.fromResponse(null), isNull);
      expect(HudhudTransfer.fromJson({'awb': 'X'}), isNull);
    });
  });

  test('TransferRequest leaves out unknown pickup and empty instructions', () {
    const r = TransferRequest(
      deliveryLocation: ' https://maps.google.com/?q=9,38 ',
      deliveryLatitude: 9.0192,
      deliveryLongitude: 38.7525,
      packageValue: 1500.004,
      packageWeight: 2.5,
      packageDescription: ' Phone ',
      specialInstructions: '  ',
    );
    expect(r.toJson(), {
      'deliveryLocation': 'https://maps.google.com/?q=9,38',
      'deliveryLatitude': 9.0192,
      'deliveryLongitude': 38.7525,
      'packageValue': 1500.0,
      'packageWeight': 2.5,
      'packageDescription': 'Phone',
    });
    const withPickup = TransferRequest(
      deliveryLocation: 'x',
      deliveryLatitude: 1,
      deliveryLongitude: 2,
      pickupLatitude: 9.022,
      pickupLongitude: 38.7469,
      packageValue: 0,
      packageWeight: 1,
      packageDescription: 'd',
      specialInstructions: 'Call before delivery',
    );
    expect(withPickup.toJson()['pickupLatitude'], 9.022);
    expect(withPickup.toJson()['pickupLongitude'], 38.7469);
    expect(withPickup.toJson()['specialInstructions'], 'Call before delivery');
  });

  group('Coverage', () {
    test('deliverable body', () {
      final c = Coverage.fromJson({
        'status': 200,
        'deliverable': true,
        'same_city_as_branch': true,
        'message': 'HudHud Delivery available for this location',
      });
      expect(c.deliverable, isTrue);
      expect(c.sameCityAsBranch, isTrue);
    });

    test('422 CITY_NOT_SERVED body', () {
      final c = Coverage.fromJson({
        'status': 422,
        'code': 'CITY_NOT_SERVED',
        'deliverable': false,
        'message': "HudHud Delivery does not serve this branch's city yet.",
      });
      expect(c.deliverable, isFalse);
      expect(c.code, HudhudError.cityNotServed);
    });

    test('without a deliverable flag, an error code means not deliverable',
        () {
      expect(Coverage.fromJson({'code': 'CITY_NOT_SERVED'}).deliverable, isFalse);
      expect(Coverage.fromJson({'status': 200}).deliverable, isTrue);
      expect(
          Coverage.fromJson({
            'data': {'deliverable': false}
          }).deliverable,
          isFalse);
    });
  });

  test('DeliveryEstimate', () {
    final e = DeliveryEstimate.fromResponse({
      'status': 200,
      'data': {
        'estimated_cost': 50.00,
        'currency': 'ETB',
        'estimated_distance': 5.2,
        'estimated_duration': 20,
      },
    })!;
    expect(e.cost, 50);
    expect(e.distanceKm, 5.2);
    expect(e.durationMin, 20);
    expect(DeliveryEstimate.fromResponse({'data': {}}), isNull);
  });

  group('BundleCandidate', () {
    test('parses candidates', () {
      final list = BundleCandidate.listFromResponse({
        'enabled': true,
        'candidates': [
          {'awb': 'HE2', 'description': 'Clothing', 'codAmount': 500.00},
          {'awb': 'HE3', 'description': 'Books', 'codAmount': 0},
          {'description': 'no awb'},
        ],
      });
      expect(list.map((c) => c.awb), ['HE2', 'HE3']);
      expect(list.first.codAmount, 500);
    });

    test('empty when disabled or malformed', () {
      expect(
          BundleCandidate.listFromResponse({
            'enabled': false,
            'candidates': [
              {'awb': 'HE2'}
            ],
          }),
          isEmpty);
      expect(BundleCandidate.listFromResponse(null), isEmpty);
      expect(BundleCandidate.listFromResponse({'candidates': 'x'}), isEmpty);
    });
  });

  test('BundleResult', () {
    final r = BundleResult.fromResponse({
      'status': 200,
      'message': 'Bundle created successfully',
      'bundleId': 'BUNDLE-001',
      'shipments': [
        {'awb': 'HE1', 'status': 'REQUESTED', 'deliveryFee': 16.67, 'bundleId': 'BUNDLE-001'},
        {'awb': 'HE2', 'status': 'REQUESTED', 'deliveryFee': 16.67},
        {'awb': 'HE3', 'status': 'REQUESTED', 'deliveryFee': 16.66},
      ],
    });
    expect(r.bundleId, 'BUNDLE-001');
    expect(r.shipments.map((s) => s.deliveryFee), [16.67, 16.67, 16.66]);
    expect(r.shipments.first.bundleId, 'BUNDLE-001');
  });

  test('PendingReturn', () {
    final list = PendingReturn.listFromResponse({
      'status': 200,
      'data': [
        {
          'awb': 'HE1',
          'status': 'return_pending',
          'riderName': 'John Doe',
          'riderPhone': '+251911234567',
          'returnRecordedBy': 'HudHud Delivery',
          'failureReason': 'CUSTOMER_NOT_AVAILABLE',
        },
      ],
    });
    expect(list, hasLength(1));
    expect(list.first.status, 'RETURN_PENDING');
    expect(list.first.failureReason, 'CUSTOMER_NOT_AVAILABLE');
    expect(PendingReturn.listFromResponse({'data': null}), isEmpty);
  });

  test('ShipmentPrefill.weightKg only for kg quantities', () {
    expect(const ShipmentPrefill(qty: 2.5, unit: 'kg').weightKg, 2.5);
    expect(const ShipmentPrefill(qty: 3, unit: 'KG').weightKg, 3);
    expect(const ShipmentPrefill(qty: 3).weightKg, 3);
    expect(const ShipmentPrefill(qty: 3, unit: 'pcs').weightKg, isNull);
    expect(const ShipmentPrefill(qty: 0, unit: 'kg').weightKg, isNull);
  });
}
