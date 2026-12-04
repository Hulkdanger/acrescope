import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import '/backend/backend.dart';

/// Centralized data repository to fetch observations once and share them across
/// HomePageWidget, ReportsWidget, FirestoreMap, and findNearestObservation.
class ObservationRepository {
  static final ObservationRepository _instance = ObservationRepository._internal();
  factory ObservationRepository() => _instance;
  ObservationRepository._internal();

  /// A cached broadcast stream of recent observations.
  Stream<List<LocustObservationsRecord>>? _recentObservationsStream;

  /// Holds the most recent snapshot data for fast synchronous access.
  List<LocustObservationsRecord>? _cachedObservations;

  /// Maximum number of documents to keep in memory for the centralized cache.
  static const int _cacheLimit = 2000;

  /// Starts listening to recent locust observations or returns the existing stream.
  Stream<List<LocustObservationsRecord>> getRecentObservationsStream() {
    if (_recentObservationsStream != null) {
      return _recentObservationsStream!;
    }

    final cutoff = DateTime.now().subtract(const Duration(days: 120));
    
    // Subscribe to Firestore directly; RLS and security rules are enforced natively.
    // Exclude "NO LOCUST" survey records locally to bypass strict Android Firestore 
    // multi-inequality limitations on real-time streams.
    _recentObservationsStream = queryLocustObservationsRecord(
      queryBuilder: (q) => q
          .where('obsDate', isGreaterThanOrEqualTo: Timestamp.fromDate(cutoff))
          .orderBy('obsDate', descending: true),
      limit: _cacheLimit,
    ).map((records) {
      final filtered = records.where((r) {
        final typeVal = (r.snapshotData['RAMSES_Locust_Type'] ?? '').toString().toUpperCase();
        return typeVal != 'NO LOCUST';
      }).toList();
      _cachedObservations = filtered;
      return filtered;
    }).asBroadcastStream();

    return _recentObservationsStream!;
  }

  /// Returns the currently cached observations, or null if not yet loaded.
  List<LocustObservationsRecord>? get cachedObservations => _cachedObservations;
  
  /// Await the first load if not ready.
  Future<List<LocustObservationsRecord>> awaitObservations() async {
    if (_cachedObservations != null) {
      return _cachedObservations!;
    }
    return await getRecentObservationsStream().first;
  }

  void clear() {
    _recentObservationsStream = null;
    _cachedObservations = null;
  }
}
