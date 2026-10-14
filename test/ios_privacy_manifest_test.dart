import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS declares every location purpose string required by the app', () {
    final infoPlist = File('ios/Runner/Info.plist').readAsStringSync();

    expect(
      '<key>NSLocationWhenInUseUsageDescription</key>'.allMatches(infoPlist),
      hasLength(1),
    );
    expect(
      '<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>'.allMatches(
        infoPlist,
      ),
      hasLength(1),
    );
  });
}
