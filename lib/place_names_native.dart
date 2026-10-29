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

/// The street address at a map pin. Null when it can't tell.
Future<PinAddress?> addressForLocation(
  double latitude,
  double longitude,
) async {
  try {
    final placemarks = await Geocoding().placemarkFromCoordinates(
      latitude,
      longitude,
    );
    for (final place in placemarks) {
      final address = formatStreetAddress(
        street: place.street,
        city: place.locality,
        state: place.administrativeArea,
        postalCode: place.postalCode,
      );
      if (address != null) return (address: address, city: place.locality);
    }
  } catch (error) {
    debugPrint('Could not find the address at the pin: $error');
  }
  return null;
}

/// Where a typed address is, so the map can open there. Null when it can't
/// tell.
Future<({double latitude, double longitude})?> locationForAddress(
  String address,
) async {
  try {
    final locations = await Geocoding().locationFromAddress(address);
    if (locations.isNotEmpty) {
      final first = locations.first;
      return (latitude: first.latitude, longitude: first.longitude);
    }
  } catch (error) {
    debugPrint('Could not find the typed address: $error');
  }
  return null;
}
