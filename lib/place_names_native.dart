import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';

import 'place_names.dart';

/// The city at a location, like "Rexburg, ID", from the phone's own
/// geocoder (free, no API key). Null when it can't tell.
Future<String?> cityNameForLocation(double latitude, double longitude) async {
  try {
    final placemarks = await Geocoding().placemarkFromCoordinates(
      latitude,
      longitude,
    );
    for (final place in placemarks) {
      final label = formatCityLabel(
        place.locality ?? place.subAdministrativeArea,
        place.administrativeArea,
      );
      if (label != null) return label;
    }
  } catch (error) {
    debugPrint('Could not name the shopper location: $error');
  }
  return null;
}
