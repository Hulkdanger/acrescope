import 'dart:convert';

/// A user-saved farm/field location ("My Field").
///
/// Stored as a JSON list in SharedPreferences via [FFAppState]. Kept
/// deliberately small so the whole collection round-trips cheaply.
class SavedField {
  const SavedField({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    required this.createdAtMillis,
  });

  final String id;
  final String name;
  final double lat;
  final double lng;
  final int createdAtMillis;

  SavedField copyWith({String? name, double? lat, double? lng}) => SavedField(
        id: id,
        name: name ?? this.name,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
        createdAtMillis: createdAtMillis,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'lat': lat,
        'lng': lng,
        'createdAt': createdAtMillis,
      };

  factory SavedField.fromJson(Map<String, dynamic> j) => SavedField(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        lat: (j['lat'] as num?)?.toDouble() ?? 0.0,
        lng: (j['lng'] as num?)?.toDouble() ?? 0.0,
        createdAtMillis: (j['createdAt'] as num?)?.toInt() ?? 0,
      );

  static String encodeList(List<SavedField> fields) =>
      jsonEncode(fields.map((f) => f.toJson()).toList());

  static List<SavedField> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((m) => SavedField.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
    } catch (_) {}
    return const [];
  }
}
