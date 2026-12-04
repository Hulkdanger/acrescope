import 'dart:async';
import 'dart:math';
import 'dart:ui';

import '/backend/backend.dart';
import '/components/card15_dashboard_widget.dart';
import '/flutter_flow/flutter_flow_animations.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/flutter_flow/flutter_flow_widgets.dart';
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import '/custom_code/actions/index.dart' as actions;
import '/custom_code/widgets/index.dart' as custom_widgets;
import '/flutter_flow/random_data_util.dart' as random_data;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmap;
import 'package:collection/collection.dart';
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '/flutter_flow/nav/nav.dart';
import '/app_localizations.dart';
import '/home_page/viewport_report_list.dart';
import '/localization_helpers.dart';
import '/perf/perf_tracer.dart';
import '/ui/ui_kit.dart';
import '/backend/observation_repository.dart';
import '/main.dart';
import '/services/connectivity_service.dart';
import '/services/sighting_queue_service.dart';
import 'home_page_model.dart';
export 'home_page_model.dart';

class HomePageWidget extends StatefulWidget {
  const HomePageWidget({super.key});

  static String routeName = 'homePage';
  static String routePath = '/homePage';

  @override
  State<HomePageWidget> createState() => _HomePageWidgetState();
}

class _HomePageWidgetState extends State<HomePageWidget>
    with TickerProviderStateMixin {
  late HomePageModel _model;

  final scaffoldKey = GlobalKey<ScaffoldState>();
  final GlobalKey<custom_widgets.FirestoreMapState> _mapKey = GlobalKey();
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  LatLng? currentUserLocationValue;

  final animationsMap = <String, AnimationInfo>{};

  /// Guards against showing the observation bottom sheet more than once for the
  /// same pending notification (build can re-run multiple times).
  String? _lastHandledPendingDocId;

  /// Guards against handling the same pending risk tile twice.
  double? _lastHandledRiskTileLat;

  /// Stream held in state so `build()` doesn't rebuild the Firestore query
  /// on every frame. The cached `StreamRequestManager` in FFAppState already
  /// dedupes, but binding the stream here also avoids re-subscribing.
  Stream<List<LocustObservationsRecord>>? _observationsStream;

  /// Latest successful snapshot; used to render content while a refresh is
  /// in flight (stale-while-revalidate behaviour) and to skip the skeleton
  /// on subsequent visits.
  List<LocustObservationsRecord>? _latestObservations;
  List<LocustObservationsRecord> _visibleRecords = [];
  gmap.LatLngBounds? _currentBounds;

  /// Perf trace for time-to-first-data — stopped the first time we receive
  /// a non-null snapshot from Firestore.
  PerfTracer? _firstDataTrace;
  bool _firstDataLogged = false;

  /// Counter so the user can force a stream rebuild via the "Retry" button
  /// in the error state.
  int _retryToken = 0;

  /// Firestore reference of the marker the user last tapped.  Used to scroll
  /// and highlight the matching card in [ViewportReportList].
  DocumentReference? _selectedRecordRef;

  /// Quick-filter chips applied to the bottom-sheet list. Filtering happens on
  /// the already-viewport-clipped `_visibleRecords`; the map itself still
  /// shows all observations so context is never lost.
  _TimeFilter _activeTimeFilter = _TimeFilter.days30;
  Set<ReportRiskLevel> _activeRiskFilters = {};
  String? _lastLanguageCode;

  int _lastRiskListLength = -1;
  double? _lastRiskLat;
  double? _lastRiskLon;

  void _maybeUpdateRisk(List<LocustObservationsRecord> obs, LatLng? loc) {
    if (obs.length == _lastRiskListLength &&
        loc?.latitude == _lastRiskLat &&
        loc?.longitude == _lastRiskLon) {
      return;
    }
    _lastRiskListLength = obs.length;
    _lastRiskLat = loc?.latitude;
    _lastRiskLon = loc?.longitude;
    unawaited(actions.updateRiskScores(obs, loc));
  }

  void _loadPersistedFilters() {
    final prefs = FFAppState().prefs;
    final timeStr = prefs.getString('home_time_filter');
    if (timeStr != null) {
      _activeTimeFilter = _TimeFilter.values.firstWhere(
        (e) => e.name == timeStr, 
        orElse: () => _TimeFilter.days30,
      );
    }
    
    final riskStrs = prefs.getStringList('home_risk_filters');
    if (riskStrs != null) {
      _activeRiskFilters = riskStrs.map((s) {
        if (s == 'high') return ReportRiskLevel.high;
        if (s == 'medium') return ReportRiskLevel.medium;
        return ReportRiskLevel.low;
      }).toSet();
    }
  }

  void _savePersistedFilters() {
    final prefs = FFAppState().prefs;
    prefs.setString('home_time_filter', _activeTimeFilter.name);
    prefs.setStringList(
      'home_risk_filters', 
      _activeRiskFilters.map((e) => e.name).toList(),
    );
  }

  @override
  void initState() {
    super.initState();
    _loadPersistedFilters();
    _model = createModel(context, () => HomePageModel());

    _firstDataTrace = PerfTracer.start('home_first_data');
    _rebuildStream();

    // On page load action. All I/O here is fire-and-forget so the map and
    // observation list don't wait for push registration, location fix, or
    // nearest-observation computation before showing their first frame.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      unawaited(_initPageAsync());
    });

    animationsMap.addAll({
      'containerOnPageLoadAnimation': AnimationInfo(
        trigger: AnimationTrigger.onPageLoad,
        effectsBuilder: () => [
          MoveEffect(
            curve: Curves.easeInOut,
            delay: 0.0.ms,
            duration: 600.0.ms,
            begin: Offset(0.0, 0.0),
            end: Offset(0.0, 0.0),
          ),
        ],
      ),
    });
  }

  void _rebuildStream() {
    _observationsStream = ObservationRepository()
        .getRecentObservationsStream()
        .map((records) => records.take(1500).toList());
  }

  Future<void> _initPageAsync() async {
    try {
      await actions.setDarkStatusBar();
    } catch (_) {}

    try {
      final loc = await getCurrentUserLocation(
        defaultLocation: LatLng(0.0, 0.0),
      );
      currentUserLocationValue = loc;
      // Only update userLocation if we got a real location (not the 0,0
      // default). Without this guard the map snaps to null-island whenever
      // location services are slow to return.
      final bool hasRealFix = loc.latitude != 0.0 || loc.longitude != 0.0;
      if (hasRealFix) {
        FFAppState().userLocation = loc;
      }
      if (mounted) safeSetState(() {});
    } catch (e) {
      debugPrint('[home] getCurrentUserLocation failed: $e');
    }

    if (FFAppState().installID.isEmpty) {
      FFAppState().installID =
          random_data.randomString(12, 16, true, true, true);
      if (mounted) safeSetState(() {});
    }

    // Push registration is a Cloud Functions round-trip; it must never block
    // the first UI frame. Also retry once after FCM token settles.
    unawaited(_registerPushWithRetry());

    // Defer findNearestObservation: this hits Firestore for up to a few
    // thousand recent observations, plus an isolate scan. Run it after the
    // home tab has had time to settle so it never overlaps the first paint
    // or a user tap landing on the home tab. The action itself uses an
    // FFAppState TTL cache, so the second visit returns instantly.
    Future.delayed(const Duration(milliseconds: 600), () async {
      if (!mounted) return;
      try {
        _model.nearestObservationText = await actions.findNearestObservation(
          context,
          FFAppState().userLocation,
        );
      } catch (e) {
        debugPrint('[home] findNearestObservation failed: $e');
      }
    });
  }

  Future<void> _registerPushWithRetry() async {
    try {
      await actions.registerPushDeviceIfReady();
    } catch (_) {}
    // FCM token may not be ready on cold start; retry once.
    await Future.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    try {
      await actions.registerPushDeviceIfReady();
    } catch (_) {}
  }

  void _updateVisibleRecords() {
    if (_latestObservations == null) return;

    if (_currentBounds == null) {
      if (mounted) {
        setState(() {
          _visibleRecords = _latestObservations!;
        });
      }
      return;
    }

    final bounds = _currentBounds!;
    final filtered = _latestObservations!.where((record) {
      if (record.location == null) return false;
      final lat = record.location!.latitude;
      final lng = record.location!.longitude;

      final inLat =
          lat >= bounds.southwest.latitude && lat <= bounds.northeast.latitude;
      bool inLng;
      if (bounds.southwest.longitude <= bounds.northeast.longitude) {
        inLng = lng >= bounds.southwest.longitude &&
            lng <= bounds.northeast.longitude;
      } else {
        inLng = lng >= bounds.southwest.longitude ||
            lng <= bounds.northeast.longitude;
      }
      return inLat && inLng;
    }).toList();

    if (mounted) {
      setState(() {
        _visibleRecords = filtered;
      });
    }
  }

  /// Apply the active quick-filters to a list of records.
  ///
  /// The filters operate on whatever is already in the map viewport so the
  /// list always reflects "things I can see". "Nearby" uses the user's
  /// location when available and falls back to "everything in viewport"
  /// otherwise.
  List<LocustObservationsRecord> _applyFilter(
      List<LocustObservationsRecord> source) {
    var filtered = source;

    final now = DateTime.now();
    DateTime cutoff;
    switch (_activeTimeFilter) {
      case _TimeFilter.days7:
        cutoff = now.subtract(const Duration(days: 7));
        break;
      case _TimeFilter.days30:
        cutoff = now.subtract(const Duration(days: 30));
        break;
      case _TimeFilter.days60:
        cutoff = now.subtract(const Duration(days: 60));
        break;
      case _TimeFilter.days90:
        cutoff = now.subtract(const Duration(days: 90));
        break;
    }
    filtered = filtered
        .where((r) => r.obsDate != null && r.obsDate!.isAfter(cutoff))
        .toList();

    if (_activeRiskFilters.isNotEmpty) {
      filtered = filtered
          .where((r) => _activeRiskFilters.contains(reportRiskLevel(r)))
          .toList();
    }

    return filtered;
  }

  /// Great-circle distance in kilometres between two lat/lng pairs.
  /// Local copy so we don't pull in a math package just for one call.
  static double _haversineKm(
      double lat1, double lon1, double lat2, double lon2) {
    const double earthRadiusKm = 6371.0;
    final dLat = (lat2 - lat1) * pi / 180.0;
    final dLon = (lon2 - lon1) * pi / 180.0;
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(lat1 * pi / 180.0) *
            cos(lat2 * pi / 180.0) *
            sin(dLon / 2) *
            sin(dLon / 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return earthRadiusKm * c;
  }

  @override
  void dispose() {
    _model.dispose();
    _sheetController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Only listen for the FFAppState fields this build actually reads.
    // userLocation drives the map center; languageCode drives translations.
    // Watching the entire FFAppState rebuilt the home page on every score
    // setter (mlRiskScore, blendedRiskScore, …) which is wasteful since
    // those values are displayed by the Card15Dashboard subtree below.
    final currentLang = context.select<FFAppState, String>((s) => s.languageCode);
    context.select<FFAppState, LatLng?>((s) => s.userLocation);
    context.select<FFAppState, double>((s) => s.blendedRiskScore);

    if (_lastLanguageCode != null && _lastLanguageCode != currentLang) {
      _lastLanguageCode = currentLang;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        try {
          final text = await actions.findNearestObservation(
            context,
            FFAppState().userLocation,
          );
          safeSetState(() {
            _model.nearestObservationText = text;
          });
        } catch (e) {
          debugPrint('[home] nearest update failed: $e');
        }
      });
    } else if (_lastLanguageCode == null) {
      _lastLanguageCode = currentLang;
    }

    return StreamBuilder<List<LocustObservationsRecord>>(
      key: ValueKey('home-stream-$_retryToken'),
      stream: _observationsStream,
      builder: (context, snapshot) {
        // Real error surfaced by Firestore (permission denied, network
        // unreachable with no cache, etc.). Show a friendly retry UI
        // instead of a blank screen.
        if (snapshot.hasError && _latestObservations == null) {
          debugPrint('[home] stream error: ${snapshot.error}');
          
          if (AppStateNotifier.instance.showSplashImage) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              AppStateNotifier.instance.stopShowingSplashImage();
            });
          }

          final errorStr = snapshot.error.toString().toLowerCase();
          if (errorStr.contains('permission-denied') || errorStr.contains('permission denied')) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.security, color: Colors.red, size: 64),
                    const SizedBox(height: 16),
                    Text(
                      'Firebase App Check Denied Access',
                      style: FlutterFlowTheme.of(context).headlineSmall.override(
                            fontFamily: 'Sora',
                            color: Colors.red,
                          ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Your local device does not have a whitelisted App Check debug token. Please check your console logs for "Enter this debug secret into the Firebase console", copy the token, and whitelist it in the Firebase Console under App Check > Apps.',
                      style: FlutterFlowTheme.of(context).bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton(
                      onPressed: () {
                        safeSetState(() {
                          _rebuildStream();
                          _retryToken++;
                        });
                      },
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }

          return FriendlyErrorState(
            onRetry: () {
              safeSetState(() {
                _rebuildStream();
                _retryToken++;
              });
            },
          );
        }

        // Loading state: only show the skeleton the *first* time. Once we
        // have data, keep rendering the real UI while a refresh is pending
        // so tab-switches don't blink back to placeholders.
        if (!snapshot.hasData && _latestObservations == null) {
          return const HomePageSkeleton();
        }

        final List<LocustObservationsRecord>
            homePageLocustObservationsRecordList =
            snapshot.data ?? _latestObservations ?? const [];
            
        _maybeUpdateRisk(homePageLocustObservationsRecordList, FFAppState().userLocation);

        // Memoize latest successful snapshot for stale-while-revalidate.
        if (snapshot.hasData) {
          final incoming = snapshot.data!;
          final bool observationsListChanged =
              !identical(incoming, _latestObservations);
          _latestObservations = incoming;
          // [_visibleRecords] used to rely only on [onBoundsChanged], which runs
          // after the map's first camera-idle — so the sheet stayed empty and
          // looked "stuck" until then. Sync as soon as Firestore delivers data
          // (and again whenever the stream emits a new list).
          if (observationsListChanged) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              _updateVisibleRecords();
            });
          }
          if (!_firstDataLogged) {
            _firstDataLogged = true;
            _firstDataTrace?.setMetric(
              'observations',
              homePageLocustObservationsRecordList.length,
            );
            _firstDataTrace?.stop();
            _firstDataTrace = null;
          }
        }

        // Dismiss the splash screen once home page data is ready.
        if (AppStateNotifier.instance.showSplashImage) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            AppStateNotifier.instance.stopShowingSplashImage();
          });
        }

        // ── Check for a pending notification-tapped observation ──
        final pendingDocId = FFAppState().pendingObservationDocId;
        if (pendingDocId != null &&
            pendingDocId.isNotEmpty &&
            pendingDocId != _lastHandledPendingDocId) {
          _lastHandledPendingDocId = pendingDocId;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _showObservationFromNotification(pendingDocId);
          });
        }

        // ── Check for a pending risk tile notification tap ──
        final pendingRiskLat = FFAppState().pendingRiskTileLat;
        final pendingRiskLng = FFAppState().pendingRiskTileLng;
        if (pendingRiskLat != null &&
            pendingRiskLng != null &&
            pendingRiskLat != _lastHandledRiskTileLat) {
          _lastHandledRiskTileLat = pendingRiskLat;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            FFAppState().pendingRiskTileLat = null;
            FFAppState().pendingRiskTileLng = null;
            FFAppState().userLocation = LatLng(pendingRiskLat, pendingRiskLng);
            safeSetState(() {});
          });
        }

        final filteredRecords = _applyFilter(_visibleRecords);
        final screenHeight = MediaQuery.of(context).size.height;

        return GestureDetector(
          onTap: () {
            FocusScope.of(context).unfocus();
            FocusManager.instance.primaryFocus?.unfocus();
          },
          child: Scaffold(
            key: scaffoldKey,
            backgroundColor: Color(0xFFFFFDEA),
            body: SafeArea(
              top: true,
              child: Align(
                alignment: AlignmentDirectional(0.0, 0.0),
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: 400.0,
                  ),
                  decoration: BoxDecoration(),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: custom_widgets.FirestoreMap(
                          key: _mapKey,
                          width: MediaQuery.sizeOf(context).width,
                          height: MediaQuery.sizeOf(context).height,
                          defaultZoom: 4.0,
                          showLocation: true,
                          showCompass: false,
                          showMapToolbar: false,
                          showTraffic: false,
                          allowZoom: true,
                          showZoomControls: false,
                          centerCoordinates: FFAppState().userLocation,
                          observations: _applyFilter(
                              homePageLocustObservationsRecordList),
                          onBoundsChanged: (bounds) {
                            _currentBounds = bounds;
                            _updateVisibleRecords();
                          },
                          onMarkerDocTapped: (docRefId) {
                            // Find the matching record by Firestore document ID
                            // (reliable, unlike lat/lng string matching).
                            final allRecords = _applyFilter(_visibleRecords);
                            LocustObservationsRecord? matched;
                            for (final r in allRecords) {
                              if (r.reference.id == docRefId) {
                                matched = r;
                                break;
                              }
                            }

                            if (matched != null) {
                              final matchedRecord = matched!;
                              // If it's already selected, clear it momentarily so
                              // didUpdateWidget triggers again for re-scrolling.
                              if (_selectedRecordRef ==
                                  matchedRecord.reference) {
                                setState(() {
                                  _selectedRecordRef = null;
                                });
                              }

                              // Expand the sheet first, so it starts animating.
                              if (_sheetController.isAttached) {
                                _sheetController.animateTo(
                                  0.6,
                                  duration: const Duration(milliseconds: 300),
                                  curve: Curves.easeInOut,
                                );
                              }

                              // Delay setting the selected record until the sheet animation
                              // is underway. This gives the list time to lay out its larger height
                              // before we try to scroll to the item.
                              Future.delayed(const Duration(milliseconds: 50),
                                  () {
                                if (mounted) {
                                  setState(() {
                                    _selectedRecordRef =
                                        matchedRecord.reference;
                                  });
                                }
                              });
                            }
                          },
                          onClickMarker: () async {},
                        ),
                      ),

                      Positioned(
                        top: 12.0,
                        left: 12.0,
                        right: 12.0,
                        child: _BrandedTopBar(
                          riskScore: FFAppState().blendedRiskScore,
                          onRiskTap: () {
                            NavBarController.maybeOf(context)?.switchTo(1);
                          },
                        ),
                      ),

                      // Compact circular report-sighting FAB that floats just
                      // above the bottom sheet's current position so it
                      // never overlaps the list or the brand bar.
                      AnimatedBuilder(
                        animation: _sheetController,
                        builder: (context, _) {
                          final sheetSize = _sheetController.isAttached
                              ? _sheetController.size
                              : 0.3;
                          final fabBottom = (screenHeight * sheetSize) + 16.0;
                          final fabOpacity = sheetSize >= 0.85 ? 0.0 : 1.0;
                          return Positioned(
                            right: 16.0,
                            bottom: fabBottom,
                            child: IgnorePointer(
                              ignoring: fabOpacity == 0.0,
                              child: AnimatedOpacity(
                                opacity: fabOpacity,
                                duration: const Duration(milliseconds: 180),
                                child: _ReportFab(
                                  onPressed: () {
                                    NavBarController.maybeOf(context)
                                        ?.switchTo(2);
                                  },
                                ),
                              ),
                            ),
                          );
                        },
                      ),

                      // Draggable Bottom Sheet with Reports
                      DraggableScrollableSheet(
                        controller: _sheetController,
                        initialChildSize: 0.3,
                        minChildSize: 0.1,
                        maxChildSize: 0.9,
                        snap: true,
                        snapSizes: const [0.1, 0.3, 0.6, 0.9],
                        builder: (context, scrollController) {
                          return Container(
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.vertical(
                                  top: Radius.circular(24)),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black12,
                                  blurRadius: 16,
                                  offset: Offset(0, -4),
                                ),
                              ],
                            ),
                            child: CustomScrollView(
                              controller: scrollController,
                              physics: const ClampingScrollPhysics(),
                              slivers: [
                                // ── Header: drag handle + title row ──
                                // This entire area now participates in the
                                // sheet's scroll/drag mechanics, so swiping
                                // up/down on the bar or the title area
                                // expands/contracts the sheet.
                                SliverAppBar(
                                  floating: true,
                                  snap: true,
                                  automaticallyImplyLeading: false,
                                  backgroundColor: Colors.white,
                                  surfaceTintColor: Colors.transparent,
                                  elevation: 0,
                                  toolbarHeight: 120,
                                  titleSpacing: 0,
                                  title: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // Drag Handle
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () {
                                          if (_sheetController.isAttached) {
                                            final isCollapsed =
                                                _sheetController.size <= 0.15;
                                            _sheetController.animateTo(
                                              isCollapsed ? 0.3 : 0.1,
                                              duration:
                                                  const Duration(milliseconds: 300),
                                              curve: Curves.easeInOut,
                                            );
                                          }
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                              top: 12, bottom: 16),
                                          child: Center(
                                            child: Container(
                                              width: 48,
                                              height: 5,
                                              decoration: BoxDecoration(
                                                color: Colors.grey.shade300,
                                                borderRadius:
                                                    BorderRadius.circular(3),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),

                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            24.0, 0.0, 16.0, 4.0),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.center,
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    t('n_sightings').replaceAll(
                                                      '{count}',
                                                      filteredRecords.length
                                                          .toString(),
                                                    ),
                                                    style: const TextStyle(
                                                      fontFamily: 'Sora',
                                                      fontWeight: FontWeight.w700,
                                                      fontSize: 18,
                                                      color: Colors.black87,
                                                    ),
                                                  ),
                                                  if (_model.nearestObservationText !=
                                                          null &&
                                                      _model.nearestObservationText!
                                                          .isNotEmpty) ...[
                                                    const SizedBox(height: 2),
                                                    Row(
                                                      children: [
                                                        Icon(
                                                          Icons.near_me_rounded,
                                                          size: 12,
                                                          color: Theme.of(context)
                                                              .primaryColor,
                                                        ),
                                                        const SizedBox(width: 4),
                                                        Expanded(
                                                          child: Text(
                                                            _model
                                                                .nearestObservationText!,
                                                            style: TextStyle(
                                                              fontFamily: 'Sora',
                                                              fontSize: 12,
                                                              color: Colors
                                                                  .grey.shade600,
                                                              fontWeight:
                                                                  FontWeight.w500,
                                                            ),
                                                            softWrap: true,
                                                            maxLines: 2,
                                                            overflow: TextOverflow.visible,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                            Container(
                                              decoration: BoxDecoration(
                                                color: (_activeTimeFilter !=
                                                            _TimeFilter.days30 ||
                                                        _activeRiskFilters
                                                            .isNotEmpty)
                                                    ? Theme.of(context)
                                                        .primaryColor
                                                        .withOpacity(0.1)
                                                    : const Color(0xFFF8F9FA),
                                                shape: BoxShape.circle,
                                              ),
                                              child: IconButton(
                                                icon: Icon(
                                                  (_activeTimeFilter !=
                                                              _TimeFilter.days30 ||
                                                          _activeRiskFilters
                                                              .isNotEmpty)
                                                      ? Icons.filter_alt_rounded
                                                      : Icons.filter_list_rounded,
                                                  color:
                                                      Theme.of(context).primaryColor,
                                                  size: 24,
                                                ),
                                                onPressed: () {
                                                  showModalBottomSheet(
                                                    context: context,
                                                    isScrollControlled: true,
                                                    backgroundColor:
                                                        Colors.transparent,
                                                    builder: (ctx) => _FilterModal(
                                                      initialTimeFilter:
                                                          _activeTimeFilter,
                                                      initialRiskFilters:
                                                          _activeRiskFilters,
                                                      onApply: (time, risk) {
                                                        setState(() {
                                                          _activeTimeFilter = time;
                                                          _activeRiskFilters = risk;
                                                          _savePersistedFilters();
                                                        });
                                                      },
                                                    ),
                                                  );
                                                },
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),

                                      const SizedBox(height: 10),
                                      const Divider(
                                          height: 1,
                                          thickness: 1,
                                          color: Color(0xFFF0F0F0)),
                                    ],
                                  ),
                                ),

                                // ── Report list (or filtered-empty state) ──
                                if (filteredRecords.isEmpty &&
                                    (_activeTimeFilter != _TimeFilter.days30 ||
                                        _activeRiskFilters.isNotEmpty))
                                  SliverFillRemaining(
                                    hasScrollBody: false,
                                    child: _FilteredEmptyState(
                                      onClear: () {
                                        setState(() {
                                          _activeTimeFilter = _TimeFilter.days30;
                                          _activeRiskFilters = {};
                                          _savePersistedFilters();
                                        });
                                      },
                                    ),
                                  )
                                else
                                  ViewportReportList(
                                    records: filteredRecords,
                                    scrollController: scrollController,
                                    selectedRecordRef: _selectedRecordRef,
                                    onCardTap: (record) {
                                      setState(() {
                                        _selectedRecordRef =
                                            record.reference;
                                      });
                                      if (record.location != null) {
                                        _mapKey.currentState
                                            ?.animateToLocation(
                                          record.location!.latitude,
                                          record.location!.longitude,
                                        );
                                      }
                                    },
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ──────────────────────────────────────────────────────────────────────────
  //  Notification-tap → observation detail bottom sheet
  // ──────────────────────────────────────────────────────────────────────────

  /// Fetches the observation document from Firestore and presents a detail
  /// bottom sheet. Called when the user opens the app via a push notification.
  Future<void> _showObservationFromNotification(String docId) async {
    // Consume the pending state so it won't fire again.
    FFAppState().pendingObservationDocId = null;

    try {
      final docRef = LocustObservationsRecord.collection.doc(docId);
      final record = await LocustObservationsRecord.getDocumentOnce(docRef);

      if (!mounted) return;

      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => _ObservationDetailSheet(observation: record),
      );
    } catch (e) {
      debugPrint('[Notification] Failed to load observation $docId: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t('could_not_load_observation'),
            style: TextStyle(fontFamily: 'Sora'),
          ),
        ),
      );
    }
  }
}

// ════════════════════════════════════════════════════════════════════════════
//  Home page chrome — branded top bar, FAB, filter chips
// ════════════════════════════════════════════════════════════════════════════

/// Slim translucent brand bar that floats over the map.
///
/// Holds: brand mark + wordmark + tagline on the left, and a tappable
/// risk pill on the right. Replaces the old large welcome card so the
/// map is no longer occluded by ~140 px of chrome.
class _BrandedTopBar extends StatelessWidget {
  const _BrandedTopBar({
    required this.riskScore,
    required this.onRiskTap,
  });

  /// Blended risk score in the 0.0–1.0 range. Anything outside that
  /// is clamped before display.
  final double riskScore;
  final VoidCallback onRiskTap;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).primaryColor;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.88),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: Colors.white.withOpacity(0.6),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.08),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: primary,
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.all(4),
                child: Image.asset(
                  'assets/images/splash_logo.png',
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: const Text(
                        'AcreScope',
                        style: TextStyle(
                          fontFamily: 'Sora',
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          color: Colors.black87,
                          height: 1.1,
                        ),
                      ),
                    ),
                    Text(
                      t('app_tagline') ?? 'Locust Tracking',
                      style: TextStyle(
                        fontFamily: 'Sora',
                        fontSize: 11,
                        color: Colors.grey.shade600,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              const _ConnectivityDot(),
              const SizedBox(width: 8),
              _RiskPill(score: riskScore, onTap: onRiskTap),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small live connectivity indicator that also surfaces a one-time toast when
/// the device transitions between offline and online, and nudges the outbox to
/// sync when coverage returns.
class _ConnectivityDot extends StatefulWidget {
  const _ConnectivityDot();

  @override
  State<_ConnectivityDot> createState() => _ConnectivityDotState();
}

class _ConnectivityDotState extends State<_ConnectivityDot> {
  late bool _last;

  @override
  void initState() {
    super.initState();
    _last = ConnectivityService().isOnline.value;
    ConnectivityService().isOnline.addListener(_onChange);
  }

  @override
  void dispose() {
    ConnectivityService().isOnline.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final online = ConnectivityService().isOnline.value;
    if (online == _last) return;
    _last = online;
    if (!mounted) return;
    setState(() {});

    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    if (online) {
      final pending = SightingQueueService().pendingCount.value;
      messenger.showSnackBar(SnackBar(
        backgroundColor: const Color(0xFF388E3C),
        duration: const Duration(seconds: 3),
        content: Text(
          pending > 0
              ? t('back_online_syncing').replaceAll('{n}', '$pending')
              : t('back_online'),
          style: const TextStyle(fontFamily: 'Sora'),
        ),
      ));
    } else {
      messenger.showSnackBar(SnackBar(
        backgroundColor: Colors.blueGrey[700],
        duration: const Duration(seconds: 3),
        content: Text(
          t('offline_cached_notice'),
          style: const TextStyle(fontFamily: 'Sora'),
        ),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ConnectivityService().isOnline,
      builder: (context, online, _) {
        final color =
            online ? const Color(0xFF388E3C) : Colors.grey.shade500;
        return Tooltip(
          message: online ? t('online') : t('offline'),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              boxShadow: [
                BoxShadow(
                  color: color.withOpacity(0.5),
                  blurRadius: online ? 6 : 0,
                  spreadRadius: online ? 1 : 0,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Compact tappable chip that summarises the user's current risk level.
/// Background colour shifts from green → orange → red as the score climbs.
class _RiskPill extends StatelessWidget {
  const _RiskPill({required this.score, required this.onTap});

  final double score;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final clamped = score.isFinite ? score.clamp(0.0, 1.0) : 0.0;
    final percent = (clamped * 100).round();
    Color bg;
    Color fg;
    if (clamped >= 0.67) {
      bg = Colors.red.shade50;
      fg = Colors.red.shade700;
    } else if (clamped >= 0.34) {
      bg = Colors.orange.shade50;
      fg = Colors.orange.shade800;
    } else {
      bg = const Color(0xFFE8F5E9);
      fg = const Color(0xFF2E7D32);
    }
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: fg.withOpacity(0.25), width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: fg,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${t('your_risk') ?? 'Risk'}  $percent',
                style: TextStyle(
                  fontFamily: 'Sora',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact circular FAB for reporting a new sighting. Stays small so it
/// doesn't dominate the map; the bottom-nav's "Post" tab is still the
/// canonical entry point.
class _ReportFab extends StatelessWidget {
  const _ReportFab({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).primaryColor;
    return Semantics(
      button: true,
      label: t('nav_post') ?? 'Post',
      child: Material(
        color: primary,
        elevation: 6,
        shadowColor: Colors.black38,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            child: const Icon(
              Icons.add_location_alt_rounded,
              color: Colors.white,
              size: 26,
            ),
          ),
        ),
      ),
    );
  }
}

enum _TimeFilter { days7, days30, days60, days90 }

class _FilterModal extends StatefulWidget {
  const _FilterModal({
    required this.initialTimeFilter,
    required this.initialRiskFilters,
    required this.onApply,
  });

  final _TimeFilter initialTimeFilter;
  final Set<ReportRiskLevel> initialRiskFilters;
  final Function(_TimeFilter, Set<ReportRiskLevel>) onApply;

  @override
  State<_FilterModal> createState() => _FilterModalState();
}

class _FilterModalState extends State<_FilterModal> {
  late _TimeFilter _timeFilter;
  late Set<ReportRiskLevel> _riskFilters;

  @override
  void initState() {
    super.initState();
    _timeFilter = widget.initialTimeFilter;
    _riskFilters = Set.from(widget.initialRiskFilters);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 48,
              height: 5,
              margin: const EdgeInsets.only(bottom: 24),
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          Text(
            t('filter'),
            style: const TextStyle(
              fontFamily: 'Sora',
              fontWeight: FontWeight.w700,
              fontSize: 20,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            t('time_range'),
            style: TextStyle(
              fontFamily: 'Sora',
              fontWeight: FontWeight.w600,
              fontSize: 14,
              color: Colors.grey.shade700,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildTimeChip(_TimeFilter.days7, t('n_days').replaceAll('{n}', '7')),
              _buildTimeChip(_TimeFilter.days30, t('n_days').replaceAll('{n}', '30')),
              _buildTimeChip(_TimeFilter.days60, t('n_days').replaceAll('{n}', '60')),
              _buildTimeChip(_TimeFilter.days90, t('n_days').replaceAll('{n}', '90')),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            t('risk_levels'),
            style: TextStyle(
              fontFamily: 'Sora',
              fontWeight: FontWeight.w600,
              fontSize: 14,
              color: Colors.grey.shade700,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildRiskChip(ReportRiskLevel.high, t('risk_high')),
              _buildRiskChip(ReportRiskLevel.medium, t('risk_medium')),
              _buildRiskChip(ReportRiskLevel.low, t('risk_low')),
            ],
          ),
          const SizedBox(height: 32),
          _ApplyButton(
            label: t('apply'),
            onTap: () {
              widget.onApply(_timeFilter, _riskFilters);
              Navigator.of(context).pop();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTimeChip(_TimeFilter filter, String label) {
    final isSelected = _timeFilter == filter;
    final theme = Theme.of(context);
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (selected) {
        if (selected) {
          setState(() {
            _timeFilter = filter;
          });
        }
      },
      selectedColor: theme.primaryColor.withOpacity(0.15),
      labelStyle: TextStyle(
        fontFamily: 'Sora',
        color: isSelected ? theme.primaryColor : Colors.black87,
        fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
      ),
      backgroundColor: Colors.grey.shade100,
      side: BorderSide(
        color: isSelected ? theme.primaryColor : Colors.grey.shade300,
      ),
    );
  }

  Widget _buildRiskChip(ReportRiskLevel level, String label) {
    final isSelected = _riskFilters.contains(level);
    final theme = Theme.of(context);
    return FilterChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (selected) {
        setState(() {
          if (selected) {
            _riskFilters.add(level);
          } else {
            _riskFilters.remove(level);
          }
        });
      },
      selectedColor: theme.primaryColor.withOpacity(0.15),
      labelStyle: TextStyle(
        fontFamily: 'Sora',
        color: isSelected ? theme.primaryColor : Colors.black87,
        fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
      ),
      backgroundColor: Colors.grey.shade100,
      side: BorderSide(
        color: isSelected ? theme.primaryColor : Colors.grey.shade300,
      ),
    );
  }
}

/// Friendly empty state shown when the user has applied a filter and no
/// records in the current viewport satisfy it. Offers a one-tap escape.
class _FilteredEmptyState extends StatelessWidget {
  const _FilteredEmptyState({required this.onClear});

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.filter_alt_off_rounded,
              size: 40,
              color: Colors.grey.shade400,
            ),
            const SizedBox(height: 12),
            Text(
              t('no_observations_match'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Sora',
                fontSize: 14,
                color: Colors.grey.shade600,
              ),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: onClear,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(t('reset')),
            ),
          ],
        ),
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
//  Observation Detail Bottom Sheet
// ════════════════════════════════════════════════════════════════════════════

class _ObservationDetailSheet extends StatelessWidget {
  const _ObservationDetailSheet({required this.observation});

  final LocustObservationsRecord observation;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);

    return DraggableScrollableSheet(
      initialChildSize: 0.45,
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
              // ── Drag handle ──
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

              // ── Title ──
              Row(
                children: [
                  Icon(Icons.warning_amber_rounded,
                      color: Color(0xFFF9A825), size: 28),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      t('locust_swarm_alert'),
                      style: theme.headlineSmall?.copyWith(
                        fontFamily: 'Sora',
                        fontWeight: FontWeight.w700,
                        color: Colors.black87,
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: 6),
              Text(
                observation.ucg == 'Yes'
                    ? t('community_generated_observation')
                    : t('official_observation'),
                style: theme.bodySmall?.copyWith(
                  fontFamily: 'Sora',
                  color: Colors.grey[600],
                ),
              ),

              Divider(height: 32),

              // ── Detail rows ──
              _DetailRow(
                icon: Icons.calendar_today_rounded,
                label: t('date'),
                value: observation.obsDate != null
                    ? '${DateFormat.yMMMd().format(observation.obsDate!)}  '
                        '· ${humanRelativeTime(observation.obsDate!)}'
                    : t('unknown'),
              ),
              _DetailRow(
                icon: Icons.pest_control_rounded,
                label: t('behaviour'),
                value: observation.behaviour.isNotEmpty
                    ? tBehaviour(observation.behaviour)
                    : t('na'),
              ),
              _DetailRow(
                icon: Icons.child_care_rounded,
                label: t('maturity'),
                value: observation.maturity.isNotEmpty
                    ? tMaturity(observation.maturity)
                    : t('na'),
              ),
              _DetailRow(
                icon: Icons.egg_rounded,
                label: t('breeding'),
                value: observation.breeding.isNotEmpty
                    ? tBreeding(observation.breeding)
                    : t('na'),
              ),
              _DetailRow(
                icon: Icons.public_rounded,
                label: t('country'),
                value: observation.country.isNotEmpty
                    ? tCountry(observation.country)
                    : t('na'),
              ),
              if (observation.location != null)
                _DetailRow(
                  icon: Icons.location_on_rounded,
                  label: t('coordinates'),
                  value:
                      '${observation.location!.latitude.toStringAsFixed(4)}, '
                      '${observation.location!.longitude.toStringAsFixed(4)}',
                ),

              SizedBox(height: 24),

              // ── Close button ──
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
}

/// A single row inside the observation detail sheet.
class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: Color(0xFF388E3C)),
          SizedBox(width: 12),
          SizedBox(
            width: 90,
            child: Text(
              label,
              style: FlutterFlowTheme.of(context).bodyMedium?.copyWith(
                    fontFamily: 'Sora',
                    color: Colors.grey[600],
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: FlutterFlowTheme.of(context).bodyMedium?.copyWith(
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

class _ApplyButton extends StatefulWidget {
  final VoidCallback onTap;
  final String label;

  const _ApplyButton({required this.onTap, required this.label});

  @override
  State<_ApplyButton> createState() => _ApplyButtonState();
}

class _ApplyButtonState extends State<_ApplyButton> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final activeColor = Colors.greenAccent.shade700; // Brighter green

    return GestureDetector(
      onTapDown: (_) => setState(() => _isPressed = true),
      onTapUp: (_) {
        setState(() => _isPressed = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _isPressed = false),
      child: AnimatedScale(
        scale: _isPressed ? 0.95 : 1.0,
        duration: const Duration(milliseconds: 100),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: _isPressed ? activeColor.withOpacity(0.8) : activeColor,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: activeColor.withOpacity(0.4),
                blurRadius: 8,
                offset: const Offset(0, 4),
              )
            ],
          ),
          child: Center(
            child: Text(
              widget.label,
              style: const TextStyle(
                fontFamily: 'Sora',
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
