import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '/app_state.dart';
import '/backend/backend.dart';
import '/backend/observation_repository.dart';
import '/flutter_flow/risk_isolate.dart';

/// Key used for the user's live GPS location briefing (as opposed to a saved
/// field, which uses its field id).
const String kCurrentLocationBriefingKey = 'current';

/// Raw risk-tile payload fetched from Firestore (or its offline cache).
class RiskTileData {
  RiskTileData({
    required this.riskScore,
    required this.precip,
    required this.soilMoisture,
    required this.ndvi,
    required this.lst,
    required this.windU,
    required this.windV,
    required this.monthOfYear,
    required this.gridDate,
  });

  final double riskScore;
  final double precip;
  final double soilMoisture;
  final double ndvi;
  final double lst;
  final double windU;
  final double windV;
  final double monthOfYear;
  final String gridDate;
}

/// Fetches the ML risk tile covering [lat]/[lng]. Reads from Firestore, which
/// transparently serves from its offline cache when there's no signal (so a
/// previously-visited area still resolves). Returns null when no tile is
/// available (e.g. an unvisited area while offline).
Future<RiskTileData?> fetchRiskTileForLocation(double lat, double lng) async {
  try {
    final tileLat = (lat / 0.25).round() * 0.25;
    final tileLng = (lng / 0.25).round() * 0.25;
    final docId = '${tileLat.toStringAsFixed(2)}_${tileLng.toStringAsFixed(2)}';
    final col = FirebaseFirestore.instance.collection('riskTiles');

    final exactSnap = await col.doc(docId).get();
    Map<String, dynamic>? tileData;

    if (exactSnap.exists) {
      tileData = exactSnap.data();
    } else {
      final nearbyDocIds = [
        '${(tileLat - 0.25).toStringAsFixed(2)}_${(tileLng - 0.25).toStringAsFixed(2)}',
        '${(tileLat - 0.25).toStringAsFixed(2)}_${tileLng.toStringAsFixed(2)}',
        '${(tileLat - 0.25).toStringAsFixed(2)}_${(tileLng + 0.25).toStringAsFixed(2)}',
        '${tileLat.toStringAsFixed(2)}_${(tileLng - 0.25).toStringAsFixed(2)}',
        '${tileLat.toStringAsFixed(2)}_${(tileLng + 0.25).toStringAsFixed(2)}',
        '${(tileLat + 0.25).toStringAsFixed(2)}_${(tileLng - 0.25).toStringAsFixed(2)}',
        '${(tileLat + 0.25).toStringAsFixed(2)}_${tileLng.toStringAsFixed(2)}',
        '${(tileLat + 0.25).toStringAsFixed(2)}_${(tileLng + 0.25).toStringAsFixed(2)}',
      ];
      final qs =
          await col.where(FieldPath.documentId, whereIn: nearbyDocIds).get();
      if (qs.docs.isNotEmpty) {
        double bestDist = double.infinity;
        for (final d in qs.docs) {
          final data = d.data();
          final dLat = (data['lat'] as num?)?.toDouble() ?? 0.0;
          final dLng = (data['lng'] as num?)?.toDouble() ?? 0.0;
          final dist = pow(dLat - lat, 2) + pow(dLng - lng, 2);
          if (dist < bestDist) {
            bestDist = dist.toDouble();
            tileData = data;
          }
        }
      }
    }

    if (tileData == null) return null;
    final features = tileData['features'] as Map<String, dynamic>? ?? {};
    return RiskTileData(
      riskScore: (tileData['risk_score'] as num?)?.toDouble() ?? 0.0,
      precip: (features['precip'] as num?)?.toDouble() ?? 0.0,
      soilMoisture: (features['soil_moisture'] as num?)?.toDouble() ?? 0.0,
      ndvi: (features['ndvi'] as num?)?.toDouble() ?? 0.0,
      lst: (features['lst'] as num?)?.toDouble() ?? 0.0,
      windU: (features['wind_u'] as num?)?.toDouble() ?? 0.0,
      windV: (features['wind_v'] as num?)?.toDouble() ?? 0.0,
      monthOfYear: (features['month_of_year'] as num?)?.toDouble() ?? 0.0,
      gridDate: tileData['grid_date'] as String? ?? '',
    );
  } catch (e) {
    debugPrint('[riskBriefing] tile fetch error: $e');
    return null;
  }
}

double applyRiskPresetMultiplier(double raw) {
  final preset = FFAppState().riskPreset;
  double multiplier;
  switch (preset) {
    case 'conservative':
      multiplier = 1.3;
      break;
    case 'aggressive':
      multiplier = 0.7;
      break;
    default:
      multiplier = 1.0;
  }
  return (raw * multiplier).clamp(0.0, 1.0);
}

