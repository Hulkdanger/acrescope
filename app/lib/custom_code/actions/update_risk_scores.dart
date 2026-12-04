// Automatic FlutterFlow imports
import '/backend/backend.dart';
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import '/actions/actions.dart' as action_blocks;
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart';
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'package:ff_commons/flutter_flow/lat_lng.dart';
import 'package:flutter/foundation.dart' show compute;
import '/flutter_flow/risk_isolate.dart';
import '/services/risk_briefing_service.dart';

double _applyPresetMultiplier(double raw) {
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

Future<bool> _fetchMlRisk(LatLng userLocation) async {
  try {
    // Shared tile fetch (also used by RiskBriefingService for saved fields).
    final tile = await fetchRiskTileForLocation(
        userLocation.latitude, userLocation.longitude);
    if (tile == null) return false;

    final state = FFAppState();
    state.mlRiskScore = tile.riskScore;
    state.mlPrecip = tile.precip;
    state.mlSoilMoisture = tile.soilMoisture;
    state.mlNdvi = tile.ndvi;
    state.mlLst = tile.lst;
    state.mlWindU = tile.windU;
    state.mlWindV = tile.windV;
    state.mlMonthOfYear = tile.monthOfYear;
    state.mlGridDate = tile.gridDate;

    return true;
  } catch (e) {
    print('[updateRiskScores] ML risk fetch error: $e');
    return false;
  }
}

Future<void> updateRiskScores(
  List<LocustObservationsRecord> observations,
  LatLng? userLocation,
) async {
  // 1. Fetch ML Risk
  bool hasMl = false;
  if (userLocation != null) {
    hasMl = await _fetchMlRisk(userLocation);
  }

  // 2. Serialize Firestore records into isolate-safe plain Maps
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

  // 3. Run heavy calculation on a background isolate
  final result = await compute(calculateLocustRiskFromSerialized, {
    'observations': serialized,
    'userLat': userLocation?.latitude,
    'userLon': userLocation?.longitude,
  });

  // 4. Write heuristic results back to app state (main thread, fast)
  double heuristicScore = (result['risk'] as double?) ?? 0.0;
  
  // 5. Blend: 60% ML + 40% heuristic (with fallback logic)
  final double mlScore = hasMl
      ? _applyPresetMultiplier(FFAppState().mlRiskScore)
      : 0.0;

  double blended;
  if (hasMl && heuristicScore > 0) {
    blended = (0.6 * mlScore + 0.4 * heuristicScore).clamp(0.0, 1.0);
  } else if (hasMl) {
    blended = mlScore;
  } else {
    blended = heuristicScore;
  }
  
  if (blended < 0.01) {
    blended = 0.01;
  }

  FFAppState().update(() {
    FFAppState().BehaviourScore = result['behaviourScore'] ?? 0.0;
    FFAppState().MaturityScore = result['maturityScore'] ?? 0.0;
    FFAppState().BreedingScore = result['breedingScore'] ?? 0.0;
    FFAppState().DistanceScore = result['distanceScore'] ?? 0.0;
    FFAppState().blendedRiskScore = blended;
  });

  // Snapshot the current-location briefing so the Risk tab can render it
  // offline later. No extra network — reuses the values just written above.
  if (userLocation != null) {
    RiskBriefingService().snapshotCurrentFromAppState(
        userLocation.latitude, userLocation.longitude);
  }
}
