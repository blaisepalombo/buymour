import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

import 'place_names.dart';

/// The city at a location, like "Rexburg, ID", from Google's geocoder in
/// the Maps script that web/index.html already loads. Needs the Geocoding
/// API allowed on the web key. Null when it can't tell.
Future<String?> cityNameForLocation(double latitude, double longitude) async {
  try {
    final google = globalContext.getProperty<JSObject?>('google'.toJS);
    final maps = google?.getProperty<JSObject?>('maps'.toJS);
    if (maps == null) return null;
    final library = await maps
        .callMethod<JSPromise<JSObject>>('importLibrary'.toJS, 'geocoding'.toJS)
        .toDart;
    final geocoder = library
        .getProperty<JSFunction>('Geocoder'.toJS)
        .callAsConstructor<JSObject>();
    final request = {
      'location': {'lat': latitude, 'lng': longitude},
    }.jsify()!;
    final response = await geocoder
        .callMethod<JSPromise<JSObject>>('geocode'.toJS, request)
        .toDart;

    String? city;
    String? state;
    final results = response.getProperty<JSArray<JSObject>>('results'.toJS);
    for (final result in results.toDart) {
      final components = result.getProperty<JSArray<JSObject>>(
        'address_components'.toJS,
      );
      for (final component in components.toDart) {
        final types = component
            .getProperty<JSArray<JSString>>('types'.toJS)
            .toDart
            .map((type) => type.toDart);
        if (city == null && types.contains('locality')) {
          city = component.getProperty<JSString>('long_name'.toJS).toDart;
        }
        if (state == null && types.contains('administrative_area_level_1')) {
          state = component.getProperty<JSString>('short_name'.toJS).toDart;
        }
      }
      if (city != null && state != null) break;
    }
    return formatCityLabel(city, state);
  } catch (error) {
    debugPrint('Could not name the shopper location: $error');
    return null;
  }
}
