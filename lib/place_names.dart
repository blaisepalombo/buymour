export 'place_names_native.dart'
    if (dart.library.js_interop) 'place_names_web.dart';

/// Builds "Rexburg, ID" from a city and a state (full name or code).
/// Returns null without a city.
String? formatCityLabel(String? city, String? state) {
  final cityName = city?.trim() ?? '';
  if (cityName.isEmpty) return null;
  final stateName = state?.trim() ?? '';
  if (stateName.isEmpty) return cityName;
  final code = _stateCodes[stateName.toLowerCase()] ?? stateName;
  return '$cityName, $code';
}

/// A street address found at a map pin, and the city it's in.
typedef PinAddress = ({String address, String? city});

/// Builds "123 Main St, Rexburg, ID 83440". Returns null without a street.
String? formatStreetAddress({
  String? street,
  String? city,
  String? state,
  String? postalCode,
}) {
  final streetName = street?.trim() ?? '';
  if (streetName.isEmpty) return null;
  final stateName = state?.trim() ?? '';
  final stateCode = _stateCodes[stateName.toLowerCase()] ?? stateName;
  final stateAndZip = [
    stateCode,
    postalCode?.trim() ?? '',
  ].where((part) => part.isNotEmpty).join(' ');
  return [
    streetName,
    city?.trim() ?? '',
    stateAndZip,
  ].where((part) => part.isNotEmpty).join(', ');
}

/// Whether a typed sale address seems to be in [city]. Unknown cities count
/// as a match, so hosts are only asked when the two clearly disagree.
bool addressIsInCity(String typedAddress, String? city) {
  final cityName = city?.trim().toLowerCase() ?? '';
  if (cityName.isEmpty) return true;
  return typedAddress.toLowerCase().contains(cityName);
}

const _stateCodes = {
  'alabama': 'AL',
  'alaska': 'AK',
  'arizona': 'AZ',
  'arkansas': 'AR',
  'california': 'CA',
  'colorado': 'CO',
  'connecticut': 'CT',
  'delaware': 'DE',
  'district of columbia': 'DC',
  'florida': 'FL',
  'georgia': 'GA',
  'hawaii': 'HI',
  'idaho': 'ID',
  'illinois': 'IL',
  'indiana': 'IN',
  'iowa': 'IA',
  'kansas': 'KS',
  'kentucky': 'KY',
  'louisiana': 'LA',
  'maine': 'ME',
  'maryland': 'MD',
  'massachusetts': 'MA',
  'michigan': 'MI',
  'minnesota': 'MN',
  'mississippi': 'MS',
  'missouri': 'MO',
  'montana': 'MT',
  'nebraska': 'NE',
  'nevada': 'NV',
  'new hampshire': 'NH',
  'new jersey': 'NJ',
  'new mexico': 'NM',
  'new york': 'NY',
  'north carolina': 'NC',
  'north dakota': 'ND',
  'ohio': 'OH',
  'oklahoma': 'OK',
  'oregon': 'OR',
  'pennsylvania': 'PA',
  'rhode island': 'RI',
  'south carolina': 'SC',
  'south dakota': 'SD',
  'tennessee': 'TN',
  'texas': 'TX',
  'utah': 'UT',
  'vermont': 'VT',
  'virginia': 'VA',
  'washington': 'WA',
  'west virginia': 'WV',
  'wisconsin': 'WI',
  'wyoming': 'WY',
};
