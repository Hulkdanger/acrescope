import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'flutter_flow/request_manager.dart';
import '/backend/backend.dart';
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'flutter_flow/flutter_flow_util.dart';
import 'models/saved_field.dart';

class FFAppState extends ChangeNotifier {
  static FFAppState _instance = FFAppState._internal();

  factory FFAppState() {
    return _instance;
  }

  FFAppState._internal();

  static void reset() {
    _instance = FFAppState._internal();
  }

  Future initializePersistedState() async {
    prefs = await SharedPreferences.getInstance();
    _safeInit(() {
      _userLocation =
          latLngFromString(prefs.getString('ff_userLocation')) ?? _userLocation;
    });
    // Install ID is sensitive (used as the doc id in Push_notifications and
    // therefore as a stable per-device identifier). Read from secure storage
    // first; fall back to the legacy SharedPreferences value and migrate it
    // forward so we never regenerate a new id for an upgrading install.
    await _safeInitAsync(() async {
      final secure = await _readSecureInstallId();
      if (secure != null && secure.isNotEmpty) {
        _installID = secure;
        return;
      }
      final legacy = prefs.getString('ff_installID');
      if (legacy != null && legacy.isNotEmpty) {
        _installID = legacy;
        await _writeSecureInstallId(legacy);
        await prefs.remove('ff_installID');
      }
    });
    _safeInit(() {
      _BreedingScore = prefs.getDouble('ff_BreedingScore') ?? _BreedingScore;
    });
    _safeInit(() {
      _BehaviourScore = prefs.getDouble('ff_BehaviourScore') ?? _BehaviourScore;
    });
    _safeInit(() {
      _MaturityScore = prefs.getDouble('ff_MaturityScore') ?? _MaturityScore;
    });
    _safeInit(() {
      _DistanceScore = prefs.getDouble('ff_DistanceScore') ?? _DistanceScore;
    });
    _safeInit(() {
      _notificationDistanceKm =
          prefs.getDouble('ff_notificationDistanceKm') ?? _notificationDistanceKm;
    });
    _safeInit(() {
      _languageCode = prefs.getString('ff_languageCode') ?? _languageCode;
    });
    _safeInit(() {
      _riskPreset = prefs.getString('ff_riskPreset') ?? _riskPreset;
    });
    _safeInit(() {
      _mlRiskScore = prefs.getDouble('ff_mlRiskScore') ?? _mlRiskScore;
    });
    _safeInit(() {
      _mlPrecip = prefs.getDouble('ff_mlPrecip') ?? _mlPrecip;
    });
    _safeInit(() {
      _mlSoilMoisture = prefs.getDouble('ff_mlSoilMoisture') ?? _mlSoilMoisture;
    });
    _safeInit(() {
      _mlNdvi = prefs.getDouble('ff_mlNdvi') ?? _mlNdvi;
    });
    _safeInit(() {
      _mlLst = prefs.getDouble('ff_mlLst') ?? _mlLst;
      _mlWindU = prefs.getDouble('ff_mlWindU') ?? _mlWindU;
      _mlWindV = prefs.getDouble('ff_mlWindV') ?? _mlWindV;
    });
    _safeInit(() {
      _mlMonthOfYear =
          prefs.getDouble('ff_mlMonthOfYear') ?? _mlMonthOfYear;
    });
    _safeInit(() {
      _mlGridDate = prefs.getString('ff_mlGridDate') ?? _mlGridDate;
    });
    _safeInit(() {
      _blendedRiskScore =
          prefs.getDouble('ff_blendedRiskScore') ?? _blendedRiskScore;
    });
    _safeInit(() {
      _savedFields = SavedField.decodeList(prefs.getString('ff_savedFields'));
    });
    _safeInit(() {
      _activeFieldId = prefs.getString('ff_activeFieldId') ?? _activeFieldId;
    });
  }

  void update(VoidCallback callback) {
    callback();
    notifyListeners();
  }

  late SharedPreferences prefs;

  LatLng? _userLocation = LatLng(26.820553, 30.802498);
  LatLng? get userLocation => _userLocation;
  set userLocation(LatLng? value) {
    _userLocation = value;
    value != null
        ? prefs.setString('ff_userLocation', value.serialize())
        : prefs.remove('ff_userLocation');
  }

