// Automatic FlutterFlow imports
import '/backend/backend.dart';
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import '/actions/actions.dart' as action_blocks;
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import 'dart:math' as math;
import 'dart:math' show Point;
import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart'
    show compute, debugPrint, kDebugMode, kIsWeb;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmap;
import 'package:maplibre_gl/maplibre_gl.dart' as ml;
import '/app_localizations.dart';
import '/localization_helpers.dart';
import '/backend/observation_repository.dart';
import 'risk_vector_map_config.dart';

// ---------------------------------------------------------------------------
// Isolate-safe marker doc parsing (used with [compute](_parseMarkerDocsInIsolate))
// ---------------------------------------------------------------------------

const String _kIsoGeo = '_fg';
const String _kIsoTs = '_fts';

/// MapLibre fill paint by risk score (matches `_riskFillColor` buckets).
///
/// The high-zoom `risk_tiles` layer emits a `risk_score` MVT property; the
/// low-zoom `risk_tiles_low_zoom` source (z 0-4) emits `risk_score_max`.
/// `coalesce` lets a single fill layer paint both — a missing property
/// returns null and the next branch is tried. Last fallback is 0 (green).
const List<dynamic> _kRiskFillColorExpr = [
  'interpolate',
  ['linear'],
  [
    'coalesce',
    ['get', 'risk_score'],
    ['get', 'risk_score_max'],
    0.0,
  ],
  0.0,
  'rgba(76,175,80,0.25)',
  0.15,
  'rgba(76,175,80,0.25)',
  0.35,
  'rgba(255,193,7,0.30)',
  0.60,
  'rgba(255,152,0,0.35)',
  1.0,
  'rgba(244,67,54,0.40)',
];

/// MapLibre (especially iOS) can report [visibleCoordinateBounds] corners where
/// southwest.latitude > northeast.latitude. In profile/release, Dart asserts are
/// off, so [gmap.LatLngBounds] may hold that inverted range; naive min/max
/// viewport filtering then excludes every marker. Normalize to a true SW/NE box
/// (matching [gmap.LatLngBounds.contains] semantics, including antimeridian).
gmap.LatLngBounds _normalizeCornerBounds(
  double swLat,
  double swLng,
  double neLat,
  double neLng,
) {
  final minLat = math.min(swLat, neLat);
  final maxLat = math.max(swLat, neLat);
  if (swLng <= neLng) {
    final minLng = math.min(swLng, neLng);
    final maxLng = math.max(swLng, neLng);
    return gmap.LatLngBounds(
      southwest: gmap.LatLng(minLat, minLng),
      northeast: gmap.LatLng(maxLat, maxLng),
    );
  }
  return gmap.LatLngBounds(
    southwest: gmap.LatLng(minLat, swLng),
    northeast: gmap.LatLng(maxLat, neLng),
  );
}

gmap.LatLngBounds _normalizeGmapLatLngBounds(gmap.LatLngBounds b) {
  return _normalizeCornerBounds(
    b.southwest.latitude,
    b.southwest.longitude,
    b.northeast.latitude,
    b.northeast.longitude,
  );
}

gmap.LatLngBounds _gmapBoundsFromMl(ml.LatLngBounds b) {
  return _normalizeCornerBounds(
    b.southwest.latitude,
    b.southwest.longitude,
    b.northeast.latitude,
    b.northeast.longitude,
  );
}

String _hueToMarkerColorHex(double hue) {
  final c = HSVColor.fromAHSV(1.0, hue.clamp(0.0, 360.0), 0.88, 0.95).toColor();
  return '#${c.red.toRadixString(16).padLeft(2, '0')}'
      '${c.green.toRadixString(16).padLeft(2, '0')}'
      '${c.blue.toRadixString(16).padLeft(2, '0')}';
}

double _riskHueForMarker(String behaviour, String maturity) {
  final b = behaviour.toLowerCase();
  final m = maturity.toLowerCase();
  final bool high =
      (b.contains('group') || b.contains('band') || b.contains('swarm')) ||
          m.contains('adult');
  final bool low = b.contains('scattered') || b.contains('solitary');
  if (high) return 0.0;
  if (low) return 120.0;
  return 30.0;
}

/// Distance in km (matches [LocustObservationsWidget] risk logic).
double _haversineKmForSighting(
  double lat1,
  double lon1,
  double lat2,
  double lon2,
) {
  const double earthRadius = 6371.0;
  final dLat = (lat2 - lat1) * 0.017453292519943295;
  final dLon = (lon2 - lon1) * 0.017453292519943295;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * 0.017453292519943295) *
          math.cos(lat2 * 0.017453292519943295) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadius * c;
}

double _sightingMaturityWeight(String maturity) {
  switch (maturity) {
    case 'Mature':
      return 1.00;
    case 'Immature':
      return 0.70;
    case 'Hopper/Nymph':
      return 0.80;
    default:
      return 0.60;
  }
}

double _sightingBehaviourWeight(String behaviour) {
  switch (behaviour) {
    case 'Scattered':
    case 'Isolated':
      return 0.40;
    case 'Groups':
      return 0.65;
    case 'Swarms':
      return 1.00;
    default:
      return 0.60;
  }
}

double _sightingBreedingWeight(String breeding) {
  switch (breeding) {
    case 'Copulating':
      return 0.85;
    case 'Laying':
      return 1.00;
    default:
      return 0.70;
  }
}

/// Returns `Low` / `Medium` / `High` / `Unknown` — same bands as the reports list.
String _sightingRiskCategory(LocustObservationsRecord observation) {
  final userLocation = FFAppState().userLocation;
  if (userLocation == null) return 'Unknown';

  final obsDate = observation.obsDate;
  final loc = observation.location;
  if (obsDate == null || loc == null) return 'Unknown';

  final distance = _haversineKmForSighting(
    userLocation.latitude,
    userLocation.longitude,
    loc.latitude,
    loc.longitude,
  );

  final daysSince = DateTime.now().difference(obsDate).inDays.toDouble();
  if (daysSince > 120.0) return 'Low';

  const double timeHalfLife = 30.0;
  const double distanceHalfLife = 100.0;

  final distanceDecay = math.pow(2, -distance / distanceHalfLife).toDouble();
  final recencyDecay = math.pow(2, -daysSince / timeHalfLife).toDouble();

  final wm = _sightingMaturityWeight(
      observation.maturity.isNotEmpty ? observation.maturity : 'N/A');
  final wb = _sightingBehaviourWeight(
      observation.behaviour.isNotEmpty ? observation.behaviour : 'N/A');
  final wbr = _sightingBreedingWeight(
      observation.breeding.isNotEmpty ? observation.breeding : 'N/A');

  final severity = math.pow(wm * wb * wbr, 1.0 / 3.0).toDouble();
  final risk = 100.0 * distanceDecay * recencyDecay * severity;

  if (risk >= 60.0) return 'High';
  if (risk >= 30.0) return 'Medium';
  return 'Low';
}

String _tRiskCategory(String category) {
  switch (category) {
    case 'High':
      return t('risk_high');
    case 'Medium':
      return t('risk_medium');
    case 'Low':
      return t('risk_low');
    default:
      return t('unknown');
  }
}

Color _riskCategoryColor(String category) {
  switch (category) {
    case 'High':
      return Colors.red.shade700;
    case 'Medium':
      return Colors.orange.shade700;
    case 'Low':
      return Colors.green.shade700;
    default:
      return Colors.grey.shade600;
  }
}

/// Top-level for [compute] — parses primitive map representations of observations.
Map<String, dynamic> _parseMarkerDocsInIsolate(Map<String, dynamic> input) {
  final docs = input['docs'] as List<dynamic>;
  final cutoffMillis = input['cutoffMillis'] as int;

  int skippedNoGeo = 0;
  int skippedNoLocust = 0;
  final List<Map<String, dynamic>> entries = [];
  double? firstLat;
  double? firstLng;

  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December'
  ];

  for (int i = 0; i < docs.length; i++) {
    final data = docs[i] as Map<String, dynamic>;

    final obsMillis = data['obsDateMillis'] as int?;
    if (obsMillis == null || obsMillis < cutoffMillis) continue;

    final typeRaw = data['RAMSES_Locust_Type'];
    if (typeRaw is String && typeRaw == 'NO LOCUST') {
      skippedNoLocust++;
      continue;
    }

    final lat = data['lat'] as double?;
    final lng = data['lng'] as double?;
    if (lat == null || lng == null) {
      skippedNoGeo++;
      continue;
    }

    firstLat ??= lat;
    firstLng ??= lng;

    final behaviour = data['Behaviour'] as String;
    final maturity = data['Maturity'] as String;

    final dt = DateTime.fromMillisecondsSinceEpoch(obsMillis);
    final dateStr = '${months[dt.month - 1]} ${dt.day}, ${dt.year}';

    entries.add(<String, dynamic>{
      'docIndex': i,
      'lat': lat,
      'lng': lng,
      'behaviour': behaviour,
      'maturity': maturity,
      'dateStr': dateStr,
      'isUCG': data['isUCG'] as bool,
      'country': data['Country'] as String,
      'hue': _riskHueForMarker(behaviour, maturity),
    });
  }

  return <String, dynamic>{
    'entries': entries,
    'skippedNoGeo': skippedNoGeo,
    'skippedNoLocust': skippedNoLocust,
    'firstLat': firstLat,
    'firstLng': firstLng,
  };
}

/// Lightweight value object for a cached risk tile — keeps only the five
/// fields the UI actually reads instead of the full Firestore document.
class _RiskTileEntry {
  _RiskTileEntry({
    required this.lat,
    required this.lng,
    required this.riskScore,
    required this.features,
    required this.gridDate,
  });

  final double lat;
  final double lng;
  final double riskScore;
  final Map<String, dynamic> features;
  final String gridDate;

  factory _RiskTileEntry.fromFirestore(Map<String, dynamic> data) {
    return _RiskTileEntry(
      lat: (data['lat'] as num?)?.toDouble() ?? 0.0,
      lng: (data['lng'] as num?)?.toDouble() ?? 0.0,
      riskScore: (data['risk_score'] as num?)?.toDouble() ?? 0.0,
      features: Map<String, dynamic>.from(
          data['features'] as Map<String, dynamic>? ?? {}),
      gridDate: data['grid_date'] as String? ?? '',
    );
  }

  Map<String, dynamic> toDisplayMap() => {
        'lat': lat,
        'lng': lng,
        'risk_score': riskScore,
        'features': features,
        'grid_date': gridDate,
      };
}

/// Lightweight value object for a cached observation marker — holds only
/// the fields needed to build a visible `gmap.Marker` on demand.
class _MarkerEntry {
  _MarkerEntry({
    required this.lat,
    required this.lng,
    required this.behaviour,
    required this.maturity,
    required this.dateStr,
    required this.isUCG,
    required this.country,
    required this.hue,
    this.docRef,
    this.docRefId,
  });

