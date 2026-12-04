import 'risk_app_page_widget.dart' show RiskAppPageWidget;
import 'package:flutter/material.dart';
import '/flutter_flow/flutter_flow_util.dart';

class RiskAppPageModel extends FlutterFlowModel<RiskAppPageWidget> {
  /// Index of the currently selected segment tab (0=Environmental, 1=Sightings, 2=Seasonal).
  int selectedTabIndex = 0;

  /// When non-null, the radar chart axis at this index is highlighted and the
  /// matching explanation tile is auto-expanded.
  int? highlightedFactorIndex;

  @override
  void initState(BuildContext context) {}

  @override
  void dispose() {}
}
