import '/app_localizations.dart';

/// Normalizes a raw backend code string into a translation-key component.
///
/// Examples:
///   "ISOLATED"      → "ISOLATED"
///   "Scattered"     → "SCATTERED"
///   "N/A"           → "NA"
///   "Hopper/Nymph"  → "HOPPER_NYMPH"
///   "Not Breeding"  → "NOT_BREEDING"
///   "Guinea-Bissau" → "GUINEA_BISSAU"
String _normalizeCode(String raw) {
  var s = raw.trim();
  if (s.toUpperCase() == 'N/A') return 'NA';
  s = s
      .toUpperCase()
      .replaceAll(RegExp(r'[\s/\-]+'), '_')
      .replaceAll(RegExp(r'[^A-Z0-9_]'), '')
      .replaceAll(RegExp(r'_+'), '_');
  if (s.startsWith('_')) s = s.substring(1);
  if (s.endsWith('_')) s = s.substring(0, s.length - 1);
  return s;
}

/// Returns a localized label for a backend **behaviour** code.
///
/// Falls back to the raw value when no translation key exists.
String tBehaviour(String raw) {
  if (raw.isEmpty) return t('na');
  final key = 'behaviour_${_normalizeCode(raw)}';
  final result = t(key);
  return result == key ? raw : result;
}

/// Returns a localized label for a backend **maturity** code.
///
/// Handles pipe-separated values like `"Mature | Immature"` by translating
/// each part independently.
String tMaturity(String raw) {
  if (raw.isEmpty) return t('na');
  // Handle pipe-separated compound values.
  if (raw.contains('|')) {
    return raw
        .split('|')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .map((s) => tMaturity(s))
        .join(' | ');
  }
  final key = 'maturity_${_normalizeCode(raw)}';
  final result = t(key);
  return result == key ? raw : result;
}

/// Returns a localized label for a backend **breeding** code.
String tBreeding(String raw) {
  if (raw.isEmpty) return t('na');
  final key = 'breeding_${_normalizeCode(raw)}';
  final result = t(key);
  return result == key ? raw : result;
}

/// Returns a localized label for a **life stage** code
/// (e.g. "Hopper band", "Mature adult").
///
/// Falls back to the raw value when no translation key exists.
String tLifeStage(String raw) {
  if (raw.isEmpty) return t('na');
  final key = 'lifestage_${_normalizeCode(raw)}';
  final result = t(key);
  return result == key ? raw : result;
}

/// Returns a localized label for a **density / size** code
/// (e.g. "Dense band", "Large infestation").
///
/// Falls back to the raw value when no translation key exists.
String tDensity(String raw) {
  if (raw.isEmpty) return t('na');
  final key = 'density_${_normalizeCode(raw)}';
  final result = t(key);
  return result == key ? raw : result;
}

/// Returns a localized label for a **country** name.
///
/// Countries not in the translation map fall back to the raw English name,
/// which is a reasonable default for most country names.
String tCountry(String raw) {
  if (raw.isEmpty) return t('unknown');
  final key = 'country_${_normalizeCode(raw)}';
  final result = t(key);
  return result == key ? raw : result;
}
