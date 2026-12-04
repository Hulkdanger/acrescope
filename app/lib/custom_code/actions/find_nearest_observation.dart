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

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'dart:math' as math;
import '/backend/observation_repository.dart';
import '/app_localizations.dart';

/// Finds the nearest observation to [userLocation] within the last 30 days,
/// skipping "NO LOCUST"; writes a message to App State and returns it.
/// Eliminates map allocations and runs natively on the main thread.
Future<String> findNearestObservation(
  BuildContext context,
  LatLng? userLocation,
) async {
  const na = 'N/A';

  try {
    if (userLocation == null) {
      final msg = t('location_unavailable');
      _writeToAppState(msg);
      return msg;
    }

    // Short-circuit on the in-memory TTL cache. Nearest-observation rarely
    // changes within minutes and the underlying Firestore query touches up
    // to 30 days of locustObservations, which can be tens of thousands of
    // documents in busy seasons.
    final cached =
        FFAppState().readNearestObservationCache(userLocation);
    if (cached != null) {
      debugPrint('[Nearest] cache hit');
      _writeToAppState(cached);
      return cached;
    }

    final cutoff = DateTime.now().subtract(const Duration(days: 30));
    debugPrint('[Nearest] cutoff (>=): ${cutoff.toIso8601String()}');

    final records = ObservationRepository().cachedObservations ?? 
                    await ObservationRepository().awaitObservations();

    if (records.isEmpty) {
      final msg = t('no_observations_found');
      _writeToAppState(msg);
      return msg;
    }

    double? bestKm;
    String bestBehaviour = na;
    String bestMaturity = na;

    for (final doc in records) {
      if (doc.obsDate == null || doc.obsDate!.isBefore(cutoff)) continue;
      
      final typeVal = (doc.snapshotData['RAMSES_Locust_Type'] ?? '').toString().toUpperCase();
      if (typeVal == 'NO LOCUST') continue;

      final loc = doc.location;
      if (loc == null) continue;

      final dk = _distanceKm(userLocation, LatLng(loc.latitude, loc.longitude));
      if (bestKm == null || dk < bestKm) {
        bestKm = dk;
        bestBehaviour = _firstNonEmptyString(doc.snapshotData,
            const ['Behaviour', 'behavior', 'behaviour', 'Behavior'],
            fallback: na);
        bestMaturity = _firstNonEmptyString(doc.snapshotData,
            const ['Maturity', 'maturity', 'Breeding', 'breeding'],
            fallback: na);
      }
    }

    String msg;
    if (bestKm == null) {
      msg = t('no_valid_locations');
    } else {
      msg = t('nearest_observation_distance').replaceAll('{distance}', bestKm.toStringAsFixed(2));
    }

    FFAppState().writeNearestObservationCache(userLocation, msg);
    _writeToAppState(msg);
    return msg;
  } catch (e, st) {
    final msg = 'Error: ${e.toString()}';
    debugPrint('[Nearest] ERROR: $e');
    debugPrint(st.toString());
    _writeToAppState(msg);
    return msg;
  }
}

void _writeToAppState(String value) {
  FFAppState().update(() {
    FFAppState().nearestObservationText = value;
  });
}

double _distanceKm(LatLng a, LatLng b) {
  const R = 6371.0;
  final dLat = (b.latitude - a.latitude) * (math.pi / 180);
  final dLon = (b.longitude - a.longitude) * (math.pi / 180);
  final la1 = a.latitude * (math.pi / 180);
  final la2 = b.latitude * (math.pi / 180);
  final a_val = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(la1) * math.cos(la2) * math.sin(dLon / 2) * math.sin(dLon / 2);
  final c = 2 * math.atan2(math.sqrt(a_val), math.sqrt(1 - a_val));
  return R * c;
}

String _firstNonEmptyString(Map<String, dynamic> data, List<String> keys,
    {String fallback = '—'}) {
  for (final k in keys) {
    final v = data[k];
    if (v != null) {
      final s = v.toString().trim();
      if (s.isNotEmpty) return s;
    }
  }
  return fallback;
}
