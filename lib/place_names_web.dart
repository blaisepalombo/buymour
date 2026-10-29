import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

import 'place_names.dart';

/// Results from Google's geocoder in the Maps script that web/index.html
/// already loads. Needs the Geocoding API allowed on the web key.
Future<List<JSObject>> _geocode(Map<String, Object> request) async {
  final google = globalContext.getProperty<JSObject?>('google'.toJS);
  final maps = google?.getProperty<JSObject?>('maps'.toJS);
  if (maps == null) return const [];
  final library = await maps
      .callMethod<JSPromise<JSObject>>('importLibrary'.toJS, 'geocoding'.toJS)
      .toDart;
  final geocoder = library
      .getProperty<JSFunction>('Geocoder'.toJS)
      .callAsConstructor<JSObject>();
  final response = await geocoder
      .callMethod<JSPromise<JSObject>>('geocode'.toJS, request.jsify())
      .toDart;
  return response.getProperty<JSArray<JSObject>>('results'.toJS).toDart;
}

/// The long name of the first part of [result] with [type], or the short
/// name when [short] is set.
String? _component(JSObject result, String type, {bool short = false}) {
  final components = result.getProperty<JSArray<JSObject>>(
    'address_components'.toJS,
  );
  for (final component in components.toDart) {
    final types = component
        .getProperty<JSArray<JSString>>('types'.toJS)
        .toDart
        .map((type) => type.toDart);
    if (types.contains(type)) {
      return component
          .getProperty<JSString>((short ? 'short_name' : 'long_name').toJS)
          .toDart;
    }
  }
  return null;
}

/// The city at a location, like "Rexburg, ID". Null when it can't tell.
Future<String?> cityNameForLocation(double latitude, double longitude) async {
  try {
    final results = await _geocode({
      'location': {'lat': latitude, 'lng': longitude},
    });
    String? city;
    String? state;
    for (final result in results) {
      city ??= _component(result, 'locality');
      state ??= _component(result, 'administrative_area_level_1', short: true);
      if (city != null && state != null) break;
    }
    return formatCityLabel(city, state);
  } catch (error) {
    debugPrint('Could not name the shopper location: $error');
    return null;
  }
}

/// The street address at a map pin. Null when it can't tell.
Future<PinAddress?> addressForLocation(
  double latitude,
  double longitude,
) async {
  try {
    final results = await _geocode({
      'location': {'lat': latitude, 'lng': longitude},
    });
    for (final result in results) {
      final number = _component(result, 'street_number');
      final route = _component(result, 'route', short: true);
      if (route == null) continue;
      final city = _component(result, 'locality');
      final address = formatStreetAddress(
        street: [number, route].whereType<String>().join(' '),
        city: city,
        state: _component(result, 'administrative_area_level_1', short: true),
        postalCode: _component(result, 'postal_code'),
      );
      if (address != null) return (address: address, city: city);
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
    final results = await _geocode({
      'address': address,
      'componentRestrictions': {'country': 'US'},
    });
    if (results.isEmpty) return null;
    final location = results.first
        .getProperty<JSObject>('geometry'.toJS)
        .getProperty<JSObject>('location'.toJS);
    final lat = location.callMethod<JSNumber>('lat'.toJS).toDartDouble;
    final lng = location.callMethod<JSNumber>('lng'.toJS).toDartDouble;
    return (latitude: lat, longitude: lng);
  } catch (error) {
    debugPrint('Could not find the typed address: $error');
    return null;
  }
}
