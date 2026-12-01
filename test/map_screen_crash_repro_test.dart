/// Reproduction test for MapScreen crash / theme-related issues.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:safenav_cavite/src/features/map/data/services/campus_map_parser.dart';

void main() {
  test('CampusMapParser initialize completes without throwing on missing HTML asset', () async {
    final parser = CampusMapParser.instance;
    parser.clearCache();
    await parser.initialize();
    expect(parser.isInitialized, isTrue);
    expect(parser.rooms, isEmpty);
  });

  test('CampusMapParser clearCache resets state', () {
    final parser = CampusMapParser.instance;
    parser.clearCache();
    expect(parser.isInitialized, isFalse);
    expect(parser.totalRoomCount, 0);
  });

  test('LatLng construction does not throw', () {
    expect(() => LatLng(0, 0), returnsNormally);
    expect(LatLng(14.3, 121.0), isA<LatLng>());
  });
}