  String _nearestObservationText = '';
  String get nearestObservationText => _nearestObservationText;
  set nearestObservationText(String value) {
    _nearestObservationText = value;
  }

  // ── In-memory TTL cache for findNearestObservation ──
  // Keyed by user lat/lng rounded to 0.1° (~11 km). The first call after
  // landing on the home tab pays for the Firestore query; subsequent
  // navigations (FAB → back, tab switches) reuse the cached message until
  // [_nearestCacheTtl] elapses.
  String? _nearestCachedKey;
  DateTime? _nearestCachedAt;
  String? _nearestCachedValue;
  static const Duration _nearestCacheTtl = Duration(minutes: 5);

  String _nearestCacheKey(double lat, double lng) =>
      '${(lat * 10).round()}_${(lng * 10).round()}_$_languageCode';

  String? readNearestObservationCache(LatLng userLocation) {
    final at = _nearestCachedAt;
    if (at == null || _nearestCachedValue == null) return null;
    if (DateTime.now().difference(at) > _nearestCacheTtl) return null;
    final key = _nearestCacheKey(userLocation.latitude, userLocation.longitude);
    if (key != _nearestCachedKey) return null;
    return _nearestCachedValue;
  }

  void writeNearestObservationCache(LatLng userLocation, String value) {
    _nearestCachedKey =
        _nearestCacheKey(userLocation.latitude, userLocation.longitude);
    _nearestCachedAt = DateTime.now();
    _nearestCachedValue = value;
  }

  String _installID = '';
  String get installID => _installID;
  set installID(String value) {
    _installID = value;
    // Fire-and-forget: writing to secure storage is async but we don't want
    // to make every setter site `await`-able. Errors (locked keystore, etc.)
    // fall back to in-memory only, which is acceptable for an install id.
    // ignore: unawaited_futures
    _writeSecureInstallId(value);
    // Clean up any lingering legacy plaintext copy on first set after
    // migration so old SharedPreferences value can't drift.
    prefs.remove('ff_installID');
  }

  String _riskPreset = '';
  String get riskPreset => _riskPreset;
  set riskPreset(String value) {
    _riskPreset = value;
    prefs.setString('ff_riskPreset', value);
  }

  double _mlRiskScore = 0.0;
  double get mlRiskScore => _mlRiskScore;
  set mlRiskScore(double value) {
    _mlRiskScore = value;
    prefs.setDouble('ff_mlRiskScore', value);
  }

  double _mlPrecip = 0.0;
  double get mlPrecip => _mlPrecip;
  set mlPrecip(double value) {
    _mlPrecip = value;
    prefs.setDouble('ff_mlPrecip', value);
  }

  double _mlSoilMoisture = 0.0;
  double get mlSoilMoisture => _mlSoilMoisture;
  set mlSoilMoisture(double value) {
    _mlSoilMoisture = value;
    prefs.setDouble('ff_mlSoilMoisture', value);
  }

  double _mlNdvi = 0.0;
  double get mlNdvi => _mlNdvi;
  set mlNdvi(double value) {
    _mlNdvi = value;
    prefs.setDouble('ff_mlNdvi', value);
  }

  double _mlLst = 0.0;
  double get mlLst => _mlLst;
  set mlLst(double value) {
    _mlLst = value;
    prefs.setDouble('ff_mlLst', value);
  }


  double _mlWindU = 0.0;
  double get mlWindU => _mlWindU;
  set mlWindU(double value) {
    _mlWindU = value;
    prefs.setDouble('ff_mlWindU', value);
  }

  double _mlWindV = 0.0;
  double get mlWindV => _mlWindV;
  set mlWindV(double value) {
    _mlWindV = value;
    prefs.setDouble('ff_mlWindV', value);
  }

  double _mlMonthOfYear = 0.0;
  double get mlMonthOfYear => _mlMonthOfYear;
  set mlMonthOfYear(double value) {
    _mlMonthOfYear = value;
    prefs.setDouble('ff_mlMonthOfYear', value);
  }

  String _mlGridDate = '';
  String get mlGridDate => _mlGridDate;
  set mlGridDate(String value) {
    _mlGridDate = value;
    prefs.setString('ff_mlGridDate', value);
  }

  double _BreedingScore = 0.0;
  double get BreedingScore => _BreedingScore;
  set BreedingScore(double value) {
    _BreedingScore = value;
    prefs.setDouble('ff_BreedingScore', value);
  }