/// A self-contained, cacheable snapshot of the risk picture for one location
/// (the user's GPS position or a saved field). Persisted to SharedPreferences
/// so the Risk tab renders fully offline.
class FieldBriefing {
  FieldBriefing({
    required this.key,
    required this.lat,
    required this.lng,
    required this.score,
    required this.mlScore,
    required this.hasMl,
    required this.precip,
    required this.soilMoisture,
    required this.ndvi,
    required this.lst,
    required this.windU,
    required this.windV,
    required this.monthOfYear,
    required this.gridDate,
    required this.maturityScore,
    required this.behaviourScore,
    required this.breedingScore,
    required this.distanceScore,
    required this.computedAtMillis,
  });

  final String key;
  final double lat;
  final double lng;
  final double score;
  final double mlScore;
  final bool hasMl;
  final double precip;
  final double soilMoisture;
  final double ndvi;
  final double lst;
  final double windU;
  final double windV;
  final double monthOfYear;
  final String gridDate;
  final double maturityScore;
  final double behaviourScore;
  final double breedingScore;
  final double distanceScore;
  final int computedAtMillis;

  DateTime get computedAt =>
      DateTime.fromMillisecondsSinceEpoch(computedAtMillis);

  Map<String, dynamic> toJson() => {
        'key': key,
        'lat': lat,
        'lng': lng,
        'score': score,
        'mlScore': mlScore,
        'hasMl': hasMl,
        'precip': precip,
        'soilMoisture': soilMoisture,
        'ndvi': ndvi,
        'lst': lst,
        'windU': windU,
        'windV': windV,
        'monthOfYear': monthOfYear,
        'gridDate': gridDate,
        'maturityScore': maturityScore,
        'behaviourScore': behaviourScore,
        'breedingScore': breedingScore,
        'distanceScore': distanceScore,
        'computedAt': computedAtMillis,
      };

  factory FieldBriefing.fromJson(Map<String, dynamic> j) => FieldBriefing(
        key: (j['key'] ?? '').toString(),
        lat: (j['lat'] as num?)?.toDouble() ?? 0.0,
        lng: (j['lng'] as num?)?.toDouble() ?? 0.0,
        score: (j['score'] as num?)?.toDouble() ?? 0.0,
        mlScore: (j['mlScore'] as num?)?.toDouble() ?? 0.0,
        hasMl: j['hasMl'] == true,
        precip: (j['precip'] as num?)?.toDouble() ?? 0.0,
        soilMoisture: (j['soilMoisture'] as num?)?.toDouble() ?? 0.0,
        ndvi: (j['ndvi'] as num?)?.toDouble() ?? 0.0,
        lst: (j['lst'] as num?)?.toDouble() ?? 0.0,
        windU: (j['windU'] as num?)?.toDouble() ?? 0.0,
        windV: (j['windV'] as num?)?.toDouble() ?? 0.0,
        monthOfYear: (j['monthOfYear'] as num?)?.toDouble() ?? 0.0,
        gridDate: (j['gridDate'] ?? '').toString(),
        maturityScore: (j['maturityScore'] as num?)?.toDouble() ?? 0.0,
        behaviourScore: (j['behaviourScore'] as num?)?.toDouble() ?? 0.0,
        breedingScore: (j['breedingScore'] as num?)?.toDouble() ?? 0.0,
        distanceScore: (j['distanceScore'] as num?)?.toDouble() ?? 0.0,
        computedAtMillis: (j['computedAt'] as num?)?.toInt() ?? 0,
      );
}

/// Computes and caches per-location risk briefings so the Risk tab and saved
/// "My Fields" work with no signal.
class RiskBriefingService {
  RiskBriefingService._internal();
  static final RiskBriefingService _instance =
      RiskBriefingService._internal();
  factory RiskBriefingService() => _instance;

  /// Bumped whenever any cached briefing changes, so widgets can rebuild.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  final Map<String, FieldBriefing> _memory = {};

  String _prefsKey(String key) => 'ff_fieldBriefing_$key';

