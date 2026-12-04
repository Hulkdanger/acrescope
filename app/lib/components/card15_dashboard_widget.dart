import '/backend/backend.dart';
import '/flutter_flow/flutter_flow_animations.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/flutter_flow/flutter_flow_widgets.dart';
import '/flutter_flow/risk_isolate.dart';
import 'dart:async';
import 'dart:math';
import 'dart:ui';
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import '/index.dart';
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:percent_indicator/percent_indicator.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '/app_localizations.dart';
import '/perf/perf_tracer.dart';
import 'card15_dashboard_model.dart';
export 'card15_dashboard_model.dart';

class Card15DashboardWidget extends StatefulWidget {
  const Card15DashboardWidget({
    super.key,
    required this.observations,
  });

  /// Observations passed from the parent (home page) — avoids a second
  /// Firestore query.  Risk is computed once from this list.
  final List<LocustObservationsRecord> observations;

  @override
  State<Card15DashboardWidget> createState() => _Card15DashboardWidgetState();
}

class _Card15DashboardWidgetState extends State<Card15DashboardWidget>
    with TickerProviderStateMixin {
  late Card15DashboardModel _model;

  final animationsMap = <String, AnimationInfo>{};

  double? _cachedRisk;
  String _cachedRiskPercent = '0%';
  int _lastListLength = -1;
  double? _lastUserLat;
  double? _lastUserLon;
  bool _mlFetched = false;

  /// Apply the risk-preset multiplier to the raw ML score.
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

  /// Try to fetch the ML risk tile from Firestore for the user's location.
  /// Returns true if a tile was found and applied; false otherwise.
  Future<bool> _fetchMlRisk(LatLng userLocation) async {
    try {
      final userLat = userLocation.latitude;
      final userLon = userLocation.longitude;

      final tileLat = (userLat / 0.25).round() * 0.25;
      final tileLng = (userLon / 0.25).round() * 0.25;
      final docId =
          '${tileLat.toStringAsFixed(2)}_${tileLng.toStringAsFixed(2)}';

      final col = FirebaseFirestore.instance.collection('riskTiles');

      // Try exact tile first
      final exactSnap = await col.doc(docId).get();
      Map<String, dynamic>? tileData;

      if (exactSnap.exists) {
        tileData = exactSnap.data();
      } else {
        // Bounded query fallback: search nearby tiles
        final qs = await col
            .where('lat', isGreaterThanOrEqualTo: userLat - 0.5)
            .where('lat', isLessThanOrEqualTo: userLat + 0.5)
            .get();

        if (qs.docs.isNotEmpty) {
          double bestDist = double.infinity;
          for (final d in qs.docs) {
            final data = d.data();
            final lat = (data['lat'] as num?)?.toDouble() ?? 0.0;
            final lng = (data['lng'] as num?)?.toDouble() ?? 0.0;
            final dist = pow(lat - userLat, 2) + pow(lng - userLon, 2);
            if (dist < bestDist) {
              bestDist = dist.toDouble();
              tileData = data;
            }
          }
        }
      }

      if (tileData == null) return false;

      final riskScore =
          (tileData!['risk_score'] as num?)?.toDouble() ?? 0.0;
      final features =
          tileData!['features'] as Map<String, dynamic>? ?? {};
      final gridDate = tileData!['grid_date'] as String? ?? '';

      final state = FFAppState();
      state.mlRiskScore = riskScore;
      state.mlPrecip = (features['precip'] as num?)?.toDouble() ?? 0.0;
      state.mlSoilMoisture =
          (features['soil_moisture'] as num?)?.toDouble() ?? 0.0;
      state.mlNdvi = (features['ndvi'] as num?)?.toDouble() ?? 0.0;
      state.mlLst = (features['lst'] as num?)?.toDouble() ?? 0.0;
      state.mlWindU = (features['wind_u'] as num?)?.toDouble() ?? 0.0;
      state.mlWindV = (features['wind_v'] as num?)?.toDouble() ?? 0.0;
      state.mlMonthOfYear =
          (features['month_of_year'] as num?)?.toDouble() ?? 0.0;
      state.mlGridDate = gridDate;

      return true;
    } catch (e) {
      print('[Dashboard] ML risk fetch error: $e');
      return false;
    }
  }

  Future<void> _recomputeRisk(
    List<LocustObservationsRecord> list,
    LatLng? userLocation,
  ) async {
    // 1. Try ML risk from Firestore riskTiles
    bool hasMl = false;
    if (userLocation != null) {
      hasMl = await _fetchMlRisk(userLocation);
    }

    // 2. Always run heuristic isolate calculation
    double heuristicScore = 0.0;
    try {
      final observations = list.map((r) => <String, dynamic>{
            'lat': r.location?.latitude,
            'lon': r.location?.longitude,
            'obsDateMillis': r.obsDate?.millisecondsSinceEpoch,
            'maturity': r.maturity,
            'behaviour': r.behaviour,
            'breeding': r.breeding,
          }).toList();
      final input = <String, dynamic>{
        'observations': observations,
        'userLat': userLocation?.latitude,
        'userLon': userLocation?.longitude,
      };
      final result = await compute(calculateLocustRiskFromSerialized, input);
      if (!mounted) return;

      heuristicScore = (result['risk'] as double?) ?? 0.0;
      FFAppState().MaturityScore = result['maturityScore'] ?? 0.0;
      FFAppState().BehaviourScore = result['behaviourScore'] ?? 0.0;
      FFAppState().BreedingScore = result['breedingScore'] ?? 0.0;
      FFAppState().DistanceScore = result['distanceScore'] ?? 0.0;
    } catch (_) {
      if (!mounted) return;
    }

    // 3. Blend: 60% ML + 40% heuristic (with fallback logic)
    final double mlScore = hasMl
        ? _applyPresetMultiplier(FFAppState().mlRiskScore)
        : 0.0;

    final double blended;
    if (hasMl && heuristicScore > 0) {
      blended = (0.6 * mlScore + 0.4 * heuristicScore).clamp(0.0, 1.0);
    } else if (hasMl) {
      blended = mlScore;
    } else {
      blended = heuristicScore;
    }

    FFAppState().blendedRiskScore = blended;

    final percent = blended <= 0
        ? '0%'
        : '${(blended * 100).toStringAsFixed(blended >= 0.01 ? 0 : 1)}%';

    setState(() {
      _cachedRisk = blended;
      _cachedRiskPercent = percent;
      _mlFetched = hasMl;
    });
  }

  Color _riskColor(double? risk) {
    if (risk == null) return Color(0xFF388E3C);
    if (risk <= 0.3) return Color(0xFF388E3C);
    if (risk < 0.6) return Color(0xFFF57C00);
    return Color(0xFFD32F2F);
  }

  @override
  void setState(VoidCallback callback) {
    super.setState(callback);
    _model.onUpdate();
  }

  @override
  void initState() {
    super.initState();
    _model = createModel(context, () => Card15DashboardModel());

    animationsMap.addAll({
      'containerOnPageLoadAnimation': AnimationInfo(
        trigger: AnimationTrigger.onPageLoad,
        effectsBuilder: () => [
          FadeEffect(
            curve: Curves.easeInOut,
            delay: 0.0.ms,
            duration: 600.0.ms,
            begin: 0.0,
            end: 1.0,
          ),
          MoveEffect(
            curve: Curves.easeInOut,
            delay: 0.0.ms,
            duration: 600.0.ms,
            begin: Offset(0.0, 50.0),
            end: Offset(0.0, 0.0),
          ),
        ],
      ),
      'columnOnPageLoadAnimation': AnimationInfo(
        trigger: AnimationTrigger.onPageLoad,
        effectsBuilder: () => [
          FadeEffect(
            curve: Curves.easeInOut,
            delay: 0.0.ms,
            duration: 600.0.ms,
            begin: 0.0,
            end: 1.0,
          ),
          MoveEffect(
            curve: Curves.easeInOut,
            delay: 0.0.ms,
            duration: 600.0.ms,
            begin: Offset(40.0, 0.0),
            end: Offset(0.0, 0.0),
          ),
        ],
      ),
      'progressBarOnPageLoadAnimation': AnimationInfo(
        trigger: AnimationTrigger.onPageLoad,
        effectsBuilder: () => [
          FadeEffect(
            curve: Curves.easeInOut,
            delay: 0.0.ms,
            duration: 600.0.ms,
            begin: 0.0,
            end: 1.0,
          ),
          MoveEffect(
            curve: Curves.easeInOut,
            delay: 0.0.ms,
            duration: 600.0.ms,
            begin: Offset(-50.0, 0.0),
            end: Offset(0.0, 0.0),
          ),
          ScaleEffect(
            curve: Curves.easeInOut,
            delay: 0.0.ms,
            duration: 600.0.ms,
            begin: Offset(0.7, 0.7),
            end: Offset(1.0, 1.0),
          ),
        ],
      ),
    });
    setupAnimations(
      animationsMap.values.where((anim) =>
          anim.trigger == AnimationTrigger.onActionTrigger ||
          !anim.applyInitialState),
      this,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) => safeSetState(() {}));

    // Initial risk computation: kick off after first frame so it never
    // blocks first paint of the home page.
    _appStateRef = FFAppState();
    _appStateRef.addListener(_onAppStateChanged);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _maybeRecomputeRisk();
    });
  }

  /// Reference to the singleton app state we're listening to. Captured so
  /// we can detach the listener cleanly in [dispose].
  late final FFAppState _appStateRef;

  void _onAppStateChanged() {
    // Only react to inputs we actually care about — userLocation changes
    // can require a re-blend; the dozens of other FFAppState setters cannot.
    if (!mounted) return;
    _maybeRecomputeRisk();
  }

  /// Trigger [_recomputeRisk] iff the inputs (observation list length, user
  /// location) actually changed since the last run. Replaces the previous
  /// in-`build()` check that fired async work during widget build.
  void _maybeRecomputeRisk() {
    final list = widget.observations;
    final userLocation = FFAppState().userLocation;
    if (list.length == _lastListLength &&
        userLocation?.latitude == _lastUserLat &&
        userLocation?.longitude == _lastUserLon) {
      return;
    }
    _lastListLength = list.length;
    _lastUserLat = userLocation?.latitude;
    _lastUserLon = userLocation?.longitude;
    unawaited(_recomputeRisk(list, userLocation));
  }

  @override
  void didUpdateWidget(covariant Card15DashboardWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.observations, oldWidget.observations) ||
        widget.observations.length != oldWidget.observations.length) {
      _maybeRecomputeRisk();
    }
  }

  @override
  void dispose() {
    _appStateRef.removeListener(_onAppStateChanged);
    _model.maybeDispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Selector instead of watch — only rebuild when the small set of
    // FFAppState fields this card actually displays changes.
    final risk = context.select<FFAppState, double>((s) => s.blendedRiskScore);
    final mlScore = context.select<FFAppState, double>((s) => s.mlRiskScore);
    final preset = context.select<FFAppState, String>((s) => s.riskPreset);

    // The cached values are the source of truth (computed off-build).
    final double displayRisk =
        _cachedRisk ?? (risk > 0 ? risk : (mlScore > 0 ? mlScore : 0.0));
    final String displayPercent = _cachedRiskPercent != '0%'
        ? _cachedRiskPercent
        : displayRisk <= 0
            ? '0%'
            : '${(displayRisk * 100).toStringAsFixed(displayRisk >= 0.01 ? 0 : 1)}%';
    final riskColor = _riskColor(_cachedRisk ?? displayRisk);
    // Suppress unused warning — read so [Selector] subscribes to the field.
    // ignore: unused_local_variable
    final _presetDep = preset;

    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(16.0, 0.0, 16.0, 0.0),
      child: GestureDetector(
        onTap: () {
          final tapTrace = PerfTracer.start('tap_risk_breakdown');
          context.pushNamed(RiskAppPageWidget.routeName);
          SchedulerBinding.instance.addPostFrameCallback((_) => tapTrace?.stop());
        },
        child: Container(
          width: double.infinity,
          height: 150.0,
          decoration: BoxDecoration(
            color: Color(0xFFFFFDEA),
            boxShadow: [
              BoxShadow(
                blurRadius: 4.0,
                color: Color(0x33000000),
                offset: Offset(
                  0.0,
                  2.0,
                ),
              )
            ],
            borderRadius: BorderRadius.circular(12.0),
          ),
          alignment: AlignmentDirectional(0.0, 0.0),
          child: Padding(
            padding: EdgeInsets.all(16.0),
            child: Row(
              mainAxisSize: MainAxisSize.max,
              children: [
                Expanded(
                  child: Padding(
                    padding:
                        EdgeInsetsDirectional.fromSTEB(20.0, 0.0, 0.0, 0.0),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Align(
                            alignment: AlignmentDirectional(-0.8, 0.0),
                            child: Text(
                              t('your_risk'),
                              style: FlutterFlowTheme.of(context)
                                  .headlineSmall
                                  .override(
                                    fontFamily: 'Sora',
                                    color: riskColor,
                                    fontSize: 21.0,
                                    letterSpacing: 0.0,
                                    fontWeight: FontWeight.w500,
                                  ),
                            ),
                          ),
                          Align(
                            alignment: AlignmentDirectional(-0.8, 0.0),
                            child: Padding(
                              padding: EdgeInsetsDirectional.fromSTEB(0.0, 2.0, 0.0, 0.0),
                              child: Text(
                                t('breakdown'),
                                style: FlutterFlowTheme.of(context)
                                    .headlineSmall
                                    .override(
                                      fontFamily: 'Sora',
                                      color: riskColor,
                                      fontSize: 21.0,
                                      letterSpacing: 0.0,
                                      fontWeight: FontWeight.w500,
                                    ),
                              ),
                            ),
                          ),
                        ],
                      ).animateOnPageLoad(
                          animationsMap['columnOnPageLoadAnimation']!),
                    ),
                  ),
                ),
                CircularPercentIndicator(
                  percent: displayRisk.clamp(0.0, 1.0),
                  radius: 45.0,
                  lineWidth: 8.0,
                  animation: true,
                  animateFromLastPercent: true,
                  progressColor: Color(0xFF151414),
                  backgroundColor: Color(0xFFF0E9E9),
                  center: Text(
                    displayPercent,
                    style:
                        FlutterFlowTheme.of(context).headlineMedium.override(
                              fontFamily: 'Sora',
                              color: riskColor,
                              fontSize: 22.0,
                              letterSpacing: 0.0,
                              fontWeight: FontWeight.w500,
                            ),
                  ),
                  startAngle: 1.0,
                ).animateOnPageLoad(
                    animationsMap['progressBarOnPageLoadAnimation']!),
              ],
            ),
          ),
        ).animateOnPageLoad(animationsMap['containerOnPageLoadAnimation']!),
      ),
    );
  }
}