  final double lat;
  final double lng;
  final String behaviour;
  final String maturity;
  final String dateStr;
  final bool isUCG;
  final String country;
  final double hue;
  final DocumentReference? docRef;
  /// Isolate-safe copy of [docRef.id] so it can travel through compute().
  final String? docRefId;
  // NOTE: raw Firestore cached data lives in _MapCache.markerCachedData (same
  // index as this entry) rather than here, so this class stays isolate-safe
  // for compute(). Firestore types (GeoPoint, Timestamp) can't cross isolate
  // boundaries and would cause silent compute() failures.
}

// Global cache to persist markers across widget rebuilds
class _MapCache {
  static final _MapCache _instance = _MapCache._internal();
  factory _MapCache() => _instance;
  _MapCache._internal();

  /// Lightweight marker data — actual `gmap.Marker` objects are only built
  /// for the visible viewport in `_rebuildVisibleMarkers`.
  List<_MarkerEntry>? markerEntries;

  /// Raw Firestore document data, one entry per [markerEntries] slot.
  /// Stored here (not in [_MarkerEntry]) so the list is never sent to
  /// the `compute()` isolate — Firestore types (`GeoPoint`, `Timestamp`)
  /// can't cross isolate boundaries and would cause silent failures.
  List<Map<String, dynamic>?>? markerCachedData;

  int? lastDaysFilter;
  DateTime? lastLoadTime;

  // Risk tile cache (keyed by doc ID) with hard cap for memory safety.
  // Risk tile entries are lightweight (~200 bytes each) so 4000 is only ~800KB.
  static const int _maxRiskTiles = 4000;
  final Map<String, _RiskTileEntry> riskTileData = {};
  DateTime? riskTilesLoadTime;

  /// Bounded set of "region keys" that have already been fetched from
  /// Firestore. Lifting this out of [_FirestoreMapState] means a tab switch
  /// or back-navigation that disposes the map widget (e.g. FAB → Community →
  /// home) does not re-issue the same paginated 1000-doc query when the
  /// map remounts on the same viewport.
  final Set<String> loadedRiskRegions = {};

  // Pre-processed marker icons for faster rendering
  final Map<String, gmap.BitmapDescriptor> _iconCache = {};

  void clear() {
    markerEntries = null;
    markerCachedData = null;
    lastDaysFilter = null;
    lastLoadTime = null;
  }

  void clearRiskTiles() {
    riskTileData.clear();
    riskTilesLoadTime = null;
    loadedRiskRegions.clear();
  }

  /// Insert a tile, evicting the oldest entries when the cap is exceeded.
  void putRiskTile(String docId, _RiskTileEntry entry) {
    riskTileData[docId] = entry;
    if (riskTileData.length > _maxRiskTiles) {
      final keysToRemove =
          riskTileData.keys.take(riskTileData.length - _maxRiskTiles).toList();
      for (final k in keysToRemove) {
        riskTileData.remove(k);
      }
    }
  }

  gmap.BitmapDescriptor getCachedIcon(double hue) {
    if (kIsWeb) return gmap.BitmapDescriptor.defaultMarker;

    final key = hue.toStringAsFixed(1);
    if (!_iconCache.containsKey(key)) {
      _iconCache[key] = gmap.BitmapDescriptor.defaultMarkerWithHue(hue);
    }
    return _iconCache[key]!;
  }

  bool shouldReload(int daysFilter) {
    if (markerEntries == null) return true;
    if (markerEntries!.isEmpty) return true;
    if (lastDaysFilter != daysFilter) return true;
    return false;
  }
}

/// Google Map with optimized lazy loading and persistent marker cache
class FirestoreMap extends StatefulWidget {
  const FirestoreMap({
    super.key,
    this.width,
    this.height,
    this.observations,
    this.centerCoordinates,
    this.defaultZoom,
    this.showLocation,
    this.showCompass,
    this.showMapToolbar,
    this.showTraffic,
    this.allowZoom,
    this.showZoomControls,
    this.onClickMarker,
    this.onBoundsChanged,
    this.onMarkerTapped,
    this.onMarkerDocTapped,
    this.isFullScreen,
    this.onExpandFullScreen,
  });

  final double? width;
  final double? height;
  final List<LocustObservationsRecord>? observations;
  final LatLng? centerCoordinates;
  final double? defaultZoom;
  final bool? showLocation;
  final bool? showCompass;
  final bool? showMapToolbar;
  final bool? showTraffic;
  final bool? allowZoom;
  final bool? showZoomControls;
  final Future Function()? onClickMarker;
  final Function(gmap.LatLngBounds)? onBoundsChanged;
  final Function(String)? onMarkerTapped;
  /// Called when a sighting marker is tapped, with the Firestore document ID
  /// for reliable matching. Preferred over [onMarkerTapped] lat/lng matching.
  final Function(String docRefId)? onMarkerDocTapped;
  final bool? isFullScreen;
  final VoidCallback? onExpandFullScreen;

  @override
  State<FirestoreMap> createState() => FirestoreMapState();
}

class FirestoreMapState extends State<FirestoreMap> {
  final _cache = _MapCache();
  gmap.GoogleMapController? _controller;
  ml.MapLibreMapController? _mlController;
  bool _mlStyleReady = false;
  late bool _showRiskOverlay;

  /// Incremented every time the MapLibre controller is torn down (fullscreen
  /// expand, widget disposal). Async callbacks capture the generation at the
  /// point they start and bail out if it has changed by the time they resume,
  /// preventing "used after dispose" crashes.
  int _mlGeneration = 0;

  bool get _useVectorRisk => !kIsWeb && RiskVectorMapConfig.enabled;
  final ValueNotifier<bool> _loadingMarkersNotifier = ValueNotifier(false);
  final ValueNotifier<bool> _loadingRiskTilesNotifier = ValueNotifier(false);
  int _loadGeneration = 0;
  int _riskLoadGeneration = 0;
  bool _mapInitialized = false;
  bool _isFullScreenOpen = false;
  String? _initError;
  int _markersLoaded = 0;
  int _totalMarkers = 0;

  Future<void> animateToLocation(double lat, double lng,
      {double zoom = 14.0}) async {
    if (_useVectorRisk && _mlController != null) {
      await _mlController!.animateCamera(
        ml.CameraUpdate.newCameraPosition(
          ml.CameraPosition(target: ml.LatLng(lat, lng), zoom: zoom),
        ),
      );
    } else if (_controller != null) {
      await _controller!.animateCamera(
        gmap.CameraUpdate.newCameraPosition(
          gmap.CameraPosition(target: gmap.LatLng(lat, lng), zoom: zoom),
        ),
      );
    }
  }

  /// First [_loadMarkersLazy] runs with a smaller limit so the visible
  /// viewport renders quickly; the full set is fetched after [onCameraIdle]
  /// or via a delayed background top-up. Tuned so the most recent
  /// observations land first (typical viewport on mobile shows ~100-300).
  static const int _initialMarkerLimit = 400;
  static const int _fullMarkerLimit = 1500;
  bool _markerFullLoadDone = false;

  // ValueNotifiers for marker/polygon sets — updates only rebuild the
  // GoogleMap, not the entire widget tree.
  final ValueNotifier<Set<gmap.Marker>> _markersNotifier =
      ValueNotifier(<gmap.Marker>{});
  final ValueNotifier<Set<gmap.Polygon>> _riskPolygonsNotifier =
      ValueNotifier(<gmap.Polygon>{});

  // Viewport-aware risk tile state. The set of already-fetched region keys
  // lives on [_MapCache] so it survives State rebuilds (see
  // [_MapCache.loadedRiskRegions]).
  gmap.LatLngBounds? _lastRiskBounds;
  Set<String> get _loadedRiskRegions => _cache.loadedRiskRegions;
  Timer? _cameraIdleDebounce;

  static const List<int> _dayOptions = [7, 30, 60, 90];
  int _daysFilter = 120;