  /// Returns the cached briefing for [key], loading from SharedPreferences if
  /// not yet in memory. Returns null when nothing has been cached.
  FieldBriefing? cached(String key) {
    if (_memory.containsKey(key)) return _memory[key];
    try {
      final raw = FFAppState().prefs.getString(_prefsKey(key));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final b = FieldBriefing.fromJson(decoded);
        _memory[key] = b;
        return b;
      }
    } catch (e) {
      debugPrint('[riskBriefing] cache read failed: $e');
    }
    return null;
  }

  void _persist(FieldBriefing b) {
    _memory[b.key] = b;
    try {
      FFAppState().prefs.setString(_prefsKey(b.key), jsonEncode(b.toJson()));
    } catch (e) {
      debugPrint('[riskBriefing] cache write failed: $e');
    }
    revision.value++;
  }

  void remove(String key) {
    _memory.remove(key);
    try {
      FFAppState().prefs.remove(_prefsKey(key));
    } catch (_) {}
    revision.value++;
  }

  /// Snapshots a briefing for the current GPS location directly from the
  /// values [updateRiskScores] already wrote into app state — no extra network.
  void snapshotCurrentFromAppState(double lat, double lng) {
    final s = FFAppState();
    final b = FieldBriefing(
      key: kCurrentLocationBriefingKey,
      lat: lat,
      lng: lng,
      score: s.blendedRiskScore,
      mlScore: s.mlRiskScore,
      hasMl: s.mlGridDate.isNotEmpty,
      precip: s.mlPrecip,
      soilMoisture: s.mlSoilMoisture,
      ndvi: s.mlNdvi,
      lst: s.mlLst,
      windU: s.mlWindU,
      windV: s.mlWindV,
      monthOfYear: s.mlMonthOfYear,
      gridDate: s.mlGridDate,
      maturityScore: s.MaturityScore,
      behaviourScore: s.BehaviourScore,
      breedingScore: s.BreedingScore,
      distanceScore: s.DistanceScore,
      computedAtMillis: DateTime.now().millisecondsSinceEpoch,
    );
    _persist(b);
  }

  /// Fetches a fresh briefing for an arbitrary location (used for saved
  /// fields). Requires network for the tile; the heuristic reuses the shared
  /// observation cache. Returns null on failure (caller keeps showing cache).
  Future<FieldBriefing?> refreshForLocation({
    required String key,
    required double lat,
    required double lng,
  }) async {
    try {
      final tile = await fetchRiskTileForLocation(lat, lng);
      final bool hasMl = tile != null;

      final observations =
          ObservationRepository().cachedObservations ?? const [];
      final serialized = observations
          .map((r) => <String, dynamic>{
                'lat': r.location?.latitude,
                'lon': r.location?.longitude,
                'obsDateMillis': r.obsDate?.millisecondsSinceEpoch,
                'maturity': r.maturity,
                'behaviour': r.behaviour,
                'breeding': r.breeding,
              })
          .toList();

      final result = await compute(calculateLocustRiskFromSerialized, {
        'observations': serialized,
        'userLat': lat,
        'userLon': lng,
      });

      final double heuristicScore = result['risk'] ?? 0.0;
      final double mlScore =
          hasMl ? applyRiskPresetMultiplier(tile.riskScore) : 0.0;

      double blended;
      if (hasMl && heuristicScore > 0) {
        blended = (0.6 * mlScore + 0.4 * heuristicScore).clamp(0.0, 1.0);
      } else if (hasMl) {
        blended = mlScore;
      } else {
        blended = heuristicScore;
      }
      if (blended < 0.01) blended = 0.01;

      final b = FieldBriefing(
        key: key,
        lat: lat,
        lng: lng,
        score: blended,
        mlScore: mlScore,
        hasMl: hasMl,
        precip: tile?.precip ?? 0.0,
        soilMoisture: tile?.soilMoisture ?? 0.0,
        ndvi: tile?.ndvi ?? 0.0,
        lst: tile?.lst ?? 0.0,
        windU: tile?.windU ?? 0.0,
        windV: tile?.windV ?? 0.0,
        monthOfYear: tile?.monthOfYear ?? 0.0,
        gridDate: tile?.gridDate ?? '',
        maturityScore: result['maturityScore'] ?? 0.0,
        behaviourScore: result['behaviourScore'] ?? 0.0,
        breedingScore: result['breedingScore'] ?? 0.0,
        distanceScore: result['distanceScore'] ?? 0.0,
        computedAtMillis: DateTime.now().millisecondsSinceEpoch,
      );
      _persist(b);
      return b;
    } catch (e) {
      debugPrint('[riskBriefing] refreshForLocation failed: $e');
      return null;
    }
  }

  /// Opportunistically refresh every saved field (best-effort, online only).
  Future<void> refreshAllSavedFields() async {
    for (final f in FFAppState().savedFields) {
      await refreshForLocation(key: f.id, lat: f.lat, lng: f.lng);
    }
  }
}
