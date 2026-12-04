import '/app_state.dart';
import '/app_localizations.dart';
import '/custom_code/actions/index.dart' as actions;
import '/components/outbox_sheet.dart';
import '/components/my_fields_section.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/flutter_flow/flutter_flow_widgets.dart';
import 'dart:ui';
import '/index.dart';
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'settings_model.dart';
export 'settings_model.dart';

/// Preset distances (km) for swarm notifications. 0 = off.
const List<double> kNotificationDistanceOptions = [0, 50, 100, 250, 500];

/// Available UI languages. Keep this list extensible so that
/// additional languages can be added later without changing
/// the settings layout.
class AppLanguageOption {
  final String code;
  final String label;

  const AppLanguageOption(this.code, this.label);
}

const List<AppLanguageOption> kAppLanguageOptions = [
  AppLanguageOption('en', 'English'),
  AppLanguageOption('sw', 'Kiswahili'),
  AppLanguageOption('ar', 'العربية'),
  AppLanguageOption('fr', 'Français'),
];

String languageLabelForCode(String code) {
  final match =
      kAppLanguageOptions.firstWhere((l) => l.code == code, orElse: () => kAppLanguageOptions.first);
  return match.label;
}

String notificationDistanceLabel(double km) {
  if (km <= 0) return t('off');
  return '${km.round()} km';
}

class SettingsWidget extends StatefulWidget {
  const SettingsWidget({super.key});

  static String routeName = 'Settings';
  static String routePath = '/settings';

  @override
  State<SettingsWidget> createState() => _SettingsWidgetState();
}

class _SettingsWidgetState extends State<SettingsWidget> {
  late SettingsModel _model;

  final scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    _model = createModel(context, () => SettingsModel());