  @override
  void initState() {
    super.initState();
    _showRiskOverlay = true;

    if (kDebugMode && RiskVectorMapConfig.enabled) {
      if (kIsWeb) {
        debugPrint(
          '[FirestoreMap] MapLibre MVT risk tiles are disabled on **web** '
          '(vector mode is mobile-only). Run on iOS Simulator/Android or a device '
          'with RISK_TILES_LAN_HOST / RISK_TILES_URL, or use Google Maps + Firestore risk here.',
        );
      }
      final t = RiskVectorMapConfig.tileUrlTemplate.toLowerCase();
      if (t.contains('127.0.0.1') || t.contains('localhost')) {
        debugPrint(
          '[FirestoreMap] RISK_TILES_URL uses loopback. On a **physical phone**, '
          '127.0.0.1 is the phone itself — Martin on your Mac is never reached. '
          'Use: flutter run --dart-define=RISK_TILES_LAN_HOST=<Mac LAN IP> '
          'or scripts/run_local_martin_device.sh (same Wi‑Fi as the Mac).',
        );
      }
    }

    if (!_cache.shouldReload(_daysFilter) && _cache.markerEntries != null) {
      print(
          '[FirestoreMap] INSTANT load: ${_cache.markerEntries!.length} entries from cache');
      _markersLoaded = _cache.markerEntries!.length;
      _daysFilter = _cache.lastDaysFilter ?? 30;
      _mapInitialized = true;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_mapInitialized) {
        _initializeMap();
      } else {
        // Cached — just refresh in background without blocking.
        _loadMarkersLazy();
      }
    });
  }

  @override
  void didUpdateWidget(covariant FirestoreMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_mapInitialized) return;
    if (_observationsPropChanged(oldWidget.observations, widget.observations)) {
      unawaited(_loadMarkersLazy());
    }
  }

  /// True when the parent passed a new observation batch (e.g. home page stream).
  static bool _observationsPropChanged(
    List<LocustObservationsRecord>? a,
    List<LocustObservationsRecord>? b,
  ) {
    if (identical(a, b)) return false;
    if ((a == null || a.isEmpty) && (b == null || b.isEmpty)) return false;
    if (a == null || b == null) return true;
    if (a.length != b.length) return true;
    return a.first.reference.id != b.first.reference.id ||
        a.last.reference.id != b.last.reference.id;
  }

  Future<void> _initializeMap() async {
    try {
      if (mounted) {
        setState(() {
          _mapInitialized = true;
          _initError = null;
        });
      }

      // Fire loaders for both markers and risk tiles.
      final futures = <Future<void>>[];
      futures.add(_loadMarkersLazy());
      if (_showRiskOverlay && !_useVectorRisk) {
        futures.add(_loadInitialRiskTiles());
      }
      if (futures.isNotEmpty) await Future.wait(futures);
    } catch (e) {
      print('[FirestoreMap] Initialization error: $e');
      if (mounted) {
        setState(() {
          _mapInitialized = false;
          _initError =
              'Failed to initialize map. Please ensure Google Maps API key is configured.';
        });
      }
    }
  }

  /// Pre-load risk tiles for the region around the center coordinates so they
  /// appear alongside (or even before) markers, not after a debounce delay.
  Future<void> _loadInitialRiskTiles() async {
    if (!_showRiskOverlay || _useVectorRisk) return;

    // Wait briefly for the map controller to become available.
    for (int i = 0; i < 10 && _controller == null && mounted; i++) {
      await Future.delayed(const Duration(milliseconds: 150));
    }
    if (_controller == null || !mounted) return;

    try {
      final bounds =
          _normalizeGmapLatLngBounds(await _controller!.getVisibleRegion());
      _lastRiskBounds = bounds;
      await _loadRiskTilesForBounds(bounds);
    } catch (e) {
      print('[FirestoreMap] _loadInitialRiskTiles error: $e');
    }
  }

  Future<void> _loadMarkersLazy({int? limitOverride}) async {
    if (!_mapInitialized) return;

    // Two-phase load: the initial call paints a recent slice quickly, a
    // follow-up call (after the viewport has rendered, or after camera
    // idle) tops up to the full set. Skip the second pass if it has
    // already finished for this filter window.
    final bool isInitialPhase = limitOverride == null;
    final int queryLimit = limitOverride ??
        (_markerFullLoadDone ? _fullMarkerLimit : _initialMarkerLimit);

    final int myGeneration = ++_loadGeneration;
    final int filterDays = _daysFilter;

    _loadingMarkersNotifier.value = true;
    _markersLoaded = 0;
    try {
      final DateTime now = DateTime.now();
      final DateTime cutoffDt = now.subtract(Duration(days: filterDays));

      // Prefer observations supplied by the parent (e.g. [HomePageWidget]'s
      // stream). Otherwise fall back to the repository singleton, which can
      // lag or disagree with what the parent already rendered.
      final List<LocustObservationsRecord> records;
      if (widget.observations != null) {
        records = widget.observations!;
      } else {
        records = ObservationRepository().cachedObservations ??
            await ObservationRepository().awaitObservations();
      }

      if (myGeneration != _loadGeneration) return;

      final validRecords = records
          .where((r) => r.obsDate != null && r.obsDate!.isAfter(cutoffDt))
          .toList();
      final limitedRecords = validRecords.take(queryLimit).toList();

      _totalMarkers = limitedRecords.length;

      if (limitedRecords.isEmpty) {
        _markersNotifier.value = {};
        _loadingMarkersNotifier.value = false;
        if (mounted) setState(() {});
        return;
      }

      print(
          '[FirestoreMap] Loaded ${limitedRecords.length} observation docs for last $filterDays days '
          '(source: ${widget.observations != null && widget.observations!.isNotEmpty ? "parent" : "repository"})');

      final List<Map<String, dynamic>> serializedDocs = limitedRecords
          .map((doc) => {
                'id': doc.reference.id,
                'obsDateMillis': doc.obsDate?.millisecondsSinceEpoch,
                'RAMSES_Locust_Type': doc.snapshotData['RAMSES_Locust_Type'],
                'lat': doc.location?.latitude,
                'lng': doc.location?.longitude,
                'Behaviour': doc.behaviour.isNotEmpty ? doc.behaviour : 'N/A',
                'Maturity': doc.maturity.isNotEmpty ? doc.maturity : 'N/A',
                'Country': doc.country.isNotEmpty ? doc.country : 'Unknown',
                'isUCG': doc.snapshotData['UCG'] == 'Yes',
              })
          .toList();

      if (myGeneration != _loadGeneration) return;

      final parsed = await compute(_parseMarkerDocsInIsolate, <String, dynamic>{
        'docs': serializedDocs,
        'cutoffMillis': cutoffDt.millisecondsSinceEpoch,
      });

      if (myGeneration != _loadGeneration) return;

      final rawEntries = parsed['entries'] as List<dynamic>;
      final skippedNoGeo = parsed['skippedNoGeo'] as int;
      final skippedNoLocust = parsed['skippedNoLocust'] as int;
      final double? firstLat = parsed['firstLat'] as double?;
      final double? firstLng = parsed['firstLng'] as double?;

      gmap.LatLng? firstMarker;
      if (firstLat != null && firstLng != null) {
        firstMarker = gmap.LatLng(firstLat, firstLng);
      }

      final List<_MarkerEntry> entries = [];
      final List<Map<String, dynamic>?> cachedDataList = [];
      for (final row in rawEntries) {
        final m = row as Map<String, dynamic>;
        final int docIndex = m['docIndex'] as int;
        final doc = limitedRecords[docIndex];
        entries.add(_MarkerEntry(
          lat: (m['lat'] as num).toDouble(),
          lng: (m['lng'] as num).toDouble(),
          behaviour: m['behaviour'] as String,
          maturity: m['maturity'] as String,
          dateStr: m['dateStr'] as String,
          isUCG: m['isUCG'] as bool,
          country: m['country'] as String,
          hue: (m['hue'] as num).toDouble(),
          docRef: doc.reference,
          docRefId: doc.reference.id,
        ));
        // Store raw doc data alongside (not inside _MarkerEntry which goes
        // to compute()). Firestore types here are fine — they stay on the
        // main isolate.
        cachedDataList.add(doc.snapshotData);
      }

      if (myGeneration != _loadGeneration) return;

      _markersLoaded = entries.length;
      _totalMarkers = entries.length;

      _cache.markerEntries = entries;
      _cache.markerCachedData = cachedDataList;
      _cache.lastDaysFilter = filterDays;
      _cache.lastLoadTime = DateTime.now();

      // Try to get viewport bounds for viewport-aware rendering.
      if (_lastRiskBounds == null) {
        try {
          if (_useVectorRisk && _mlController != null && _mlStyleReady) {
            final c = _mlController;
            if (c != null) {
              _lastRiskBounds = _gmapBoundsFromMl(await c.getVisibleRegion());
            }
          } else if (_controller != null) {
            _lastRiskBounds = _normalizeGmapLatLngBounds(
                await _controller!.getVisibleRegion());
          }
        } catch (_) {}
      }

      await _rebuildVisibleMarkers();

      if (_controller != null &&
          widget.centerCoordinates == null &&
          firstMarker != null) {
        unawaited(_centerMapAsync(firstMarker));
      }

      print(
          '[FirestoreMap] Cached ${entries.length} marker entries for last $filterDays days (skipped: noGeo=$skippedNoGeo, noLocust=$skippedNoLocust)');

      // Schedule the full top-up if we just rendered the initial slice.
      // Run after the current frame so the user sees pins right away;
      // the heavier query then runs in the background.
      if (isInitialPhase &&
          !_markerFullLoadDone &&
          limitedRecords.length >= queryLimit) {
        _markerFullLoadDone = true;
        Future.delayed(const Duration(milliseconds: 600), () {
          if (!mounted) return;
          unawaited(_loadMarkersLazy(limitOverride: _fullMarkerLimit));
        });
      } else if (!isInitialPhase) {
        _markerFullLoadDone = true;
      }
    } catch (e, st) {
      print('[FirestoreMap] ERROR loading markers: $e');
      print(st);
      if (mounted &&
          !_useVectorRisk &&
          e.toString().contains('provideAPIKey')) {
        setState(() {
          _initError = 'Google Maps API key not configured.';
        });
      }
    } finally {
      if (myGeneration == _loadGeneration) {
        _loadingMarkersNotifier.value = false;
      }
    }
  }

  /// Build `gmap.Marker` objects only for entries within the visible viewport.
  /// Filtering runs via `compute()` to keep the UI thread free.
  /// With [_useVectorRisk], updates a GeoJSON circle layer instead.
  Future<void> _rebuildVisibleMarkers() async {
    final entries = _cache.markerEntries;
    if (entries == null || entries.isEmpty) {
      if (_useVectorRisk && _mlStyleReady) {
        await _syncMlObservationsGeojson(const <_FilteredMarker>[]);
      } else {
        _markersNotifier.value = <gmap.Marker>{};
      }
      return;
    }

    final gmap.LatLngBounds? vp = _lastRiskBounds != null
        ? _normalizeGmapLatLngBounds(_lastRiskBounds!)
        : null;
    final double vpMinLat = vp != null ? vp.southwest.latitude : -90;
    final double vpMaxLat = vp != null ? vp.northeast.latitude : 90;
    final double vpMinLng = vp != null ? vp.southwest.longitude : -180;
    final double vpMaxLng = vp != null ? vp.northeast.longitude : 180;

    // Run viewport filtering in a background isolate.
    var filtered = await compute(
        _filterMarkersInViewport,
        _MarkerFilterInput(
          entries: entries,
          vpMinLat: vpMinLat,
          vpMaxLat: vpMaxLat,
          vpMinLng: vpMinLng,
          vpMaxLng: vpMaxLng,
        ));

    // If the visible region excludes every pin (bounds glitch, dateline, or
    // camera not settled yet), fall back to world bounds so markers still show.
    if (filtered.isEmpty && entries.isNotEmpty && vp != null) {
      filtered = await compute(
          _filterMarkersInViewport,
          _MarkerFilterInput(
            entries: entries,
            vpMinLat: -90,
            vpMaxLat: 90,
            vpMinLng: -180,
            vpMaxLng: 180,
          ));
    }

    if (!mounted) return;

    if (_useVectorRisk) {
      await _syncMlObservationsGeojson(filtered);
      print('[FirestoreMap] MapLibre circles: ${filtered.length} in viewport '
          '(of ${entries.length} total)');
      return;
    }

    // Build gmap.Marker objects on the main thread (required by platform API)
    // — but only for the small filtered set.
    final Set<gmap.Marker> visible = {};
    for (final f in filtered) {
      final gmap.BitmapDescriptor icon = _cache.getCachedIcon(f.hue);

      visible.add(
        gmap.Marker(
          markerId: gmap.MarkerId(f.markerId),
          position: gmap.LatLng(f.lat, f.lng),
          icon: icon,
          // Details load on tap only (see [_openSightingInfoForMarker]).
          infoWindow: const gmap.InfoWindow(),
          onTap: () async {
            if (f.isUCG) {
              await _showReportDialog(f.markerId);
            } else {
              _openSightingInfoForMarker(f.markerId);
            }
            if (widget.onClickMarker != null) {
              await widget.onClickMarker!();
            }
          },
        ),
      );
    }

    _markersNotifier.value = visible;
    print('[FirestoreMap] Showing ${visible.length} markers in viewport '
        '(of ${entries.length} total)');
  }

  Future<void> _syncMlObservationsGeojson(
      List<_FilteredMarker> filtered) async {
    final c = _mlController;
    if (c == null || !_mlStyleReady || !mounted) return;
    final features = <Map<String, dynamic>>[];
    for (final f in filtered) {
      features.add(<String, dynamic>{
        'type': 'Feature',
        'id': f.markerId,
        'geometry': <String, dynamic>{
          'type': 'Point',
          'coordinates': <double>[f.lng, f.lat],
        },
        'properties': <String, dynamic>{
          'color': _hueToMarkerColorHex(f.hue),
          'markerId': f.markerId,
          'title': f.dateStr,
          'isUCG': f.isUCG,
          'docRefId': f.docRefId,
        },
      });
    }
    await c.setGeoJsonSource('obs_geo', <String, dynamic>{
      'type': 'FeatureCollection',
      'features': features,
    });
  }

  Future<void> _applyMapLibreRiskVisibility() async {
    final c = _mlController;
    if (c == null || !_mlStyleReady) return;
    try {
      await c.setLayerVisibility('ff_risk_fill', _showRiskOverlay);
    } catch (e) {
      print('[FirestoreMap] setLayerVisibility risk: $e');
    }
  }

  Future<void> _setupMapLibreVectorLayers(ml.MapLibreMapController c) async {
    final tiles = RiskVectorMapConfig.resolvedTileUrlTemplate;

    // Probe the configured tile origin before adding the vector source.
    // Without this, an unreachable host (typical: device on cellular,
    // RISK_TILES_LAN_HOST pointing at the Mac) triggers MapLibre to fire
    // 30-60s tile requests for every visible tile, which both produces the
    // `Code=-1001 The request timed out` bursts and starves Firestore /
    // App Check of available connections. Probe budget is 2s.
    bool riskAdded = false;
    if (tiles.isNotEmpty) {
      final reachable = await RiskVectorMapConfig.probeReachability();
      if (reachable) {
        try {
          await c.addSource(
            'risk_mvt',
            ml.VectorSourceProperties(
              tiles: <String>[tiles],
              minzoom: 0,
              maxzoom: 14,
            ),
          );

          // The Martin URL `risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y}` is a
          // composite of two Postgres tables, but the Martin config
          // (risk_tiles_backend/martin/config.yaml) publishes both under the
          // same MVT source-layer name `risk_tiles`. The server picks which
          // table to query by zoom range. Therefore a single fill layer
          // bound to `risk_tiles` paints every zoom; the `coalesce` in
          // [_kRiskFillColorExpr] handles the property name swap
          // (risk_score at z 5+ → risk_score_max at z 0-4).
          await c.addFillLayer(
            'risk_mvt',
            'ff_risk_fill',
            ml.FillLayerProperties(
              fillColor: _kRiskFillColorExpr,
              fillOutlineColor: 'rgba(0,0,0,0)',
            ),
            sourceLayer: 'risk_tiles',
          );
          riskAdded = true;
          if (kDebugMode) {
            debugPrint(
              '[FirestoreMap] ✅ Risk MVT source added: $tiles',
            );
          }
        } catch (e) {
          debugPrint('[FirestoreMap] Error adding risk vector layer: $e');
        }
      } else {
        debugPrint(
          '[FirestoreMap] Risk tile host unreachable ($tiles); skipping '
          'vector overlay so MapLibre does not stall the network on failed '
          'tile fetches. Markers + base map still render. '
          'Tip: RISK_TILES_LAN_HOST only works on the same Wi-Fi as the Mac; '
          'for cellular / off-LAN devices set RISK_TILES_PRODUCTION_URL.',
        );
      }
    }

    // Observation circles are independent of Martin and always render.
    await c.addGeoJsonSource('obs_geo', <String, dynamic>{
      'type': 'FeatureCollection',
      'features': <dynamic>[],
    });

    await c.addCircleLayer(
      'obs_geo',
      'ff_obs_circles',
      ml.CircleLayerProperties(
        circleRadius: 7,
        circleColor: <dynamic>['get', 'color'],
        circleStrokeWidth: 1.5,
        circleStrokeColor: '#ffffff',
        circleOpacity: 0.95,
      ),
    );

    if (riskAdded) {
      await c.setLayerVisibility('ff_risk_fill', _showRiskOverlay);
    }
  }

  /// Called when the map camera stops moving — debounces so rapid panning
  /// doesn't fire dozens of Firestore queries. Also rebuilds the visible
  /// marker subset for the new viewport.
  Future<void> _onCameraIdle() async {
    if (_useVectorRisk) {
      if (_mlController == null) return;
    } else if (_controller == null) {
      return;
    }
    _cameraIdleDebounce?.cancel();
    final int gen = _mlGeneration;
    _cameraIdleDebounce = Timer(const Duration(milliseconds: 150), () async {
      if (!mounted) return;
      if (_useVectorRisk) {
        if (_mlController == null || _mlGeneration != gen) return;
      } else if (_controller == null) {
        return;
      }
      try {
        final gmap.LatLngBounds bounds;
        if (_useVectorRisk) {
          if (_mlController == null || _mlGeneration != gen) return;
          bounds = _gmapBoundsFromMl(await _mlController!.getVisibleRegion());
        } else {
          bounds =
              _normalizeGmapLatLngBounds(await _controller!.getVisibleRegion());
        }
        if (!mounted) return;
        _lastRiskBounds = bounds;
        await _rebuildVisibleMarkers();
        if (_showRiskOverlay && !_useVectorRisk) {
          await _loadRiskTilesForBounds(bounds);
        }
        widget.onBoundsChanged?.call(bounds);
      } catch (e) {
        print('[FirestoreMap] _onCameraIdle error: $e');
      }
    });
  }

  /// Load risk tile polygons visible within [bounds], with per-region caching.
  /// Uses paginated `startAfterDocument` fetching so no tiles are truncated.
  Future<void> _loadRiskTilesForBounds(gmap.LatLngBounds bounds) async {
    final gmap.LatLngBounds b = _normalizeGmapLatLngBounds(bounds);
    // Tighter 0.5° grid region key — small pans within the same half-degree
    // cell reuse cache; panning to a new cell triggers a fresh fetch.
    String _halfDegKey(double v) => (v * 2).floor().toString();
    final regionKey = '${_halfDegKey(b.southwest.latitude)}_'
        '${_halfDegKey(b.southwest.longitude)}_'
        '${_halfDegKey(b.northeast.latitude)}_'
        '${_halfDegKey(b.northeast.longitude)}';

    _lastRiskBounds = b;

    if (_loadedRiskRegions.contains(regionKey)) {
      _rebuildRiskPolygons();
      return;
    }

    // Generation counter — if a newer request arrives, the stale one bails out.
    final int myRiskGen = ++_riskLoadGeneration;

    _loadingRiskTilesNotifier.value = true;
    try {
      final col = FirebaseFirestore.instance.collection('riskTiles');
      final minLat = b.southwest.latitude - 0.5;
      final maxLat = b.northeast.latitude + 0.5;
      final minLng = b.southwest.longitude - 0.5;
      final maxLng = b.northeast.longitude + 0.5;

      int added = 0;
      int totalFetched = 0;
      DocumentSnapshot? lastDoc;
      const int batchSize = 1000;

      // Paginated loop: fetch batches until exhausted.
      while (true) {
        if (myRiskGen != _riskLoadGeneration || !mounted) return;

        Query<Map<String, dynamic>> query = col
            .where('lat', isGreaterThanOrEqualTo: minLat)
            .where('lat', isLessThanOrEqualTo: maxLat)
            .orderBy('lat')
            .limit(batchSize);

        if (lastDoc != null) {
          query = query.startAfterDocument(lastDoc);
        }

        QuerySnapshot<Map<String, dynamic>> qs;
        try {
          qs = await query.get(const GetOptions(source: Source.serverAndCache));
        } catch (_) {
          qs = await query.get(const GetOptions(source: Source.cache));
        }

        if (myRiskGen != _riskLoadGeneration || !mounted) return;

        for (final doc in qs.docs) {
          final data = doc.data();
          final lng = (data['lng'] as num?)?.toDouble() ?? 0.0;
          if (lng >= minLng && lng <= maxLng) {
            _cache.putRiskTile(doc.id, _RiskTileEntry.fromFirestore(data));
            added++;
          }
        }
        totalFetched += qs.docs.length;

        // If this batch returned fewer than batchSize, we've exhausted the range.
        if (qs.docs.length < batchSize) break;
        lastDoc = qs.docs.last;
      }

      _cache.riskTilesLoadTime = DateTime.now();
      _loadedRiskRegions.add(regionKey);

      _rebuildRiskPolygons();
      print('[FirestoreMap] Loaded $added risk tiles for viewport '
          '(fetched $totalFetched in batches), '
          'cache total: ${_cache.riskTileData.length}');
    } catch (e) {
      print('[FirestoreMap] Error loading risk tiles: $e');
    } finally {
      if (myRiskGen == _riskLoadGeneration) {
        _loadingRiskTilesNotifier.value = false;
      }
    }
  }

  /// Build polygon set from cached tile data, limited to the visible viewport
  /// so we never push thousands of Polygon widgets to the rendering pipeline.
  /// Filtering runs via `compute()` to keep the UI thread free.
  Future<void> _rebuildRiskPolygons() async {
    const double halfStep = 0.25;

    final gmap.LatLngBounds? vp = _lastRiskBounds != null
        ? _normalizeGmapLatLngBounds(_lastRiskBounds!)
        : null;
    final double vpMinLat = vp != null ? vp.southwest.latitude - halfStep : -90;
    final double vpMaxLat = vp != null ? vp.northeast.latitude + halfStep : 90;
    final double vpMinLng =
        vp != null ? vp.southwest.longitude - halfStep : -180;
    final double vpMaxLng =
        vp != null ? vp.northeast.longitude + halfStep : 180;

    // Prepare lightweight data for the isolate.
    final tileList = _cache.riskTileData.entries
        .map((e) => _RiskTileIsolateData(
              docId: e.key,
              lat: e.value.lat,
              lng: e.value.lng,
              riskScore: e.value.riskScore,
            ))
        .toList();

    final filtered = await compute(
        _filterTilesInViewport,
        _TileFilterInput(
          tiles: tileList,
          vpMinLat: vpMinLat,
          vpMaxLat: vpMaxLat,
          vpMinLng: vpMinLng,
          vpMaxLng: vpMaxLng,
          halfStep: halfStep,
        ));

    if (!mounted) return;

    if (_useVectorRisk) {
      _riskPolygonsNotifier.value = <gmap.Polygon>{};
      return;
    }

    // Build gmap.Polygon objects on the main thread (small filtered set).
    final Set<gmap.Polygon> polygons = {};
    for (final f in filtered) {
      final Color fillColor = _riskFillColor(f.riskScore);
      final docId = f.docId;

      polygons.add(
        gmap.Polygon(
          polygonId: gmap.PolygonId('risk_$docId'),
          points: f.points.map((p) => gmap.LatLng(p[0], p[1])).toList(),
          fillColor: fillColor,
          strokeWidth: 0,
          strokeColor: fillColor,
          consumeTapEvents: false,
          onTap: () {
            // Look up the full entry from cache for the detail sheet.
            final tile = _cache.riskTileData[docId];
            if (tile != null) _showRiskTileSheet(tile.toDisplayMap(), docId);
          },
        ),
      );
    }

    _riskPolygonsNotifier.value = polygons;
  }

  Color _riskFillColor(double riskScore) {
    if (riskScore < 0.15) return Color(0xFF4CAF50).withOpacity(0.25);
    if (riskScore < 0.35) return Color(0xFFFFC107).withOpacity(0.30);
    if (riskScore < 0.60) return Color(0xFFFF9800).withOpacity(0.35);
    return Color(0xFFF44336).withOpacity(0.40);
  }

  Color _riskSolidColor(double riskScore) {
    if (riskScore < 0.15) return Color(0xFF4CAF50);
    if (riskScore < 0.35) return Color(0xFFFFC107);
    if (riskScore < 0.60) return Color(0xFFFF9800);
    return Color(0xFFF44336);
  }

  // ─────────────────────────────────────────────────────────────────
  //  Risk tile detail bottom sheet
  // ─────────────────────────────────────────────────────────────────

  void _showRiskTileSheet(Map<String, dynamic> tileData, String docId) {
    if (!mounted) return;

    final double riskScore =
        (tileData['risk_score'] as num?)?.toDouble() ?? 0.0;
    final features = tileData['features'] as Map<String, dynamic>? ?? {};
    final String gridDate = tileData['grid_date'] as String? ?? '';
    final double tileLat = (tileData['lat'] as num?)?.toDouble() ?? 0.0;
    final double tileLng = (tileData['lng'] as num?)?.toDouble() ?? 0.0;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _RiskTileDetailSheet(
        riskScore: riskScore,
        features: features,
        gridDate: gridDate,
        tileLat: tileLat,
        tileLng: tileLng,
        riskColor: _riskSolidColor(riskScore),
      ),
    );
  }

  // OPTIMIZATION 9: Non-blocking map centering
  Future<void> _centerMapAsync(gmap.LatLng position) async {
    try {
      await Future.delayed(const Duration(milliseconds: 100));
      if (!mounted) return;
      if (_useVectorRisk) {
        final c = _mlController;
        if (c != null) {
          await c.animateCamera(
            ml.CameraUpdate.newLatLngZoom(
              ml.LatLng(position.latitude, position.longitude),
              4.5,
            ),
          );
        }
      } else {
        _controller?.animateCamera(
          gmap.CameraUpdate.newLatLngZoom(position, 4.5),
        );
      }
    } catch (e) {
      print('[FirestoreMap] Map centering skipped: $e');
    }
  }

  Future<void> _showReportDialog(String markerId) async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text(
            'Report Community Observation',
            style: TextStyle(fontFamily: 'Sora'),
          ),
          content: Text(
            'Are you sure you want to report this community observation? '
            'This will remove it from the map.',
            style: TextStyle(fontFamily: 'Sora'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(
                'Cancel',
                style: TextStyle(fontFamily: 'Sora'),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(
                'Report',
                style: TextStyle(
                  color: Colors.red,
                  fontFamily: 'Sora',
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirm == true) {
      await _reportObservation(markerId);
    }
  }

  Future<void> _reportObservation(String markerId) async {
    try {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext context) {
          return Center(child: CircularProgressIndicator());
        },
      );

      // Find the corresponding entry in the cache to get its docRef.
      DocumentReference? docRef;
      int? entryIndex;
      final entries = _cache.markerEntries;
      if (entries != null) {
        for (int i = 0; i < entries.length; i++) {
          final e = entries[i];
          final id = 'locust_${e.lat}_${e.lng}_$i';
          if (id == markerId) {
            docRef = e.docRef;
            entryIndex = i;
            break;
          }
        }
      }

      if (docRef != null) {
        await docRef.update({'reported': true});

        if (entryIndex != null) {
          _cache.markerEntries?.removeAt(entryIndex);
        }

        _rebuildVisibleMarkers();
      }

      if (mounted) Navigator.of(context).pop();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Observation reported successfully',
              style: TextStyle(fontFamily: 'Sora'),
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted && Navigator.canPop(context)) {
        Navigator.of(context).pop();
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Failed to report observation. Please try again.',
              style: TextStyle(fontFamily: 'Sora'),
            ),
            backgroundColor: Colors.red,
          ),
        );
      }

      print('Error reporting observation: $e');
    }
  }

  Future<void> _onMapLibreStyleLoaded() async {
    if (_mlStyleReady) return;
    final c = _mlController;
    if (c == null || !mounted) return;
    final int gen = _mlGeneration;
    try {
      await _setupMapLibreVectorLayers(c);
      if (!mounted || _mlGeneration != gen) return;
      setState(() => _mlStyleReady = true);
      await _rebuildVisibleMarkers();
      if (!mounted || _mlGeneration != gen) return;
      try {
        _lastRiskBounds =
            _gmapBoundsFromMl(await _mlController!.getVisibleRegion());
      } catch (_) {}
    } catch (e, st) {
      if (!mounted || _mlGeneration != gen) return;
      print('[FirestoreMap] MapLibre style setup: $e\n$st');
      setState(() {
        _initError =
            'Risk vector layer failed. Check RISK_TILES_URL and Martin.';
      });
    }
  }

  Future<void> _openRiskTileFromDocId(String docId) async {
    // First try the in-memory Postgres-backed cache populated by viewport
    // loads — most taps land on a tile we already have.
    final cached = _cache.riskTileData[docId];
    if (cached != null) {
      _showRiskTileSheet(cached.toDisplayMap(), docId);
      return;
    }
    try {
      final snap = await FirebaseFirestore.instance
          .collection('riskTiles')
          .doc(docId)
          .get();
      if (!snap.exists || !mounted) return;
      final entry = _RiskTileEntry.fromFirestore(snap.data()!);
      _cache.putRiskTile(docId, entry);
      _showRiskTileSheet(entry.toDisplayMap(), docId);
    } catch (e) {
      print('[FirestoreMap] risk tile fetch: $e');
    }
  }

  /// Opens the risk tile detail sheet using the lightweight MVT feature
  /// properties (`doc_id` / legacy `id`, `risk_score`, `grid_date`) rather than re-fetching
  /// the Firestore document. Shows immediately, then upgrades the view in
  /// the background if the full feature payload (precip / soilMoisture /
  /// ndvi / lst) is needed for the breakdown.
  void _openRiskTileFromMvt(Map<String, dynamic> props) {
    final String docId =
        props['doc_id']?.toString() ?? props['id']?.toString() ?? '';
    if (docId.isEmpty) return;

    // Fast path: cache hit — full payload available with all features.
    final cached = _cache.riskTileData[docId];
    if (cached != null) {
      _showRiskTileSheet(cached.toDisplayMap(), docId);
      return;
    }

    // Show the sheet with what we know from the tile right away. The
    // Nearby Observations sub-section still does its own Firestore query;
    // the environmental-factor bars render with zeroed features until
    // [_openRiskTileFromDocId] resolves with the rich features map.
    // High-zoom tiles expose risk_score; low-zoom rollup exposes risk_score_max.
    final double riskScore = (props['risk_score'] is num)
        ? (props['risk_score'] as num).toDouble()
        : (props['risk_score_max'] is num)
            ? (props['risk_score_max'] as num).toDouble()
            : 0.0;
    final String gridDate = props['grid_date']?.toString() ?? '';

    final fastEntry = <String, dynamic>{
      'lat': 0.0,
      'lng': 0.0,
      'risk_score': riskScore,
      'features': const <String, dynamic>{},
      'grid_date': gridDate,
    };
    _showRiskTileSheet(fastEntry, docId);

    // Upgrade in background — fills the tile cache for future taps.
    unawaited(_openRiskTileFromDocId(docId));
  }

  _MarkerEntry? _markerEntryForMarkerId(String markerId) {
    final entries = _cache.markerEntries;
    if (entries == null) return null;
    for (int i = 0; i < entries.length; i++) {
      final e = entries[i];
      if ('locust_${e.lat}_${e.lng}_$i' == markerId) {
        return e;
      }
    }
    return null;
  }

  DocumentReference? _docRefForMarkerId(String markerId) =>
      _markerEntryForMarkerId(markerId)?.docRef;

  /// MapLibre invokes [map#onMapClick] only when the tap does **not** hit an
  /// interactive style layer; hits on [ff_obs_circles] / [ff_risk_fill] go
  /// through [MapLibreMapController.onFeatureTapped] instead (Android/iOS).
  Future<void> _handleMapLibreFeatureTap(
    Point<double> point,
    ml.LatLng coordinates,
    String featureId,
    String layerId,
    ml.Annotation? annotation,
  ) async {
    if (!mounted || !_mlStyleReady || _mlController == null) return;
    if (featureId.isEmpty || featureId == 'null') return;

    try {
      if (layerId == 'ff_risk_fill') {
        final c = _mlController;
        if (c != null && mounted) {
          try {
            final hit = await c.queryRenderedFeatures(
              point,
              const <String>['ff_risk_fill'],
              null,
            );
            if (hit.isNotEmpty) {
              final props = _featureProperties(hit.first);
              if (props != null && props.isNotEmpty) {
                _openRiskTileFromMvt(props);
                return;
              }
            }
          } catch (e) {
            print('[FirestoreMap] risk fill tap features: $e');
          }
        }
        if (featureId.isNotEmpty && featureId != 'null') {
          await _openRiskTileFromDocId(featureId);
        }
        return;
      }
      if (layerId != 'ff_obs_circles') return;

      final entry = _markerEntryForMarkerId(featureId);
      final bool isUcg = entry?.isUCG ?? false;

      if (isUcg) {
        await _showReportDialog(featureId);
        return;
      }
      _openSightingInfoForMarker(featureId);
      if (widget.onClickMarker != null) {
        await widget.onClickMarker!();
      }
    } catch (e) {
      print('[FirestoreMap] MapLibre feature tap: $e');
    }
  }

  void _openSightingInfoForMarker(String markerId) {
    final entries = _cache.markerEntries;
    if (entries == null) return;
    for (int i = 0; i < entries.length; i++) {
      final e = entries[i];
      if ('locust_${e.lat}_${e.lng}_$i' != markerId) continue;
      final docRef = e.docRef;
      if (docRef == null) return;
      if (!mounted) return;
      final cachedData = _cache.markerCachedData?[i];
      if (widget.onMarkerTapped != null || widget.onMarkerDocTapped != null) {
        widget.onMarkerTapped?.call(markerId);
        widget.onMarkerDocTapped?.call(docRef.id);
        return;
      }
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => _MapSightingInfoSheetLoader(
          docRef: docRef,
          cachedData: cachedData,
        ),
      );
      return;
    }
  }

  Future<void> _handleMapLibreClick(
      Point<double> point, ml.LatLng coordinates) async {
    final c = _mlController;
    if (c == null || !_mlStyleReady || !mounted) return;
    try {
      // Prefer sighting pins over risk polygons when both overlap (query order).
      List<dynamic> hit = await c.queryRenderedFeatures(
        point,
        const <String>['ff_obs_circles'],
        null,
      );
      if (hit.isNotEmpty) {
        final props = _featureProperties(hit.first);
        if (props != null) {
          final isUCG = props['isUCG'] == true || props['isUCG'] == 1;
          final markerId = props['markerId']?.toString() ?? '';
          if (isUCG && markerId.isNotEmpty) {
            await _showReportDialog(markerId);
            return;
          }
          if (markerId.isNotEmpty) {
            _openSightingInfoForMarker(markerId);
            if (widget.onClickMarker != null) {
              await widget.onClickMarker!();
            }
            return;
          }
        }
      }
      hit = await c.queryRenderedFeatures(
        point,
        const <String>['ff_risk_fill'],
        null,
      );
      if (hit.isNotEmpty) {
        final props = _featureProperties(hit.first);
        if (props != null) {
          // Use the MVT feature properties (doc_id, risk_score, grid_date) so
          // the sheet opens without a Firestore round-trip. The full
          // features map is upgraded in the background.
          _openRiskTileFromMvt(props);
        }
      }
    } catch (e) {
      print('[FirestoreMap] MapLibre click: $e');
    }
  }

  Map<String, dynamic>? _featureProperties(dynamic raw) {
    if (raw is Map) {
      final p = raw['properties'];
      if (p is Map<String, dynamic>) return p;
      if (p is Map) {
        return Map<String, dynamic>.from(
            p.map((k, v) => MapEntry(k.toString(), v)));
      }
    }
    return null;
  }

  Widget _buildMapLibreMap(gmap.LatLng center, double zoom) {
    return ml.MapLibreMap(
      styleString: ml.MapLibreStyles.openfreemapLiberty,
      initialCameraPosition: ml.CameraPosition(
        target: ml.LatLng(center.latitude, center.longitude),
        zoom: zoom,
      ),
      onMapCreated: (ml.MapLibreMapController c) {
        // Capture generation at creation time so the async getVisibleRegion
        // below can bail out if the controller is already torn down.
        _mlStyleReady = false;
        _mlController = c;
        final int gen = _mlGeneration;
        c.onFeatureTapped.add((point, latLng, featureId, layerId, annotation) {
          if (_mlGeneration != gen) return;
          unawaited(_handleMapLibreFeatureTap(
            point,
            latLng,
            featureId,
            layerId,
            annotation,
          ));
        });
        if (_cache.markerEntries != null && _cache.markerEntries!.isNotEmpty) {
          unawaited(c.getVisibleRegion().then((b) {
            if (!mounted || _mlGeneration != gen) return;
            _lastRiskBounds = _gmapBoundsFromMl(b);
            unawaited(_rebuildVisibleMarkers());
          }).catchError((_) {}));
        }
      },
      onStyleLoadedCallback: () => unawaited(_onMapLibreStyleLoaded()),
      onCameraIdle: _onCameraIdle,
      onMapClick: _handleMapLibreClick,
      myLocationEnabled: widget.showLocation ?? false,
      compassEnabled: widget.showCompass ?? true,
      rotateGesturesEnabled: false,
      tiltGesturesEnabled: false,
      scrollGesturesEnabled: widget.allowZoom ?? true,
      zoomGesturesEnabled: widget.allowZoom ?? true,
      trackCameraPosition: false,
      logoEnabled: true,
      attributionButtonPosition: ml.AttributionButtonPosition.bottomRight,
    );
  }

  Widget _buildMapWidget(BuildContext context) {
    // When the fullscreen map is pushed on top, replace the embedded native
    // GoogleMap with a lightweight placeholder so only one native map instance
    // exists at a time (~150 MB saved).
    if (_isFullScreenOpen) {
      return Container(
        color: const Color(0xFFE0E0E0),
        child: const Center(
          child: Icon(Icons.map_outlined, size: 48, color: Color(0xFF9E9E9E)),
        ),
      );
    }

    final gmap.LatLng center = widget.centerCoordinates != null
        ? gmap.LatLng(
            widget.centerCoordinates!.latitude,
            widget.centerCoordinates!.longitude,
          )
        : const gmap.LatLng(15.0, 20.0);

    final double zoom = (widget.defaultZoom ?? 3.5).clamp(0.0, 21.0).toDouble();

    try {
      if (_useVectorRisk) {
        return _buildMapLibreMap(center, zoom);
      }

      return ValueListenableBuilder<Set<gmap.Marker>>(
        valueListenable: _markersNotifier,
        builder: (_, markers, __) {
          return ValueListenableBuilder<Set<gmap.Polygon>>(
            valueListenable: _riskPolygonsNotifier,
            builder: (_, polygons, __) {
              return gmap.GoogleMap(
                initialCameraPosition:
                    gmap.CameraPosition(target: center, zoom: zoom),
                onMapCreated: (c) {
                  _controller = c;
                  if (_cache.markerEntries != null &&
                      _cache.markerEntries!.isNotEmpty) {
                    _controller!.getVisibleRegion().then((bounds) {
                      _lastRiskBounds = _normalizeGmapLatLngBounds(bounds);
                      _rebuildVisibleMarkers();
                    }).catchError((_) {});
                  }
                },
                onCameraIdle: _onCameraIdle,
                mapType: gmap.MapType.normal,
                myLocationEnabled: widget.showLocation ?? false,
                myLocationButtonEnabled: widget.showLocation ?? false,
                compassEnabled: widget.showCompass ?? true,
                mapToolbarEnabled: widget.showMapToolbar ?? false,
                trafficEnabled: widget.showTraffic ?? false,
                zoomGesturesEnabled: widget.allowZoom ?? true,
                zoomControlsEnabled: widget.showZoomControls ?? false,
                markers: markers,
                polygons: _showRiskOverlay ? polygons : <gmap.Polygon>{},
                buildingsEnabled: false,
                indoorViewEnabled: false,
                tiltGesturesEnabled: false,
                rotateGesturesEnabled: false,
              );
            },
          );
        },
      );
    } catch (e) {
      print('[FirestoreMap] Map creation error: $e');

      if (!_useVectorRisk &&
          (e.toString().contains('provideAPIKey') ||
              e.toString().contains('Google Maps SDK'))) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.error_outline,
                    size: 48, color: FlutterFlowTheme.of(context).error),
                const SizedBox(height: 16),
                Text(
                  'Google Maps Configuration Error',
                  style: FlutterFlowTheme.of(context).headlineSmall?.copyWith(
                        fontFamily: 'Sora',
                      ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'The Google Maps API key is not configured properly.',
                  style: FlutterFlowTheme.of(context).bodyMedium?.copyWith(
                        fontFamily: 'Sora',
                      ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      }

      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Text(
            'Unable to load map. Please try again later.',
            style: FlutterFlowTheme.of(context).bodyMedium?.copyWith(
                  fontFamily: 'Sora',
                ),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_initError != null) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.error_outline,
                    size: 48, color: FlutterFlowTheme.of(context).error),
                const SizedBox(height: 16),
                Text(
                  _initError!,
                  style: FlutterFlowTheme.of(context).bodyMedium?.copyWith(
                        fontFamily: 'Sora',
                      ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: _initializeMap,
                  child: Text(
                    'Retry',
                    style: TextStyle(fontFamily: 'Sora'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final bool isFS = widget.isFullScreen ?? false;
    final double topInset = isFS ? MediaQuery.of(context).padding.top : 0;

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Stack(
        children: [
          Positioned.fill(child: _buildMapWidget(context)),

          // Loading indicator — uses ValueListenableBuilder so changes
          // don't rebuild the GoogleMap.
          ValueListenableBuilder<bool>(
            valueListenable: _loadingMarkersNotifier,
            builder: (_, loadingMarkers, __) {
              return ValueListenableBuilder<bool>(
                valueListenable: _loadingRiskTilesNotifier,
                builder: (_, loadingRisk, __) {
                  if (!loadingMarkers && !loadingRisk) {
                    return const SizedBox.shrink();
                  }
                  return Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(8, 8 + topInset, 8, 8),
                      child: Material(
                        elevation: 4,
                        borderRadius: BorderRadius.circular(20),
                        color: FlutterFlowTheme.of(context)
                            .secondaryBackground
                            .withOpacity(0.95),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: const Color(0xFFE67E50),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                loadingMarkers && loadingRisk
                                    ? 'Loading data...'
                                    : loadingMarkers
                                        ? 'Loading pins...'
                                        : 'Loading risk areas...',
                                style: FlutterFlowTheme.of(context)
                                    .bodySmall
                                    ?.copyWith(
                                      fontFamily: 'Sora',
                                      fontSize: 12,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),

          // Risk legend
          if (_mapInitialized && _showRiskOverlay)
            Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 0, 44),
                child: Material(
                  elevation: 2,
                  borderRadius: BorderRadius.circular(8),
                  color: FlutterFlowTheme.of(context)
                      .secondaryBackground
                      .withOpacity(0.93),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _legendRow(Color(0xFF4CAF50), t('legend_low')),
                        const SizedBox(height: 3),
                        _legendRow(Color(0xFFFFC107), t('legend_medium')),
                        const SizedBox(height: 3),
                        _legendRow(Color(0xFFFF9800), t('legend_high')),
                        const SizedBox(height: 3),
                        _legendRow(Color(0xFFF44336), t('legend_critical')),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Expand to fullscreen button (shown on embedded map only)
          if (_mapInitialized && !isFS && widget.onExpandFullScreen != null)
            Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: EdgeInsets.fromLTRB(8, 8 + topInset, 8, 8),
                child: Material(
                  elevation: 2,
                  borderRadius: BorderRadius.circular(8),
                  color: FlutterFlowTheme.of(context)
                      .secondaryBackground
                      .withOpacity(0.9),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () async {
                      // Tear down the native map before pushing fullscreen so
                      // only one GMSMapView / MapLibreMap exists at a time.
                      setState(() => _isFullScreenOpen = true);
                      _controller?.dispose();
                      _controller = null;
                      _tearDownMlController();

                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => FullScreenMapPage(
                            centerCoordinates: widget.centerCoordinates,
                          ),
                        ),
                      );

                      // Restore embedded map after fullscreen pops.
                      if (mounted) {
                        setState(() => _isFullScreenOpen = false);
                      }
                    },
                    child: const Padding(
                      padding: EdgeInsets.all(7),
                      child: Icon(
                        Icons.fullscreen,
                        size: 22,
                        color: Colors.black87,
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // Close / back button (shown in fullscreen mode only)
          if (isFS)
            Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: EdgeInsets.fromLTRB(8, 8 + topInset, 8, 8),
                child: Material(
                  elevation: 2,
                  borderRadius: BorderRadius.circular(8),
                  color: FlutterFlowTheme.of(context)
                      .secondaryBackground
                      .withOpacity(0.9),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => Navigator.of(context).pop(),
                    child: const Padding(
                      padding: EdgeInsets.all(7),
                      child: Icon(
                        Icons.close,
                        size: 22,
                        color: Colors.black87,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _showFilterSheet(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    int sheetDays = _daysFilter;
    bool sheetRisk = _showRiskOverlay;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Container(
              decoration: BoxDecoration(
                color: theme.secondaryBackground,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(20)),
              ),
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Drag handle
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: theme.alternate,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Title
                  Text(
                    t('map_filters'),
                    style: theme.titleMedium.copyWith(
                      fontFamily: 'Sora',
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Time range section
                  Text(
                    t('time_range'),
                    style: theme.labelMedium?.copyWith(
                      fontFamily: 'Sora',
                      color: theme.secondaryText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: _dayOptions.map((d) {
                      final selected = d == sheetDays;
                      return ChoiceChip(
                        label: Text(
                          '$d ${t('days')}',
                          style: TextStyle(
                            fontFamily: 'Sora',
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: selected ? Colors.white : theme.primaryText,
                          ),
                        ),
                        selected: selected,
                        selectedColor: const Color(0xFFE67E50),
                        backgroundColor: theme.primaryBackground,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: BorderSide(
                            color:
                                selected ? Colors.transparent : theme.alternate,
                          ),
                        ),
                        showCheckmark: false,
                        onSelected: (_) {
                          setSheetState(() => sheetDays = d);
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 22),

                  // Risk overlay toggle
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t('risk_overlay'),
                              style: theme.labelMedium?.copyWith(
                                fontFamily: 'Sora',
                                color: theme.secondaryText,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              t('risk_overlay_desc'),
                              style: theme.bodySmall?.copyWith(
                                fontFamily: 'Sora',
                                fontSize: 11,
                                color: theme.secondaryText.withOpacity(0.7),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: sheetRisk,
                        onChanged: (v) {
                          setSheetState(() => sheetRisk = v);
                        },
                        activeColor: const Color(0xFFE67E50),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  // Apply button
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        final daysChanged = sheetDays != _daysFilter;
                        setState(() {
                          _daysFilter = sheetDays;
                          _showRiskOverlay = sheetRisk;
                        });
                        unawaited(_applyMapLibreRiskVisibility());
                        if (daysChanged) {
                          _cache.clear();
                          _cache.clearRiskTiles();
                          _markerFullLoadDone = false;
                          _loadMarkersLazy();
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFE67E50),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        t('apply_filters'),
                        style: const TextStyle(
                          fontFamily: 'Sora',
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _legendRow(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color.withOpacity(0.7),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: FlutterFlowTheme.of(context).bodySmall?.copyWith(
                fontSize: 9,
                fontFamily: 'Sora',
              ),
        ),
      ],
    );
  }

  /// Invalidate our reference to the MapLibre controller.
  ///
  /// We do NOT call `dispose()` on the controller here. The [MapLibreMap]
  /// widget owns the controller's lifecycle: when the widget is removed from
  /// the tree (e.g. replaced by the fullscreen placeholder), its internal
  /// [_MapLibreMapState.dispose] disposes the controller automatically.
  /// Calling dispose ourselves would cause a double-dispose crash
  /// (`ChangeNotifier.dispose` asserts that the notifier hasn't already been
  /// disposed).
  ///
  /// Bumping [_mlGeneration] is sufficient to ensure that any in-flight async
  /// callbacks that captured the old generation value bail out early before
  /// touching the now-invalid object.
  void _tearDownMlController() {
    _mlGeneration++;
    _mlStyleReady = false;
    _mlController = null;
  }

  @override
  void dispose() {
    _cameraIdleDebounce?.cancel();
    _controller?.dispose();
    // Do not dispose _mlController — the MapLibreMap widget owns its lifecycle
    // and disposes it when unmounted. See _tearDownMlController for details.
    _tearDownMlController();
    _loadingMarkersNotifier.dispose();
    _loadingRiskTilesNotifier.dispose();
    _markersNotifier.dispose();
    _riskPolygonsNotifier.dispose();
    super.dispose();
  }
}

// ════════════════════════════════════════════════════════════════════════════
//  Isolate data classes & top-level functions for compute()
// ════════════════════════════════════════════════════════════════════════════

/// Input for the marker viewport-filter isolate.
class _MarkerFilterInput {
  _MarkerFilterInput({
    required this.entries,
    required this.vpMinLat,
    required this.vpMaxLat,
    required this.vpMinLng,
    required this.vpMaxLng,
  });
  final List<_MarkerEntry> entries;
  final double vpMinLat, vpMaxLat, vpMinLng, vpMaxLng;
}

/// Lightweight result returned from the marker-filter isolate.
class _FilteredMarker {
  _FilteredMarker({
    required this.lat,
    required this.lng,
    required this.behaviour,
    required this.maturity,
    required this.dateStr,
    required this.isUCG,
    required this.country,
    required this.hue,
    required this.markerId,
    this.docRefId,
  });
  final double lat, lng, hue;
  final String behaviour, maturity, dateStr, country, markerId;
  final String? docRefId;
  final bool isUCG;
}

/// Top-level function for `compute()` — filters markers to those within the viewport.
List<_FilteredMarker> _filterMarkersInViewport(_MarkerFilterInput input) {
  final List<_FilteredMarker> result = [];
  for (int i = 0; i < input.entries.length; i++) {
    final e = input.entries[i];
    if (e.lat < input.vpMinLat ||
        e.lat > input.vpMaxLat ||
        e.lng < input.vpMinLng ||
        e.lng > input.vpMaxLng) {
      continue;
    }
    result.add(_FilteredMarker(
      lat: e.lat,
      lng: e.lng,
      behaviour: e.behaviour,
      maturity: e.maturity,
      dateStr: e.dateStr,
      isUCG: e.isUCG,
      country: e.country,
      hue: e.hue,
      markerId: 'locust_${e.lat}_${e.lng}_$i',
      docRefId: e.docRefId,
    ));
  }
  return result;
}

/// Lightweight tile data that can cross isolate boundaries.
class _RiskTileIsolateData {
  _RiskTileIsolateData({
    required this.docId,
    required this.lat,
    required this.lng,
    required this.riskScore,
  });
  final String docId;
  final double lat, lng, riskScore;
}

/// Input for the tile viewport-filter isolate.
class _TileFilterInput {
  _TileFilterInput({
    required this.tiles,
    required this.vpMinLat,
    required this.vpMaxLat,
    required this.vpMinLng,
    required this.vpMaxLng,
    required this.halfStep,
  });
  final List<_RiskTileIsolateData> tiles;
  final double vpMinLat, vpMaxLat, vpMinLng, vpMaxLng, halfStep;
}

/// Result from the tile-filter isolate with pre-computed polygon points.
class _FilteredTile {
  _FilteredTile({
    required this.docId,
    required this.riskScore,
    required this.points,
  });
  final String docId;
  final double riskScore;

  /// Each inner list is [lat, lng].
  final List<List<double>> points;
}

/// Top-level function for `compute()` — filters tiles and pre-computes polygon points.
List<_FilteredTile> _filterTilesInViewport(_TileFilterInput input) {
  final List<_FilteredTile> result = [];
  for (final t in input.tiles) {
    if (t.lat < input.vpMinLat ||
        t.lat > input.vpMaxLat ||
        t.lng < input.vpMinLng ||
        t.lng > input.vpMaxLng) {
      continue;
    }
    result.add(_FilteredTile(
      docId: t.docId,
      riskScore: t.riskScore,
      points: [
        [t.lat - input.halfStep, t.lng - input.halfStep],
        [t.lat - input.halfStep, t.lng + input.halfStep],
        [t.lat + input.halfStep, t.lng + input.halfStep],
        [t.lat + input.halfStep, t.lng - input.halfStep],
      ],
    ));
  }
  return result;
}

// ════════════════════════════════════════════════════════════════════════════
//  Pin tap → lazy-loaded sighting summary (home / vector map)
// ════════════════════════════════════════════════════════════════════════════

class _MapSightingInfoSheetLoader extends StatefulWidget {
  const _MapSightingInfoSheetLoader({
    required this.docRef,
    this.cachedData,
  });

  final DocumentReference docRef;

  /// Raw Firestore data already fetched when the marker was rendered.
  /// When non-null we paint the sheet immediately and treat the network
  /// fetch as a best-effort refresh — so taps still work when the device
  /// loses connectivity (logs show frequent `'Network connectivity changed'`
  /// + risk-tile request timeouts that starve the iOS network stack).
  final Map<String, dynamic>? cachedData;

  @override
  State<_MapSightingInfoSheetLoader> createState() =>
      _MapSightingInfoSheetLoaderState();
}

class _MapSightingInfoSheetLoaderState
    extends State<_MapSightingInfoSheetLoader> {
  /// True only while we have **nothing** to show. Once we paint either the
  /// cached or fresh record, this stays false even if a background refresh
  /// is in flight.
  bool _loading = true;
  Object? _error;
  LocustObservationsRecord? _record;

  /// Distinguishes a "no document found" (stale marker, e.g. observation
  /// was deleted) from a transient network failure so the error message
  /// and retry behaviour can be tailored.
  bool _docMissing = false;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  void _bootstrap() {
    final cached = widget.cachedData;
    if (cached != null) {
      try {
        _record = LocustObservationsRecord.getDocumentFromData(
          Map<String, dynamic>.from(cached),
          widget.docRef,
        );
        _loading = false;
      } catch (e) {
        debugPrint('[FirestoreMap] cached marker data unusable: $e');
      }
    }
    unawaited(_refreshFromFirestore());
  }

  /// Try to upgrade the in-memory record with fresh data, but never block
  /// the user. The disk cache is consulted first because the marker query
  /// already populated it; only after that do we attempt the server with
  /// a tight timeout.
  Future<void> _refreshFromFirestore({bool isManualRetry = false}) async {
    if (isManualRetry && mounted) {
      setState(() {
        _loading = _record == null;
        _error = null;
        _docMissing = false;
      });
    }

    DocumentSnapshot? snap;
    Object? lastError;

    Future<DocumentSnapshot?> tryGet(Source source, Duration timeout) async {
      try {
        return await widget.docRef
            .get(GetOptions(source: source))
            .timeout(timeout);
      } catch (e) {
        lastError = e;
        return null;
      }
    }

    snap = await tryGet(Source.cache, const Duration(seconds: 2));
    if (snap == null || !snap.exists) {
      snap = await tryGet(Source.serverAndCache, const Duration(seconds: 8));
    }

    if (!mounted) return;

    if (snap != null && snap.exists) {
      try {
        final fresh = LocustObservationsRecord.fromSnapshot(snap);
        setState(() {
          _record = fresh;
          _loading = false;
          _error = null;
          _docMissing = false;
        });
        return;
      } catch (e) {
        lastError = e;
      }
    } else if (snap != null && !snap.exists) {
      // Document genuinely doesn't exist on the server — only surface this
      // as a hard error if we don't already have cached data to show.
      if (_record == null) {
        setState(() {
          _loading = false;
          _docMissing = true;
          _error = lastError ?? StateError('Document does not exist');
        });
      }
      return;
    }

    if (_record == null) {
      setState(() {
        _loading = false;
        _error = lastError ?? StateError('Network unavailable');
        _docMissing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final hasRecord = _record != null;
    final hasError = _error != null && !hasRecord;

    return DraggableScrollableSheet(
      initialChildSize: 0.34,
      minChildSize: 0.28,
      maxChildSize: 0.55,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: const [
              BoxShadow(
                color: Colors.black26,
                blurRadius: 12,
                offset: Offset(0, -4),
              ),
            ],
          ),
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.grey[350],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (hasError)
                _buildErrorState(theme)
              else if (hasRecord)
                _MapSightingInfoBody(record: _record!),
              if (!_loading && hasRecord) ...[
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF388E3C),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      t('close'),
                      style: const TextStyle(
                        fontFamily: 'Sora',
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildErrorState(FlutterFlowTheme theme) {
    final icon = _docMissing ? Icons.info_outline : Icons.cloud_off_rounded;
    final message = _docMissing
        ? t('could_not_load_observation')
        : t('network_unavailable');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 36, color: Colors.grey[600]),
          const SizedBox(height: 12),
          Text(
            message,
            style: theme.bodyMedium?.copyWith(
              fontFamily: 'Sora',
              color: Colors.grey[700],
            ),
            textAlign: TextAlign.center,
          ),
          if (!_docMissing) ...[
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: () =>
                  unawaited(_refreshFromFirestore(isManualRetry: true)),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(
                t('retry'),
                style: const TextStyle(
                  fontFamily: 'Sora',
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF388E3C),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MapSightingInfoBody extends StatelessWidget {
  const _MapSightingInfoBody({required this.record});

  final LocustObservationsRecord record;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final dateStr = record.obsDate != null
        ? DateFormat.yMMMd().format(record.obsDate!)
        : t('unknown');
    final breeding =
        record.breeding.isNotEmpty ? tBreeding(record.breeding) : t('na');
    final maturity =
        record.maturity.isNotEmpty ? tMaturity(record.maturity) : t('na');
    final riskCat = _sightingRiskCategory(record);
    final riskLabel = _tRiskCategory(riskCat);
    final riskBg = _riskCategoryColor(riskCat);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          record.ucg == 'Yes'
              ? t('community_generated_observation')
              : t('official_observation'),
          style: theme.bodySmall?.copyWith(
            fontFamily: 'Sora',
            color: Colors.grey[600],
          ),
        ),
        const SizedBox(height: 12),
        _mapInfoRow(
          context,
          Icons.calendar_today_rounded,
          t('date'),
          dateStr,
        ),
        _mapInfoRow(
          context,
          Icons.egg_rounded,
          t('breeding_status'),
          breeding,
        ),
        _mapInfoRow(
          context,
          Icons.child_care_rounded,
          t('maturity'),
          maturity,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.shield_outlined,
                  size: 20, color: Color(0xFF388E3C)),
              const SizedBox(width: 12),
              SizedBox(
                width: 100,
                child: Text(
                  t('risk_levels'),
                  style: theme.bodyMedium?.copyWith(
                    fontFamily: 'Sora',
                    color: Colors.grey[600],
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: riskBg,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      riskLabel.toUpperCase(),
                      style: const TextStyle(
                        fontFamily: 'Sora',
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _mapInfoRow(
    BuildContext context,
    IconData icon,
    String label,
    String value,
  ) {
    final theme = FlutterFlowTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: const Color(0xFF388E3C)),
          const SizedBox(width: 12),
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: theme.bodyMedium?.copyWith(
                fontFamily: 'Sora',
                color: Colors.grey[600],
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: theme.bodyMedium?.copyWith(
                fontFamily: 'Sora',
                color: Colors.black87,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
//  Risk Tile Detail Bottom Sheet (Step 7)
// ════════════════════════════════════════════════════════════════════════════

class _RiskTileDetailSheet extends StatelessWidget {
  const _RiskTileDetailSheet({
    required this.riskScore,
    required this.features,
    required this.gridDate,
    required this.tileLat,
    required this.tileLng,
    required this.riskColor,
  });

  final double riskScore;
  final Map<String, dynamic> features;
  final String gridDate;
  final double tileLat;
  final double tileLng;
  final Color riskColor;

  @override
  Widget build(BuildContext context) {
    final precip = (features['precip'] as num?)?.toDouble() ?? 0.0;
    final soilMoisture = (features['soil_moisture'] as num?)?.toDouble() ?? 0.0;
    final ndvi = (features['ndvi'] as num?)?.toDouble() ?? 0.0;
    final lst = (features['lst'] as num?)?.toDouble() ?? 0.0;

    return DraggableScrollableSheet(
      initialChildSize: 0.50,
      minChildSize: 0.25,
      maxChildSize: 0.80,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: [
              BoxShadow(
                color: Colors.black26,
                blurRadius: 12,
                offset: Offset(0, -4),
              ),
            ],
          ),
          child: ListView(
            controller: scrollController,
            padding: EdgeInsets.fromLTRB(24, 12, 24, 32),
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: EdgeInsets.only(bottom: 20),
                  decoration: BoxDecoration(
                    color: Colors.grey[350],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              // Risk score header
              Center(
                child: Text(
                  '${(riskScore * 100).toStringAsFixed(0)}%',
                  style: TextStyle(
                    fontFamily: 'Sora',
                    fontSize: 42,
                    fontWeight: FontWeight.w700,
                    color: riskColor,
                  ),
                ),
              ),
              Center(
                child: Text(
                  t('risk_tile_sheet_title'),
                  style: TextStyle(
                    fontFamily: 'Sora',
                    fontSize: 14,
                    color: Colors.grey[600],
                  ),
                ),
              ),
              if (gridDate.isNotEmpty)
                Center(
                  child: Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      t('ml_grid_date_label').replaceAll('{date}', gridDate),
                      style: TextStyle(
                        fontFamily: 'Sora',
                        fontSize: 12,
                        color: Colors.grey[500],
                      ),
                    ),
                  ),
                ),

              SizedBox(height: 24),

              // Feature breakdown
              Text(
                t('environmental_risk_factors'),
                style: TextStyle(
                  fontFamily: 'Sora',
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Colors.black87,
                ),
              ),
              SizedBox(height: 12),

              _featureRow(
                  context,
                  t('precipitation'),
                  '${precip.toStringAsFixed(1)} mm',
                  (precip / 200.0).clamp(0.0, 1.0),
                  Color(0xFF1976D2)),
              SizedBox(height: 10),
              _featureRow(
                  context,
                  t('soil_moisture'),
                  soilMoisture.toStringAsFixed(1),
                  (soilMoisture / 50.0).clamp(0.0, 1.0),
                  Color(0xFF0097A7)),
              SizedBox(height: 10),
              _featureRow(
                  context,
                  t('vegetation_ndvi'),
                  ndvi.toStringAsFixed(2),
                  ndvi.clamp(0.0, 1.0),
                  Color(0xFF388E3C)),
              SizedBox(height: 10),
              _featureRow(
                  context,
                  t('temperature_lst'),
                  '${lst.toStringAsFixed(1)}\u00b0C',
                  (lst / 60.0).clamp(0.0, 1.0),
                  Color(0xFFE64A19)),

              SizedBox(height: 20),

              // Nearby observations
              _NearbyObservationsSection(tileLat: tileLat, tileLng: tileLng),

              SizedBox(height: 24),

              // Close button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Color(0xFF388E3C),
                    foregroundColor: Colors.white,
                    padding: EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    t('close'),
                    style: TextStyle(
                      fontFamily: 'Sora',
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _featureRow(BuildContext context, String label, String value,
      double progress, Color barColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label,
                style: TextStyle(
                    fontFamily: 'Sora',
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: Colors.black87)),
            Text(value,
                style: TextStyle(
                    fontFamily: 'Sora', fontSize: 13, color: Colors.grey[600])),
          ],
        ),
        SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: Color(0xFFCBCED1),
            valueColor: AlwaysStoppedAnimation<Color>(barColor),
          ),
        ),
      ],
    );
  }
}

class _NearbyObservationsSection extends StatefulWidget {
  const _NearbyObservationsSection(
      {required this.tileLat, required this.tileLng});

  final double tileLat;
  final double tileLng;

  @override
  State<_NearbyObservationsSection> createState() =>
      _NearbyObservationsSectionState();
}

class _NearbyObservationsSectionState
    extends State<_NearbyObservationsSection> {
  int _count = 0;
  String _mostRecent = '';
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _loadNearby();
  }

  Future<void> _loadNearby() async {
    try {
      final qs = await FirebaseFirestore.instance
          .collection('locustObservations')
          .where('location',
              isGreaterThanOrEqualTo:
                  GeoPoint(widget.tileLat - 0.5, widget.tileLng - 0.5))
          .where('location',
              isLessThanOrEqualTo:
                  GeoPoint(widget.tileLat + 0.5, widget.tileLng + 0.5))
          .orderBy('location')
          .limit(20)
          .get();

      if (!mounted) return;

      int count = 0;
      DateTime? latestDate;
      String latestInfo = '';

      for (final doc in qs.docs) {
        final data = doc.data();
        final loc = data['location'];
        if (loc is! GeoPoint) continue;

        final dlat = (loc.latitude - widget.tileLat).abs();
        final dlng = (loc.longitude - widget.tileLng).abs();
        if (dlat > 0.5 || dlng > 0.5) continue;

        count++;
        final ts = data['obsDate'];
        DateTime? dt;
        if (ts is Timestamp) dt = ts.toDate();

        if (dt != null && (latestDate == null || dt.isAfter(latestDate))) {
          latestDate = dt;
          final behaviour = data['Behaviour'] ?? '';
          final maturity = data['Maturity'] ?? '';
          latestInfo =
              '${dt.day}/${dt.month}/${dt.year} — $behaviour / $maturity';
        }
      }

      if (mounted) {
        setState(() {
          _count = count;
          _mostRecent = latestInfo;
          _loaded = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Center(
            child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }

    if (_count == 0) return SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Divider(height: 24),
        Text(
          t('nearby_observations_title'),
          style: TextStyle(
            fontFamily: 'Sora',
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: Colors.black87,
          ),
        ),
        SizedBox(height: 8),
        Text(
          t('nearby_observations_count').replaceAll('{count}', '$_count'),
          style: TextStyle(
              fontFamily: 'Sora', fontSize: 13, color: Colors.black87),
        ),
        if (_mostRecent.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              t('nearby_most_recent').replaceAll('{info}', _mostRecent),
              style: TextStyle(
                  fontFamily: 'Sora', fontSize: 12, color: Colors.grey[600]),
            ),
          ),
      ],
    );
  }
}

/// Full-screen map page launched from the home page expand button.
/// Reuses the global [_MapCache] so markers and risk tiles load instantly.
class FullScreenMapPage extends StatelessWidget {
  const FullScreenMapPage({
    super.key,
    this.centerCoordinates,
  });

  final LatLng? centerCoordinates;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: FirestoreMap(
        width: MediaQuery.sizeOf(context).width,
        height: MediaQuery.sizeOf(context).height,
        centerCoordinates: centerCoordinates,
        defaultZoom: 3.0,
        showLocation: true,
        showCompass: true,
        showMapToolbar: false,
        showTraffic: false,
        allowZoom: true,
        showZoomControls: true,
        isFullScreen: true,
        onClickMarker: () async {},
      ),
    );
  }
}

// Helper to fire-and-forget async operations
void unawaited(Future<void> future) {
  future.catchError((e) => print('[FirestoreMap] Background task error: $e'));
}
