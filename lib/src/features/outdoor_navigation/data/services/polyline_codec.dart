/// SAFENAV CAVITE - Polyline Codec
///
/// Encodes/decodes Google polyline-encoded route geometry, as returned by
/// OSRM when `geometries=polyline` is requested.
///
/// Reference: https://developers.google.com/maps/documentation/utilities/polylinealgorithm
library;

/// Decode an encoded polyline string into a list of [latitude, longitude] pairs
/// (in degrees).
List<MapEntry<double, double>> decodePolyline(String encoded) {
  final points = <MapEntry<double, double>>[];
  int index = 0;
  final len = encoded.length;
  int lat = 0;
  int lng = 0;

  while (index < len) {
    // Decode latitude delta
    int b;
    int shift = 0;
    int result = 0;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1F) << shift;
      shift += 5;
    } while (b >= 0x20);
    lat += (result & 1) == 1 ? ~(result >> 1) : (result >> 1);

    // Decode longitude delta
    shift = 0;
    result = 0;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1F) << shift;
      shift += 5;
    } while (b >= 0x20);
    lng += (result & 1) == 1 ? ~(result >> 1) : (result >> 1);

    points.add(MapEntry(lat / 1e5, lng / 1e5));
  }

  return points;
}

/// Encode a list of [latitude, longitude] pairs into a Google polyline string.
String encodePolyline(List<MapEntry<double, double>> points) {
  final buffer = StringBuffer();
  int prevLat = 0;
  int prevLng = 0;

  for (final point in points) {
    final lat = (point.key * 1e5).round();
    final lng = (point.value * 1e5).round();

    final dLat = lat - prevLat;
    final dLng = lng - prevLng;

    buffer.writeAll([_encodeCoord(dLat), _encodeCoord(dLng)]);

    prevLat = lat;
    prevLng = lng;
  }

  return buffer.toString();
}

String _encodeCoord(int coord) {
  coord = coord < 0 ? ~(coord << 1) : (coord << 1);
  final buffer = StringBuffer();
  while (coord >= 0x20) {
    buffer.writeCharCode((0x20 | (coord & 0x1F)) + 63);
    coord >>= 5;
  }
  buffer.writeCharCode(coord + 63);
  return buffer.toString();
}
