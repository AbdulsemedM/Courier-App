import 'package:courier_app/features/hudhud_delivery/logic/maps_link_parser.dart';
import 'package:courier_app/features/hudhud_delivery/logic/transfer_rules.dart';
import 'package:geolocator/geolocator.dart';

/// Result of trying to read the phone's position for the pickup point.
class PickupFix {
  const PickupFix({this.position, this.note});

  /// Null when the position could not be read; the backend then uses the
  /// branch's coordinates.
  final LatLng? position;

  /// Why [position] is null, for display.
  final String? note;
}

/// Reads the current position (high accuracy, 8 s timeout, doc "Browser
/// Geolocation"), asking for permission if needed. Never throws.
Future<PickupFix> readPickupLocation() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return const PickupFix(note: 'Location is off on this phone');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return const PickupFix(note: 'Location permission not granted');
    }

    Position? position;
    try {
      position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
    } catch (_) {
      position = await Geolocator.getLastKnownPosition();
    }
    if (position == null ||
        !isValidCoordinate(position.latitude, position.longitude)) {
      return const PickupFix(note: 'Could not read the phone location');
    }
    return PickupFix(position: LatLng(position.latitude, position.longitude));
  } catch (_) {
    return const PickupFix(note: 'Could not read the phone location');
  }
}