    WidgetsBinding.instance.addPostFrameCallback((_) => safeSetState(() {}));
  }

  @override
  void dispose() {
    _model.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Only rebuild when language or notification distance changes.
    context.select<FFAppState, String>((s) => s.languageCode);
    context.select<FFAppState, double>((s) => s.notificationDistanceKm);

    return Scaffold(
      key: scaffoldKey,
      backgroundColor: Color(0xFFFFFDEA),
      body: Align(
        alignment: AlignmentDirectional(0.0, 0.0),
        child: Container(
          constraints: BoxConstraints(
            maxWidth: 400.0,
          ),
          decoration: BoxDecoration(),
          child: Align(
            alignment: AlignmentDirectional(0.0, 0.0),
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(0.0, 100.0, 0.0, 0.0),
              child: SingleChildScrollView(
                child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding:
                        EdgeInsetsDirectional.fromSTEB(16.0, 0.0, 0.0, 0.0),
                    child: Text(
                      t('settings_page'),
                      style:
                          FlutterFlowTheme.of(context).headlineSmall.override(
                                fontFamily: 'Sora',
                                color: Colors.black,
                                fontSize: 20.0,
                                letterSpacing: 0.0,
                              ),
                    ),
                  ),
                  ListView(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    scrollDirection: Axis.vertical,
                    children: [
                      const Padding(
                        padding:
                            EdgeInsetsDirectional.fromSTEB(0.0, 32.0, 0.0, 0.0),
                        child: MyFieldsSection(),
                      ),
                      const OutboxSettingsTile(),
                      Padding(
                        padding:
                            EdgeInsetsDirectional.fromSTEB(0.0, 8.0, 0.0, 1.0),
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(),
                          child: Padding(
                            padding: EdgeInsets.all(16.0),
                            child: InkWell(
                              splashColor: Colors.transparent,
                              focusColor: Colors.transparent,
                              hoverColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                              onTap: () async {
                                context.pushNamed(SupportPageWidget.routeName);
                              },
                              child: Row(
                                mainAxisSize: MainAxisSize.max,
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    t('contact_support'),
                                    style: FlutterFlowTheme.of(context)
                                        .titleLarge
                                        .override(
                                          fontFamily: 'Sora',
                                          color: Colors.black,
                                          fontSize: 16.5,
                                          letterSpacing: 0.0,
                                        ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: FlutterFlowTheme.of(context)
                                        .secondaryText,
                                    size: 24.0,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding:
                            EdgeInsetsDirectional.fromSTEB(0.0, 0.0, 0.0, 1.0),
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(),
                          child: Padding(
                            padding: EdgeInsets.all(16.0),
                            child: InkWell(
                              splashColor: Colors.transparent,
                              focusColor: Colors.transparent,
                              hoverColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                              onTap: () async {
                                final appState = FFAppState();
                                final currentCode = appState.languageCode;
                                if (!context.mounted) return;
                                final chosenCode =
                                    await showModalBottomSheet<String>(
                                  context: context,
                                  backgroundColor: Colors.transparent,
                                  isScrollControlled: true,
                                  builder: (ctx) => Container(
                                    decoration: BoxDecoration(
                                      color: FlutterFlowTheme.of(ctx)
                                          .secondaryBackground,
                                      borderRadius: BorderRadius.vertical(
                                        top: Radius.circular(16),
                                      ),
                                    ),
                                    child: SafeArea(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Padding(
                                            padding: EdgeInsets.all(16),
                                            child: Text(
                                              t('language'),
                                              style: FlutterFlowTheme.of(ctx)
                                                  .titleMedium
                                                  .override(
                                                    fontFamily: 'Sora',
                                                    letterSpacing: 0,
                                                  ),
                                            ),
                                          ),
                                          ConstrainedBox(
                                            constraints: BoxConstraints(
                                              maxHeight:
                                                  MediaQuery.sizeOf(ctx).height *
                                                      0.5,
                                            ),
                                            child: SingleChildScrollView(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  ...kAppLanguageOptions
                                                      .map((option) {
                                                    final isSelected =
                                                        option.code ==
                                                            currentCode;
                                                    return ListTile(
                                                      title: Text(
                                                        option.label,
                                                      ),
                                                      trailing: isSelected
                                                          ? Icon(
                                                              Icons.check,
                                                              color: Color(
                                                                  0xFF388E3C),
                                                            )
                                                          : null,
                                                      onTap: () =>
                                                          Navigator.of(ctx)
                                                              .pop(
                                                                  option.code),
                                                    );
                                                  }).toList(),
                                                  SizedBox(height: 16),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                                if (chosenCode != null &&
                                    chosenCode.isNotEmpty &&
                                    context.mounted) {
                                  appState.update(() {
                                    appState.languageCode = chosenCode;
                                  });
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        t('language_set_to').replaceAll('{lang}', languageLabelForCode(chosenCode)),
                                      ),
                                    ),
                                  );
                                }
                              },
                              child: Row(
                                mainAxisSize: MainAxisSize.max,
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            t('language'),
                                            style: FlutterFlowTheme.of(context)
                                                .titleLarge
                                                .override(
                                                  fontFamily: 'Sora',
                                                  color: Colors.black,
                                                  fontSize: 16.5,
                                                  letterSpacing: 0.0,
                                                ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        SizedBox(width: 6.0),
                                        Icon(
                                          Icons.language,
                                          color: Colors.black,
                                          size: 20.0,
                                        ),
                                      ],
                                    ),
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        languageLabelForCode(
                                            FFAppState().languageCode),
                                        style: FlutterFlowTheme.of(context)
                                            .bodyMedium
                                            .override(
                                              fontFamily: 'Sora',
                                              color:
                                                  FlutterFlowTheme.of(context)
                                                      .secondaryText,
                                              fontSize: 13.0,
                                              letterSpacing: 0.0,
                                            ),
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.end,
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: FlutterFlowTheme.of(context)
                                            .secondaryText,
                                        size: 24.0,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding:
                            EdgeInsetsDirectional.fromSTEB(0.0, 0.0, 0.0, 1.0),
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(),
                          child: Padding(
                            padding: EdgeInsets.all(16.0),
                            child: InkWell(
                              splashColor: Colors.transparent,
                              focusColor: Colors.transparent,
                              hoverColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                              onTap: () async {
                                final appState = FFAppState();
                                final current = appState.notificationDistanceKm;
                                if (!context.mounted) return;
                                final chosen = await showModalBottomSheet<double>(
                                  context: context,
                                  backgroundColor: Colors.transparent,
                                  isScrollControlled: true,
                                  builder: (ctx) => Container(
                                    decoration: BoxDecoration(
                                      color: FlutterFlowTheme.of(ctx).secondaryBackground,
                                      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                                    ),
                                    child: SafeArea(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Padding(
                                            padding: EdgeInsets.all(16),
                                            child: Text(
                                              t('notify_swarm_within'),
                                              style: FlutterFlowTheme.of(ctx).titleMedium.override(
                                                    fontFamily: 'Sora',
                                                    letterSpacing: 0,
                                                  ),
                                            ),
                                          ),
                                          ConstrainedBox(
                                            constraints: BoxConstraints(
                                              maxHeight: MediaQuery.sizeOf(ctx).height * 0.5,
                                            ),
                                            child: SingleChildScrollView(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  ...kNotificationDistanceOptions.map((km) {
                                                    final isSelected = (current == km) ||
                                                        (current > 0 && km > 0 && current == km);
                                                    return ListTile(
                                                      title: Text(notificationDistanceLabel(km)),
                                                      trailing: isSelected
                                                          ? Icon(Icons.check, color: Color(0xFF388E3C))
                                                          : null,
                                                      onTap: () => Navigator.of(ctx).pop(km),
                                                    );
                                                  }),
                                                  SizedBox(height: 16),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                                if (chosen != null && context.mounted) {
                                  var loc = appState.userLocation;
                                  var hasLocation = loc != null &&
                                      !(loc.latitude == 0.0 && loc.longitude == 0.0);

                                  // If cached location is stale/missing, try
                                  // fetching a fresh one before giving up.
                                  if (chosen > 0 && !hasLocation) {
                                    final freshLoc =
                                        await queryCurrentUserLocation();
                                    if (freshLoc != null) {
                                      appState.userLocation = freshLoc;
                                      loc = freshLoc;
                                      hasLocation = true;
                                    }
                                  }

                                  if (chosen > 0 && !hasLocation) {
                                    if (!context.mounted) return;
                                    await showDialog(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: Text(t('location_required')),
                                        content: Text(
                                          t('enable_location_for_push'),
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.of(ctx).pop(),
                                            child: Text(t('ok')),
                                          ),
                                        ],
                                      ),
                                    );
                                    return;
                                  }
                                  appState.update(() {
                                    appState.notificationDistanceKm = chosen;
                                  });
                                  final msg = await actions.registerPushDeviceIfReadyWithResult();
                                  safeSetState(() {});
                                  if (context.mounted && msg != null) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(msg)),
                                    );
                                  }
                                }
                              },
                              child: Row(
                                mainAxisSize: MainAxisSize.max,
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Text(
                                      t('swarm_notifications'),
                                      style: FlutterFlowTheme.of(context).titleLarge.override(
                                            fontFamily: 'Sora',
                                            color: Colors.black,
                                            fontSize: 16.5,
                                            letterSpacing: 0.0,
                                          ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        notificationDistanceLabel(FFAppState().notificationDistanceKm),
                                        style: FlutterFlowTheme.of(context).bodyMedium.override(
                                              fontFamily: 'Sora',
                                              color: FlutterFlowTheme.of(context).secondaryText,
                                              fontSize: 13.0,
                                              letterSpacing: 0.0,
                                            ),
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.end,
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: FlutterFlowTheme.of(context).secondaryText,
                                        size: 24.0,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding:
                            EdgeInsetsDirectional.fromSTEB(0.0, 0.0, 0.0, 1.0),
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(),
                        ),
                      ),
                      Padding(
                        padding:
                            EdgeInsetsDirectional.fromSTEB(0.0, 0.0, 0.0, 1.0),
                        child: InkWell(
                          splashColor: Colors.transparent,
                          focusColor: Colors.transparent,
                          hoverColor: Colors.transparent,
                          highlightColor: Colors.transparent,
                          onTap: () async {
                            context.pushNamed(AboutUSWidget.routeName);
                          },
                          child: Container(
                            width: double.infinity,
                            decoration: BoxDecoration(),
                            child: Padding(
                              padding: EdgeInsets.all(16.0),
                              child: Row(
                                mainAxisSize: MainAxisSize.max,
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    t('about_us'),
                                    style: FlutterFlowTheme.of(context)
                                        .titleLarge
                                        .override(
                                          fontFamily: 'Sora',
                                          color: Colors.black,
                                          fontSize: 16.5,
                                          letterSpacing: 0.0,
                                        ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: FlutterFlowTheme.of(context)
                                        .secondaryText,
                                    size: 24.0,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding:
                            EdgeInsetsDirectional.fromSTEB(0.0, 0.0, 0.0, 1.0),
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(),
                          child: Padding(
                            padding: EdgeInsets.all(16.0),
                            child: InkWell(
                              splashColor: Colors.transparent,
                              focusColor: Colors.transparent,
                              hoverColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                              onTap: () async {
                                context.pushNamed(
                                    CommunityGuidelinesWidget.routeName);
                              },
                              child: Row(
                                mainAxisSize: MainAxisSize.max,
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    t('community_guidelines'),
                                    style: FlutterFlowTheme.of(context)
                                        .titleLarge
                                        .override(
                                          fontFamily: 'Sora',
                                          color: Colors.black,
                                          fontSize: 16.5,
                                          letterSpacing: 0.0,
                                        ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: FlutterFlowTheme.of(context)
                                        .secondaryText,
                                    size: 24.0,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 32.0),
                  Padding(
                    padding:
                        EdgeInsetsDirectional.fromSTEB(16.0, 0.0, 0.0, 0.0),
                    child: Text(
                      t('app_versions'),
                      style: FlutterFlowTheme.of(context).titleLarge.override(
                            fontFamily: 'Sora',
                            color: Colors.black,
                            fontSize: 16.5,
                            letterSpacing: 0.0,
                          ),
                    ),
                  ),
                  Padding(
                    padding:
                        EdgeInsetsDirectional.fromSTEB(16.0, 4.0, 0.0, 0.0),
                    child: Text(
                      'v1.4.4',
                      style: FlutterFlowTheme.of(context).labelMedium.override(
                            fontFamily: 'Sora',
                            color: Colors.black,
                            fontSize: 13.0,
                            letterSpacing: 0.0,
                          ),
                    ),
                  ),
                ].addToEnd(SizedBox(height: 64.0)),
              ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
