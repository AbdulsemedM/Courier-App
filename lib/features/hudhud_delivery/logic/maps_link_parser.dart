import 'package:courier_app/features/hudhud_delivery/logic/transfer_rules.dart';
import 'package:http/http.dart' as http;

class LatLng {
  const LatLng(this.latitude, this.longitude);
  final double latitude;
  final double longitude;

  @override
  bool operator ==(Object other) =>
      other is LatLng &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);

  @override
  String toString() =>
      '${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}';
}

const _num = r'(-?\d{1,3}(?:\.\d+)?)';

// Most specific first: `!3d…!4d…` is the dropped pin itself, while `@…` is
// only the map's centre.
final _patterns = <RegExp>[
  RegExp('!3d$_num!4d$_num'),
  RegExp('[?&](?:q|query|ll|destination|daddr|center)=(?:loc:)?$_num'
      r'(?:,|%2C)\s*(?:\+|%20)?'
      '$_num',
      caseSensitive: false),
  RegExp('/place/$_num(?:,|%2C)\\+?$_num'),
  RegExp('/search/$_num(?:,|%2C)\\+?$_num'),
  RegExp('@$_num,$_num'),
  RegExp('^\\s*$_num\\s*,\\s*$_num\\s*\$'),
];

/// Coordinates from a Google Maps link or a plain `lat,lng` text, or null.
LatLng? parseMapsLink(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;
  for (final p in _patterns) {
    for (final m in p.allMatches(text)) {
      final lat = double.tryParse(m.group(1)!);
      final lng = double.tryParse(m.group(2)!);
      if (isValidCoordinate(lat, lng)) return LatLng(lat!, lng!);
    }
  }
  return null;
}

/// Whether [input] is a short link that must be expanded first.
bool isShortMapsLink(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null) return false;
  final host = uri.host.toLowerCase();
  return host == 'maps.app.goo.gl' ||
      host == 'goo.gl' && uri.path.startsWith('/maps') ||
      host == 'g.co' && uri.path.startsWith('/kgs');
}

/// Like [parseMapsLink], but also expands short links (`maps.app.goo.gl/…`)
/// by following up to [maxHops] redirects without loading the page.
Future<LatLng?> resolveMapsLink(
  String input, {
  http.Client? client,
  int maxHops = 5,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final direct = parseMapsLink(input);
  if (direct != null) return direct;
  if (!isShortMapsLink(input)) return null;

  final c = client ?? http.Client();
  try {
    var url = Uri.parse(input.trim());
    for (var hop = 0; hop < maxHops; hop++) {
      final req = http.Request('GET', url)..followRedirects = false;
      final res = await c.send(req).timeout(timeout);
      await res.stream.drain<void>();
      final location = res.headers['location'];
      if (location == null || location.isEmpty) return null;
      final next = url.resolve(location);
      final decoded = Uri.decodeFull(next.toString());
      final found = parseMapsLink(decoded) ?? parseMapsLink(next.toString());
      if (found != null) return found;
      url = next;
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    if (client == null) c.close();
  }
}
