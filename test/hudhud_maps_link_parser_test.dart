import 'package:courier_app/features/hudhud_delivery/logic/maps_link_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const addis = LatLng(9.0192, 38.7525);

  group('parseMapsLink', () {
    test('reads every supported Google Maps form', () {
      for (final link in [
        'https://www.google.com/maps/@9.0192,38.7525,17z',
        'https://maps.google.com/?q=9.0192,38.7525',
        'https://www.google.com/maps?q=9.0192,38.7525',
        'https://www.google.com/maps/search/?api=1&query=9.0192%2C38.7525',
        'https://www.google.com/maps/dir/?api=1&destination=9.0192,38.7525',
        'https://maps.google.com/maps?ll=9.0192,38.7525&z=16',
        'https://www.google.com/maps/place/9.0192,38.7525',
        'https://www.google.com/maps/search/9.0192,+38.7525',
        '9.0192, 38.7525',
        '  9.0192,38.7525 ',
      ]) {
        expect(parseMapsLink(link), addis, reason: link);
      }
    });

    test('prefers the dropped pin (!3d!4d) over the map centre (@)', () {
      expect(
        parseMapsLink(
          'https://www.google.com/maps/place/Bole/@9.0000,38.7000,15z/'
          'data=!3m1!4b1!4m6!3m5!1s0x0:0x0!8m2!3d9.0192!4d38.7525',
        ),
        addis,
      );
    });

    test('handles negative coordinates', () {
      expect(
        parseMapsLink('https://www.google.com/maps/@-1.2921,36.8219,12z'),
        const LatLng(-1.2921, 36.8219),
      );
    });

    test('rejects text without valid coordinates', () {
      for (final bad in [
        '',
        'Bole, Addis Ababa',
        'https://www.google.com/maps/place/Bole+Medhanialem',
        'https://www.google.com/maps/@0,0,3z',
        'https://www.google.com/maps/@95.1,38.7,3z',
        '9.0192',
      ]) {
        expect(parseMapsLink(bad), isNull, reason: bad);
      }
    });
  });

  group('isShortMapsLink', () {
    test('detects short links only', () {
      expect(isShortMapsLink('https://maps.app.goo.gl/ABC123'), isTrue);
      expect(isShortMapsLink('https://goo.gl/maps/ABC123'), isTrue);
      expect(isShortMapsLink('https://goo.gl/other'), isFalse);
      expect(isShortMapsLink('https://www.google.com/maps/@9,38,3z'), isFalse);
      expect(isShortMapsLink('not a link'), isFalse);
    });
  });

  group('resolveMapsLink', () {
    test('returns direct coordinates without a request', () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('', 200);
      });
      expect(
        await resolveMapsLink('https://maps.google.com/?q=9.0192,38.7525',
            client: client),
        addis,
      );
      expect(calls, 0);
    });

    test('follows short-link redirects until coordinates appear', () async {
      final seen = <Uri>[];
      final client = MockClient((req) async {
        seen.add(req.url);
        if (req.url.host == 'maps.app.goo.gl') {
          return http.Response('', 302, headers: {
            'location': 'https://www.google.com/maps/place/Somewhere',
          });
        }
        return http.Response('', 302, headers: {
          'location':
              'https://www.google.com/maps/place/Somewhere/@9.0192,38.7525,17z',
        });
      });
      expect(
        await resolveMapsLink('https://maps.app.goo.gl/ABC123', client: client),
        addis,
      );
      expect(seen, hasLength(2));
    });

    test('null when the redirect chain has no coordinates or fails', () async {
      final noCoords = MockClient((_) async => http.Response('', 200));
      expect(
        await resolveMapsLink('https://maps.app.goo.gl/X', client: noCoords),
        isNull,
      );
      final failing =
          MockClient((_) async => throw http.ClientException('offline'));
      expect(
        await resolveMapsLink('https://maps.app.goo.gl/X', client: failing),
        isNull,
      );
    });

    test('stops after maxHops', () async {
      var calls = 0;
      final loop = MockClient((req) async {
        calls++;
        return http.Response('', 302,
            headers: {'location': 'https://maps.app.goo.gl/next$calls'});
      });
      expect(
        await resolveMapsLink('https://maps.app.goo.gl/X',
            client: loop, maxHops: 3),
        isNull,
      );
      expect(calls, 3);
    });
  });
}