  double _BehaviourScore = 0.0;
  double get BehaviourScore => _BehaviourScore;
  set BehaviourScore(double value) {
    _BehaviourScore = value;
    prefs.setDouble('ff_BehaviourScore', value);
  }

  double _MaturityScore = 0.0;
  double get MaturityScore => _MaturityScore;
  set MaturityScore(double value) {
    _MaturityScore = value;
    prefs.setDouble('ff_MaturityScore', value);
  }

  double _DistanceScore = 0.0;
  double get DistanceScore => _DistanceScore;
  set DistanceScore(double value) {
    _DistanceScore = value;
    prefs.setDouble('ff_DistanceScore', value);
  }

  // Must cover the widest map filter option (90 days) so the home page query
  // returns enough data for all client-side filter selections.
  DateTime? _obsDateRef =
      DateTime.now().subtract(const Duration(days: 90));
  DateTime? get obsDateRef => _obsDateRef;
  set obsDateRef(DateTime? value) {
    _obsDateRef = value;
  }

  String _fcmToken = '';
  String get fcmToken => _fcmToken;
  set fcmToken(String value) {
    _fcmToken = value;
  }

  /// Two-letter language code for the UI (e.g. 'en', 'sw').
  /// Used by [t()] in app_localizations.dart to return the
  /// correct translation for every UI string.
  String _languageCode = 'en';
  String get languageCode => _languageCode;
  set languageCode(String value) {
    _languageCode = value;
    prefs.setString('ff_languageCode', value);
  }

  double _notificationDistanceKm = 50.0;
  double get notificationDistanceKm => _notificationDistanceKm;
  set notificationDistanceKm(double value) {
    _notificationDistanceKm = value;
    prefs.setDouble('ff_notificationDistanceKm', value);
  }

  // ── Pending observation from push-notification tap ──
  // Transient (not persisted) — consumed once by HomePageWidget / FirestoreMap.
  String? _pendingObservationDocId;
  String? get pendingObservationDocId => _pendingObservationDocId;
  set pendingObservationDocId(String? value) {
    _pendingObservationDocId = value;
  }

  double? _pendingCenterLat;
  double? get pendingCenterLat => _pendingCenterLat;
  set pendingCenterLat(double? value) {
    _pendingCenterLat = value;
  }

  double? _pendingCenterLng;
  double? get pendingCenterLng => _pendingCenterLng;
  set pendingCenterLng(double? value) {
    _pendingCenterLng = value;
  }

  // ── Pending risk tile from push-notification tap ──
  // Transient (not persisted) — consumed once by HomePageWidget.
  double? _pendingRiskTileLat;
  double? get pendingRiskTileLat => _pendingRiskTileLat;
  set pendingRiskTileLat(double? value) {
    _pendingRiskTileLat = value;
  }

  double? _pendingRiskTileLng;
  double? get pendingRiskTileLng => _pendingRiskTileLng;
  set pendingRiskTileLng(double? value) {
    _pendingRiskTileLng = value;
  }

  double _blendedRiskScore = 0.0;
  double get blendedRiskScore => _blendedRiskScore;
  set blendedRiskScore(double value) {
    _blendedRiskScore = value;
    prefs.setDouble('ff_blendedRiskScore', value);
  }

  // ── Saved "My Fields" ──────────────────────────────────────────────────
  // The user's saved farm/field locations. Persisted as a JSON list so the
  // Risk tab and the cached briefings survive restarts and work offline.
  List<SavedField> _savedFields = const [];
  List<SavedField> get savedFields => List.unmodifiable(_savedFields);
  set savedFields(List<SavedField> value) {
    _savedFields = List<SavedField>.from(value);
    prefs.setString('ff_savedFields', SavedField.encodeList(_savedFields));
  }

  /// Currently selected field on the Risk tab. Empty string == "Current
  /// location" (GPS) rather than a saved field.
  String _activeFieldId = '';
  String get activeFieldId => _activeFieldId;
  set activeFieldId(String value) {
    _activeFieldId = value;
    prefs.setString('ff_activeFieldId', value);
  }

  void addSavedField(SavedField field) {
    final next = List<SavedField>.from(_savedFields)..add(field);
    savedFields = next;
    notifyListeners();
  }

