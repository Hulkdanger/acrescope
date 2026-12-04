import '/backend/backend.dart';
import '/flutter_flow/flutter_flow_animations.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/flutter_flow/flutter_flow_widgets.dart';
import 'dart:math';
import 'dart:ui';
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import '/custom_code/actions/index.dart' as actions;
import '/custom_code/widgets/index.dart' as custom_widgets;
import 'risk_breakdown_widget.dart' show RiskBreakdownWidget;
import '/components/card15_dashboard_model.dart';
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

class RiskBreakdownModel extends FlutterFlowModel<RiskBreakdownWidget> {
  ///  State fields for stateful widgets in this page.

  // Stores action output result for [Custom Action - findNearestObservation] action in Reports widget.
  String? nearestObservationText;

  late Card15DashboardModel card15DashboardModel;

  @override
  void initState(BuildContext context) {
    card15DashboardModel = createModel(context, () => Card15DashboardModel());
  }

  @override
  void dispose() {
    card15DashboardModel.dispose();
  }
}
