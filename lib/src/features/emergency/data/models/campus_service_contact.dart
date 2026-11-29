/// SAFENAV CAVITE - Campus Service Contact Model
///
/// Data model for documents in the `emergency_contacts` Firestore collection.
/// Used exclusively by the Emergency Screen "Call for help" buttons.
///
/// Field mapping from Firestore document:
///   name        → contact name (button label)
///   phoneNumber → phone number (used when initiating a call)
///   role        → role (displayed in button caption)
///   type        → service category (used to match buttons: fire/hospital/police/security)
///   isActive    → active status (inactive contacts are excluded)
///   displayOrder → display priority (contacts sorted ascending)
///
/// This model is separate from the personal ICE contact model and from the
/// legacy CampusEmergencyContact model used by the Evacuation Route screen.
library;

/// A campus service contact read from the `emergency_contacts` collection.
///
/// All fields are nullable-safe: missing or invalid values fall back to
/// defaults, so a single malformed document cannot crash parsing or
/// bring down the Emergency Screen.
class CampusServiceContact {
  const CampusServiceContact({
    required this.id,
    required this.name,
    required this.role,
    required this.phoneNumber,
    required this.type,
    required this.isActive,
    required this.displayOrder,
  });

  /// Firestore document ID.
  final String id;

  /// Display name of the service (e.g. "Fire Station").
  final String name;

  /// Role/caption shown on the button (e.g. "Fireman").
  final String role;

  /// Phone number used when initiating a call.
  final String phoneNumber;

  /// Service category used to match buttons: fire, hospital, police, security.
  final String type;

  /// Whether the contact is active and should be displayed.
  final bool isActive;

  /// Display priority for sorting contacts (lower = shown first).
  final int displayOrder;

  /// Creates a [CampusServiceContact] from a Firestore document snapshot.
  ///
  /// Missing or invalid fields are replaced with defaults; no field access
  /// throws, so a malformed document cannot crash parsing.
  factory CampusServiceContact.fromDocument(String id, Map<String, dynamic> data) {
    return CampusServiceContact(
      id: id,
      name: _asString(data['name']),
      role: _asString(data['role']),
      phoneNumber: _asString(data['phoneNumber']),
      type: _asString(data['type']),
      isActive: _asBool(data['isActive']),
      displayOrder: _asInt(data['displayOrder']),
    );
  }

  /// Whether this contact matches the Fire Station button (type == 'fire').
  bool get isFire => type == 'fire';

  /// Whether this contact matches the Hospital button (type == 'hospital').
  bool get isHospital => type == 'hospital';

  /// Whether this contact matches the Police Station button (type == 'police').
  bool get isPolice => type == 'police';

  /// Whether this contact matches the Campus Security button (type == 'security').
  bool get isSecurity => type == 'security';

  static String _asString(dynamic value) {
    if (value is String) return value;
    return '';
  }

  static bool _asBool(dynamic value) {
    if (value is bool) return value;
    return false;
  }

  static int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return 0;
  }
}
