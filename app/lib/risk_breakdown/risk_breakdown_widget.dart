import 'dart:async';
import 'dart:math';
import 'dart:ui';

import '/backend/backend.dart';
import '/flutter_flow/flutter_flow_animations.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/flutter_flow/flutter_flow_widgets.dart';
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import '/custom_code/actions/index.dart' as actions;
import '/custom_code/widgets/index.dart' as custom_widgets;
import '/components/card15_dashboard_widget.dart';
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '/app_localizations.dart';
import '/perf/perf_tracer.dart';
import '/ui/ui_kit.dart';
import '/backend/observation_repository.dart';
import 'risk_breakdown_model.dart';
export 'risk_breakdown_model.dart';

class RiskBreakdownWidget extends StatefulWidget {
  const RiskBreakdownWidget({super.key});

  static String routeName = 'RiskBreakdown';
  static String routePath = '/riskBreakdown';

  @override
  State<RiskBreakdownWidget> createState() => _RiskBreakdownWidgetState();
}

class _RiskBreakdownWidgetState extends State<RiskBreakdownWidget>
    with TickerProviderStateMixin {
  late RiskBreakdownModel _model;

  final scaffoldKey = GlobalKey<ScaffoldState>();
  LatLng? currentUserLocationValue;

  final animationsMap = <String, AnimationInfo>{};

  /// Cached stream; avoids rebuilding the Firestore query on every frame.
  Stream<List<LocustObservationsRecord>>? _reportsStream;
  List<LocustObservationsRecord>? _latestReports;
  PerfTracer? _firstDataTrace;
  bool _firstDataLogged = false;
  int _retryToken = 0;

  @override
  void initState() {
    super.initState();
    _model = createModel(context, () => RiskBreakdownModel());

    _firstDataTrace = PerfTracer.start('reports_first_data');
    _rebuildStream();

    SchedulerBinding.instance.addPostFrameCallback((_) {
      unawaited(_initPageAsync());
    });

    animationsMap.addAll({
      'textOnPageLoadAnimation': AnimationInfo(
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
    _reportsStream = ObservationRepository()
        .getRecentObservationsStream()
        .map((records) => records.take(500).toList());
  }

  Future<void> _initPageAsync() async {
    try {
      await actions.setDarkStatusBar();
    } catch (_) {}

    // Skip GPS request if the home page already populated a real location.
    final existing = FFAppState().userLocation;
    final hasExisting = existing != null &&
        (existing.latitude != 0.0 || existing.longitude != 0.0);

    if (hasExisting) {
      currentUserLocationValue = existing;
    } else {
      try {
        final loc = await getCurrentUserLocation(
          defaultLocation: LatLng(0.0, 0.0),
        );
        currentUserLocationValue = loc;
        final bool hasRealFix =
            loc.latitude != 0.0 || loc.longitude != 0.0;
        if (hasRealFix) {
          FFAppState().userLocation = loc;
        }
        if (mounted) safeSetState(() {});
      } catch (e) {
        debugPrint('[reports] getCurrentUserLocation failed: $e');
      }
    }

    // findNearestObservation is already called by the home page and cached
    // via TTL; read from the app state cache if available.
    final cached = FFAppState().nearestObservationText;
    if (cached.isNotEmpty) {
      _model.nearestObservationText = cached;
    } else {
      try {
        _model.nearestObservationText = await actions.findNearestObservation(
          context,
          FFAppState().userLocation,
        );
      } catch (e) {
        debugPrint('[reports] findNearestObservation failed: $e');
      }
    }
  }

  @override
  void dispose() {
    _model.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Only rebuild when language changes — not on every FFAppState mutation.
    context.select<FFAppState, String>((s) => s.languageCode);

    return StreamBuilder<List<LocustObservationsRecord>>(
      key: ValueKey('reports-stream-$_retryToken'),
      stream: _reportsStream,
      builder: (context, snapshot) {
        if (snapshot.hasError && _latestReports == null) {
          debugPrint('[reports] stream error: ${snapshot.error}');
          return FriendlyErrorState(
            onRetry: () {
              safeSetState(() {
                _rebuildStream();
                _retryToken++;
              });
            },
          );
        }
        if (!snapshot.hasData && _latestReports == null) {
          return const ReportsPageSkeleton();
        }
        final List<LocustObservationsRecord>
            reportsLocustObservationsRecordList =
            snapshot.data ?? _latestReports ?? const [];
        if (snapshot.hasData) {
          _latestReports = snapshot.data;
          if (!_firstDataLogged) {
            _firstDataLogged = true;
            _firstDataTrace?.setMetric(
              'observations',
              reportsLocustObservationsRecordList.length,
            );
            _firstDataTrace?.stop();
            _firstDataTrace = null;
          }
        }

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
                  alignment: AlignmentDirectional(0.0, 0.0),
                  child: Align(
                    alignment: AlignmentDirectional(0.0, 0.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.max,
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        Align(
                          alignment: AlignmentDirectional(0.0, -1.0),
                          child: Padding(
                            padding: EdgeInsetsDirectional.fromSTEB(
                                30.0, 0.0, 30.0, 20.0),
                            child: Text(
                              t('reports'),
                              style: FlutterFlowTheme.of(context)
                                  .headlineLarge
                                  .override(
                                    fontFamily: 'Sora',
                                    color: Color(0xFF212121),
                                    fontSize: 25.0,
                                    letterSpacing: 0.0,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ).animateOnPageLoad(
                                animationsMap['textOnPageLoadAnimation']!),
                          ),
                        ),
                        Align(
                          alignment: AlignmentDirectional(0.0, 1.0),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20.0),
                            child: wrapWithModel(
                              model: _model.card15DashboardModel,
                              updateCallback: () => safeSetState(() {}),
                              child: Card15DashboardWidget(
                                observations: reportsLocustObservationsRecordList,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