  void removeSavedField(String id) {
    final next = _savedFields.where((f) => f.id != id).toList();
    savedFields = next;
    if (_activeFieldId == id) {
      activeFieldId = '';
    }
    notifyListeners();
  }

  void renameSavedField(String id, String name) {
    final next = _savedFields
        .map((f) => f.id == id ? f.copyWith(name: name) : f)
        .toList();
    savedFields = next;
    notifyListeners();
  }

  List<Map<String, dynamic>>? _reportsPageCache;
  List<Map<String, dynamic>>? get reportsPageCache => _reportsPageCache;
  set reportsPageCache(List<Map<String, dynamic>>? value) {
    _reportsPageCache = value;
  }

  /// Notifies the reports tab whether it is currently visible.
  /// When set to `false`, [LocustObservationsWidget] trims displayed items
  /// back to the first 50.
  final ValueNotifier<bool> reportsTabActive = ValueNotifier<bool>(false);

  final _reportLoadManager =
      StreamRequestManager<List<LocustObservationsRecord>>();
  Stream<List<LocustObservationsRecord>> reportLoad({
    String? uniqueQueryKey,
    bool? overrideCache,
    required Stream<List<LocustObservationsRecord>> Function() requestFn,
  }) =>
      _reportLoadManager.performRequest(
        uniqueQueryKey: uniqueQueryKey,
        overrideCache: overrideCache,
        requestFn: requestFn,
      );
  void clearReportLoadCache() => _reportLoadManager.clear();
  void clearReportLoadCacheKey(String? uniqueKey) =>
      _reportLoadManager.clearRequest(uniqueKey);

  final _homePageLoadManager =
      StreamRequestManager<List<LocustObservationsRecord>>();
  Stream<List<LocustObservationsRecord>> homePageLoad({
    String? uniqueQueryKey,
    bool? overrideCache,
    required Stream<List<LocustObservationsRecord>> Function() requestFn,
  }) =>
      _homePageLoadManager.performRequest(
        uniqueQueryKey: uniqueQueryKey,
        overrideCache: overrideCache,
        requestFn: requestFn,
      );
  void clearHomePageLoadCache() => _homePageLoadManager.clear();
  void clearHomePageLoadCacheKey(String? uniqueKey) =>
      _homePageLoadManager.clearRequest(uniqueKey);

  final _riskWijLoadManager =
      StreamRequestManager<List<LocustObservationsRecord>>();
  Stream<List<LocustObservationsRecord>> riskWijLoad({
    String? uniqueQueryKey,
    bool? overrideCache,
    required Stream<List<LocustObservationsRecord>> Function() requestFn,
  }) =>
      _riskWijLoadManager.performRequest(
        uniqueQueryKey: uniqueQueryKey,
        overrideCache: overrideCache,
        requestFn: requestFn,
      );
  void clearRiskWijLoadCache() => _riskWijLoadManager.clear();
  void clearRiskWijLoadCacheKey(String? uniqueKey) =>
      _riskWijLoadManager.clearRequest(uniqueKey);
}

void _safeInit(Function() initializeField) {
  try {
    initializeField();
  } catch (_) {}
}

Future _safeInitAsync(Function() initializeField) async {
  try {
    await initializeField();
  } catch (_) {}
}

// --- Secure storage for the install id ---------------------------------
//
// The install id is the document key in `Push_notifications/{installID}` and
// effectively a stable per-device identifier. Plain SharedPreferences stores
// it world-readable on rooted/jailbroken devices; flutter_secure_storage
// uses Keychain (iOS), EncryptedSharedPreferences (Android), DPAPI (Windows),
// and libsecret/Keychain on desktop. On web there is no real secure store so
// we fall back to localStorage (handled by the package itself); not great
// but no worse than today's behaviour.
const _kInstallIdKey = 'ff_installID_v2';
const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(encryptedSharedPreferences: true),
);

Future<String?> _readSecureInstallId() async {
  if (kIsWeb) return null;
  try {
    return await _secureStorage.read(key: _kInstallIdKey);
  } catch (e) {
    debugPrint('[app_state] secure read failed: $e');
    return null;
  }
}

Future<void> _writeSecureInstallId(String value) async {
  if (kIsWeb) return;
  try {
    await _secureStorage.write(key: _kInstallIdKey, value: value);
  } catch (e) {
    debugPrint('[app_state] secure write failed: $e');
  }
}
