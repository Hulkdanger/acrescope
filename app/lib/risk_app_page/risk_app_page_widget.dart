import '/flutter_flow/flutter_flow_util.dart';
import '/main.dart' show NavBarController;
import 'dart:ui';
import 'dart:math' as math;
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:provider/provider.dart';
import '/app_localizations.dart';
import '/app_state.dart';
import '/components/my_fields_section.dart' show showAddFieldSheet;
import '/index.dart';
import '/models/saved_field.dart';
import '/services/connectivity_service.dart';
import '/services/risk_briefing_service.dart';
import 'package:timeago/timeago.dart' as timeago;
import 'risk_app_page_model.dart';
import 'risk_helpers.dart';
export 'risk_app_page_model.dart';

class RiskAppPageWidget extends StatefulWidget {
  const RiskAppPageWidget({super.key});
  static String routeName = 'RiskAppPage';
  static String routePath = '/riskAppPage';
  @override
  State<RiskAppPageWidget> createState() => _RiskAppPageWidgetState();
}

class _RiskAppPageWidgetState extends State<RiskAppPageWidget>
    with SingleTickerProviderStateMixin {
  late RiskAppPageModel _model;
  final scaffoldKey = GlobalKey<ScaffoldState>();
  late AnimationController _gaugeAnim;

  @override
  void initState() {
    super.initState();
    _model = createModel(context, () => RiskAppPageModel());
    _gaugeAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..forward();
    ConnectivityService().addOnRestored(_onConnectivityRestored);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      safeSetState(() {});
      _refreshBriefings();
    });
  }

  @override
  void dispose() {
    ConnectivityService().removeOnRestored(_onConnectivityRestored);
    _gaugeAnim.dispose();
    _model.dispose();
    super.dispose();
  }

  void _onConnectivityRestored() {
    if (!mounted) return;
    _refreshBriefings();
  }

  /// Best-effort: refresh cached briefings for the saved fields when online so
  /// the chips and the offline snapshots stay current.
  Future<void> _refreshBriefings() async {
    if (!ConnectivityService().isOnline.value) return;
    await RiskBriefingService().refreshAllSavedFields();
    if (mounted) safeSetState(() {});
  }

  // ── Share ──
  void _shareRisk(double blended, double ml) {
    final pct = (blended * 100).toStringAsFixed(0);
    final mlPct = (ml * 100).toStringAsFixed(0);
    final text = '${t('risk_share_title')}\n'
        '${t('combined_risk_label').replaceAll('{pct}', pct)}\n'
        '${t('ml_risk_label').replaceAll('{pct}', mlPct)}\n'
        '${t('blend_weight_label')}';
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied to clipboard',
            style: const TextStyle(fontFamily: 'Sora')),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ── Info sheet ──
  void _showInfoSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFFFFFDEA),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.black26,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              Text(t('risk_how_calculated'),
                  style: const TextStyle(
                      fontFamily: 'Sora',
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: Colors.black87)),
              const SizedBox(height: 12),
              Text(t('risk_calculation_explanation'),
                  style: const TextStyle(
                      fontFamily: 'Sora',
                      fontSize: 14,
                      color: Colors.black54,
                      height: 1.5)),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.withOpacity(0.2)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.warning_amber_rounded,
                        color: Colors.red.shade700, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        t('risk_disclaimer'),
                        style: TextStyle(
                          fontFamily: 'Sora',
                          fontSize: 13,
                          color: Colors.red.shade800,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════
  //  Gauge
  // ══════════════════════════════════════════════════════════════════
  Widget _buildGauge(double risk) {
    final color = riskColor(risk);
    return AnimatedBuilder(
      animation: _gaugeAnim,
      builder: (context, _) {
        final animated = risk * _gaugeAnim.value;
        return Column(
          children: [
            SizedBox(
              height: 150,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Glow
                  Container(
                    width: 140,
                    height: 140,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: color.withOpacity(0.18 * _gaugeAnim.value),
                          blurRadius: 30,
                          spreadRadius: 8,
                        ),
                      ],
                    ),
                  ),
                  PieChart(
                    PieChartData(
                      startDegreeOffset: 180,
                      centerSpaceRadius: 55,
                      sectionsSpace: 0,
                      sections: [
                        PieChartSectionData(
                          value: animated * 100,
                          color: color,
                          radius: 18,
                          showTitle: false,
                        ),
                        PieChartSectionData(
                          value: math.max(0.001, 100 - animated * 100),
                          color: Colors.grey.withOpacity(0.15),
                          radius: 18,
                          showTitle: false,
                        ),
                        PieChartSectionData(
                          value: 100,
                          color: Colors.transparent,
                          radius: 18,
                          showTitle: false,
                        ),
                      ],
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${(risk * 100).toStringAsFixed(0)}%',
                        style: TextStyle(
                          fontFamily: 'Sora',
                          color: color,
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        t('combined_risk_label').replaceAll('{pct}', '').trim(),
                        style: const TextStyle(
                          fontFamily: 'Sora',
                          color: Colors.black45,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            // Risk level chip
            GestureDetector(
              onTap: () {
                final label = riskLevelLabel(risk);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                      content: Text(label),
                      duration: const Duration(seconds: 1)),
                );
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                decoration: BoxDecoration(
                  color: color.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: color.withOpacity(0.3)),
                ),
                child: Text(
                  riskLevelLabel(risk),
                  style: TextStyle(
                    fontFamily: 'Sora',
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              t('blend_weight_label'),
              style: const TextStyle(
                  fontFamily: 'Sora', color: Colors.black38, fontSize: 11),
            ),
          ],
        );
      },
    );
  }

  // ══════════════════════════════════════════════════════════════════
  //  Radar chart (generic)
  // ══════════════════════════════════════════════════════════════════
  Widget _buildRadar(List<double> values, List<String> labels, Color fill,
      {int? highlighted, ValueChanged<int>? onTap}) {
    Widget buildLabel(int index,
        {Alignment overflowAlignment = Alignment.center}) {
      final val = index < values.length ? values[index] : 0.0;
      final label = index < labels.length ? labels[index] : '';
      final isSelected = highlighted == index;
      final textStyle = TextStyle(
        color: isSelected ? fill : Colors.black87,
        fontSize: 11,
        fontFamily: 'Sora',
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
      );

      final words = label.split(' ').where((w) => w.isNotEmpty).toList();

      return GestureDetector(
        onTap: () => onTap?.call(index),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: overflowAlignment,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (final w in words)
                Text(
                  w,
                  textAlign: TextAlign.center,
                  softWrap: false,
                  style: textStyle,
                ),
              Text(
                '${(val * 100).toStringAsFixed(0)}%',
                textAlign: TextAlign.center,
                style: textStyle,
              ),
            ],
          ),
        ),
      );
    }

    Widget buildSideLabel(int index, Alignment alignment) {
      return Expanded(
        flex: 2,
        child: Align(
          alignment: alignment,
          child: buildLabel(
            index,
            overflowAlignment: alignment,
          ),
        ),
      );
    }

    Widget _buildFlChart() {
      return RadarChart(
        RadarChartData(
          radarShape: RadarShape.polygon,
          tickCount: 4,
          ticksTextStyle: const TextStyle(color: Colors.transparent),
          tickBorderData: const BorderSide(color: Colors.black12),
          gridBorderData: const BorderSide(color: Colors.black12, width: 1.5),
          radarTouchData: RadarTouchData(
            enabled: true,
            touchCallback: (event, response) {
              if (event is FlTapUpEvent && response != null && response.touchedSpot != null) {
                final idx = response.touchedSpot!.touchedDataSetIndex;
                onTap?.call(idx);
              }
            },
          ),
          dataSets: [
            RadarDataSet(
              fillColor: fill.withOpacity(0.18),
              borderColor: fill,
              borderWidth: 2.5,
              entryRadius: 5,
              dataEntries: values.map((v) => RadarEntry(value: v)).toList(),
            ),
          ],
          getTitle: (index, angle) => const RadarChartTitle(text: ''),
          titlePositionPercentageOffset: 0.0,
        ),
        duration: const Duration(milliseconds: 600),
        curve: Curves.easeOutCubic,
      );
    }

    Widget content;
    if (values.length == 4) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          buildLabel(0),
          const SizedBox(height: 1),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              buildSideLabel(3, Alignment.centerRight),
              const SizedBox(width: 1),
              Flexible(
                flex: 4,
                child: AspectRatio(
                  aspectRatio: 1,
                  child: _buildFlChart(),
                ),
              ),
              const SizedBox(width: 1),
              buildSideLabel(1, Alignment.centerLeft),
            ],
          ),
          const SizedBox(height: 1),
          buildLabel(2),
        ],
      );
    } else {
      content = Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 55.0, vertical: 35.0),
            child: AspectRatio(
              aspectRatio: 1,
              child: _buildFlChart(),
            ),
          ),
          Positioned(top: 0, child: buildLabel(0)),
          Positioned(bottom: 0, child: buildLabel(3)),
          Positioned(top: 25, right: 0, child: SizedBox(width: 70, child: buildLabel(1, overflowAlignment: Alignment.centerLeft))),
          Positioned(bottom: 25, right: 0, child: SizedBox(width: 70, child: buildLabel(2, overflowAlignment: Alignment.centerLeft))),
          Positioned(bottom: 25, left: 0, child: SizedBox(width: 70, child: buildLabel(4, overflowAlignment: Alignment.centerRight))),
          Positioned(top: 25, left: 0, child: SizedBox(width: 70, child: buildLabel(5, overflowAlignment: Alignment.centerRight))),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: content,
    );
  }

  // ══════════════════════════════════════════════════════════════════
  //  Explanation tile with score bar
  // ══════════════════════════════════════════════════════════════════
  Widget _buildTile(
      String title, String explanation, double value, Color accent,
      {bool initiallyExpanded = false}) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.black.withOpacity(0.06)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: accent, width: 3.5)),
          ),
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              initiallyExpanded: initiallyExpanded,
              tilePadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              title: Row(
                children: [
                  Expanded(
                    child: Text(title,
                        style: const TextStyle(
                            fontFamily: 'Sora',
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                            color: Colors.black87)),
                  ),
                  Text('${(value * 100).toStringAsFixed(0)}%',
                      style: TextStyle(
                          fontFamily: 'Sora',
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: accent)),
                ],
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: _scoreBar(value, accent),
              ),
              iconColor: accent,
              collapsedIconColor: Colors.black38,
              children: [
                Text(explanation,
                    style: const TextStyle(
                        fontFamily: 'Sora',
                        color: Colors.black54,
                        fontSize: 13,
                        height: 1.45)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _scoreBar(double value, Color accent) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 6,
        child: LinearProgressIndicator(
          value: value.clamp(0.0, 1.0),
          backgroundColor: Colors.black.withOpacity(0.06),
          valueColor: AlwaysStoppedAnimation(accent),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════
  //  Tab content builders
  // ══════════════════════════════════════════════════════════════════
  Widget _envTab(List<double> vals, bool hasMl) {
    final labels = envLabels();
    final colors = [
      const Color(0xFF388E3C),
      const Color(0xFF2E7D32),
      const Color(0xFF1B5E20),
      const Color(0xFF4CAF50),
      const Color(0xFF81C784),
      const Color(0xFFA5D6A7),
    ];
    return Column(
      children: [
        _buildRadar(vals, labels, const Color(0xFF388E3C),
            highlighted: _model.highlightedFactorIndex,
            onTap: (i) => safeSetState(() {
                  _model.highlightedFactorIndex =
                      _model.highlightedFactorIndex == i ? null : i;
                })),
        const SizedBox(height: 12),
        for (int i = 0; i < vals.length; i++)
          _buildTile(
            labels[i],
            getEnvExplanation(i, vals[i]),
            vals[i],
            colors[i],
            initiallyExpanded: _model.highlightedFactorIndex == i,
          ),
      ],
    );
  }

  Widget _sightingsTab(List<double> vals) {
    final labels = sightingLabels();
    final colors = [
      const Color(0xFFD32F2F),
      const Color(0xFFC62828),
      const Color(0xFFB71C1C),
      const Color(0xFFE53935),
    ];
    return Column(
      children: [
        _buildRadar(vals, labels, const Color(0xFFD32F2F),
            highlighted: _model.highlightedFactorIndex,
            onTap: (i) => safeSetState(() {
                  _model.highlightedFactorIndex =
                      _model.highlightedFactorIndex == i ? null : i;
                })),
        const SizedBox(height: 12),
        for (int i = 0; i < vals.length; i++)
          _buildTile(
            labels[i],
            getSightingExplanation(i, vals[i]),
            vals[i],
            colors[i],
            initiallyExpanded: _model.highlightedFactorIndex == i,
          ),
      ],
    );
  }

  Widget _seasonalTab(double timeOfYear) {
    return Column(
      children: [
        const SizedBox(height: 16),
        // Season visual
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.deepPurple.withOpacity(0.06),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.deepPurple.withOpacity(0.12)),
          ),
          child: Column(
            children: [
              Icon(
                timeOfYear > 0.35
                    ? Icons.wb_sunny_rounded
                    : Icons.ac_unit_rounded,
                size: 48,
                color: Colors.deepPurple.withOpacity(0.6),
              ),
              const SizedBox(height: 12),
              Text(
                '${(timeOfYear * 100).toStringAsFixed(0)}%',
                style: TextStyle(
                  fontFamily: 'Sora',
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  color: Colors.deepPurple.shade700,
                ),
              ),
              const SizedBox(height: 4),
              Text(t('time_of_year'),
                  style: TextStyle(
                      fontFamily: 'Sora',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Colors.deepPurple.shade400)),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildTile(
          t('risk_tab_seasonal'),
          timeOfYear > 0.3
              ? t('seasonal_exp_high')
              : t('seasonal_exp_low'),
          timeOfYear,
          Colors.deepPurple,
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════
  //  Segmented tab bar
  // ══════════════════════════════════════════════════════════════════
  Widget _segmentedTabs() {
    final tabs = [
      (t('risk_tab_environmental'), Icons.eco_rounded),
      (t('risk_tab_sightings'), Icons.location_on_rounded),
      (t('risk_tab_seasonal'), Icons.calendar_month_rounded),
    ];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.05),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: List.generate(tabs.length, (i) {
          final selected = _model.selectedTabIndex == i;
          return Expanded(
            child: GestureDetector(
              onTap: () => safeSetState(() {
                _model.selectedTabIndex = i;
                _model.highlightedFactorIndex = null;
              }),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeInOut,
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: selected ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(11),
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.08),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          )
                        ]
                      : [],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(tabs[i].$2,
                        size: 16,
                        color: selected
                            ? const Color(0xFF388E3C)
                            : Colors.black45),
                    const SizedBox(height: 3),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        tabs[i].$1,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: 'Sora',
                          fontSize: 11,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? const Color(0xFF388E3C)
                              : Colors.black45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════
  //  BUILD
  // ══════════════════════════════════════════════════════════════════
  // ══════════════════════════════════════════════════════════════════
  //  Field selector + freshness
  // ══════════════════════════════════════════════════════════════════
  Widget _buildFieldSelector() {
    final fields = FFAppState().savedFields;
    final activeId = FFAppState().activeFieldId;
    final isCurrent = activeId.isEmpty || !fields.any((f) => f.id == activeId);

    void select(String id) {
      FFAppState().update(() {
        FFAppState().activeFieldId = id;
      });
      safeSetState(() {});
      if (id.isNotEmpty && ConnectivityService().isOnline.value) {
        final f = fields.firstWhere((e) => e.id == id);
        // ignore: unawaited_futures
        RiskBriefingService()
            .refreshForLocation(key: f.id, lat: f.lat, lng: f.lng)
            .then((_) {
          if (mounted) safeSetState(() {});
        });
      }
    }

    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        children: [
          _selectorChip(
            label: t('current_location'),
            icon: Icons.my_location_rounded,
            selected: isCurrent,
            onTap: () => select(''),
          ),
          for (final f in fields)
            _selectorChip(
              label: f.name,
              icon: Icons.place_rounded,
              selected: !isCurrent && f.id == activeId,
              onTap: () => select(f.id),
            ),
          _selectorChip(
            label: t('add_field'),
            icon: Icons.add_rounded,
            selected: false,
            dashed: true,
            onTap: () => showAddFieldSheet(context),
          ),
        ],
      ),
    );
  }

  Widget _selectorChip({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
    bool dashed = false,
  }) {
    final accent = const Color(0xFF388E3C);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? accent : Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: dashed
                    ? accent.withOpacity(0.5)
                    : (selected ? accent : Colors.black12),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon,
                    size: 15,
                    color: selected ? Colors.white : Colors.black54),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'Sora',
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : Colors.black87,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFreshnessBanner(int? computedAtMillis) {
    return ValueListenableBuilder<bool>(
      valueListenable: ConnectivityService().isOnline,
      builder: (context, online, _) {
        final hasData = computedAtMillis != null && computedAtMillis > 0;
        final updatedAt = hasData
            ? DateTime.fromMillisecondsSinceEpoch(computedAtMillis)
            : null;
        final stale = updatedAt == null ||
            DateTime.now().difference(updatedAt) >
                const Duration(hours: 6);

        // "Live" only when we're online AND the snapshot is fresh.
        final live = online && hasData && !stale;
        final Color color = live
            ? const Color(0xFF388E3C)
            : (online ? const Color(0xFF1565C0) : const Color(0xFFB26A00));

        String label;
        if (live) {
          label = t('freshness_live');
        } else if (!hasData) {
          label = online ? t('freshness_updating') : t('freshness_no_data');
        } else {
          label = t('freshness_cached')
              .replaceAll('{ago}', timeago.format(updatedAt!));
        }

        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: Container(
            key: ValueKey('$live$label'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: color.withOpacity(0.10),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                live
                    ? const _LiveDot(color: Color(0xFF388E3C))
                    : Icon(
                        online
                            ? Icons.cloud_sync_rounded
                            : Icons.cloud_off_rounded,
                        size: 14,
                        color: color),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'Sora',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMissingBriefingNotice() {
    return Container(
      padding: const EdgeInsets.all(20),
      margin: const EdgeInsets.symmetric(vertical: 24),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.03),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Icon(Icons.cloud_download_outlined,
              size: 40, color: Colors.black.withOpacity(0.3)),
          const SizedBox(height: 12),
          Text(
            t('field_briefing_missing'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'Sora',
              fontSize: 13.5,
              color: Colors.black54,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  /// Resolves which set of values the Risk tab should display: the live GPS
  /// reading (current location) or a saved field's cached briefing. Pulling
  /// everything through one resolver is what lets the whole tab render offline.
  ({
    bool isCurrent,
    double blended,
    double ml,
    bool hasMl,
    List<double> envValues,
    List<double> sightingValues,
    double timeOfYear,
    int? computedAtMillis,
    bool missing,
  }) _resolveDisplay() {
    final s = FFAppState();
    final fields = s.savedFields;
    final activeId = s.activeFieldId;
    final isCurrent = activeId.isEmpty || !fields.any((f) => f.id == activeId);

    double blended, ml, precipRaw, moistureRaw, ndviRaw, lstRaw, windU, windV,
        monthOfYear, maturity, behaviour, breeding, distance;
    bool hasMl;
    int? computedAt;
    bool missing = false;

    if (isCurrent) {
      blended = s.blendedRiskScore;
      ml = s.mlRiskScore;
      hasMl = s.mlGridDate.isNotEmpty;
      precipRaw = s.mlPrecip;
      moistureRaw = s.mlSoilMoisture;
      ndviRaw = s.mlNdvi;
      lstRaw = s.mlLst;
      windU = s.mlWindU;
      windV = s.mlWindV;
      monthOfYear = s.mlMonthOfYear;
      maturity = s.MaturityScore;
      behaviour = s.BehaviourScore;
      breeding = s.BreedingScore;
      distance = s.DistanceScore;
      computedAt =
          RiskBriefingService().cached(kCurrentLocationBriefingKey)?.computedAtMillis;
    } else {
      final b = RiskBriefingService().cached(activeId);
      if (b == null) {
        missing = true;
        blended = ml = precipRaw = moistureRaw = ndviRaw = lstRaw =
            windU = windV = monthOfYear = maturity = behaviour =
                breeding = distance = 0.0;
        hasMl = false;
        computedAt = null;
      } else {
        blended = b.score;
        ml = b.mlScore;
        hasMl = b.gridDate.isNotEmpty;
        precipRaw = b.precip;
        moistureRaw = b.soilMoisture;
        ndviRaw = b.ndvi;
        lstRaw = b.lst;
        windU = b.windU;
        windV = b.windV;
        monthOfYear = b.monthOfYear;
        maturity = b.maturityScore;
        behaviour = b.behaviourScore;
        breeding = b.breedingScore;
        distance = b.distanceScore;
        computedAt = b.computedAtMillis;
      }
    }

    final precip = (precipRaw / 200.0).clamp(0.0, 1.0);
    final moisture = (moistureRaw / 50.0).clamp(0.0, 1.0);
    final ndvi = ndviRaw.clamp(0.0, 1.0);
    final lst = (lstRaw / 60.0).clamp(0.0, 1.0);
    final windSpeed = math.sqrt(windU * windU + windV * windV);
    final windSpeedNorm = (windSpeed / 15.0).clamp(0.0, 1.0);
    final windDirNorm =
        (math.atan2(-windU, -windV) * 180 / math.pi + 180) / 360.0;

    return (
      isCurrent: isCurrent,
      blended: blended,
      ml: ml,
      hasMl: hasMl,
      envValues: [precip, moisture, ndvi, lst, windSpeedNorm, windDirNorm],
      sightingValues: [
        maturity,
        behaviour,
        breeding,
        valueOrDefault<double>(distance, 0.1),
      ],
      timeOfYear: monthOfYear > 0
          ? (monthOfYear / 12.0).clamp(0.0, 1.0)
          : seasonalRisk(),
      computedAtMillis: computedAt,
      missing: missing,
    );
  }

  @override
  Widget build(BuildContext context) {
    context.select<FFAppState, String>((s) => s.languageCode);
    context.select<FFAppState, double>((s) => s.blendedRiskScore);
    context.select<FFAppState, String>((s) => s.activeFieldId);
    context.select<FFAppState, List<SavedField>>((s) => s.savedFields);

    final display = _resolveDisplay();
    final blended = display.blended;
    final ml = display.ml;
    final hasMl = display.hasMl;
    final envValues = display.envValues;
    final sightingValues = display.sightingValues;
    final timeOfYear = display.timeOfYear;

    return GestureDetector(
      onTap: () {
        FocusScope.of(context).unfocus();
        FocusManager.instance.primaryFocus?.unfocus();
      },
      child: Scaffold(
        key: scaffoldKey,
        backgroundColor: const Color(0xFFFFFDEA),
        body: SafeArea(
          top: true,
          child: Column(
            children: [
              // ── Header ──
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Center(
                      child: Text(
                        t('your_risk'),
                        style: const TextStyle(
                          fontFamily: 'Sora',
                          color: Color(0xFF212121),
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: IconButton(
                        icon: const Icon(Icons.info_outline_rounded, size: 20),
                        color: Colors.black54,
                        tooltip: t('risk_how_calculated'),
                        onPressed: _showInfoSheet,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                height: 1,
                color: Colors.black.withOpacity(0.06),
              ),

              // ── Field selector (Current location + saved fields) ──
              _buildFieldSelector(),

              // ── Scrollable content ──
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    children: [
                      const SizedBox(height: 12),
                      _buildFreshnessBanner(display.computedAtMillis),
                      const SizedBox(height: 8),
                      if (display.missing)
                        _buildMissingBriefingNotice()
                      else
                        _buildGauge(blended),
                      const SizedBox(height: 20),

                      // ML info
                      if (ml > 0) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.blue.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                t('ml_risk_label').replaceAll(
                                    '{pct}', (ml * 100).toStringAsFixed(0)),
                                style: const TextStyle(
                                  fontFamily: 'Sora',
                                  color: Color(0xFF1565C0),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                      ],

                      // ── Segmented tabs ──
                      _segmentedTabs(),
                      const SizedBox(height: 16),

                      // ── Tab content with cross-fade ──
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 350),
                        switchInCurve: Curves.easeOut,
                        switchOutCurve: Curves.easeIn,
                        child: KeyedSubtree(
                          key: ValueKey(_model.selectedTabIndex),
                          child: _model.selectedTabIndex == 0
                              ? _envTab(envValues, hasMl)
                              : _model.selectedTabIndex == 1
                                  ? _sightingsTab(sightingValues)
                                  : _seasonalTab(timeOfYear),
                        ),
                      ),

                      const SizedBox(height: 24),

                      // ── Bottom action buttons ──
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ElevatedButton.icon(
                            onPressed: () {
                              // Switch to the Post tab (index 2)
                              final ctrl = NavBarController.maybeOf(context);
                              if (ctrl != null) {
                                ctrl.switchTo(2);
                              } else {
                                context.pushNamed(
                                    CommunitySightingsWidget.routeName);
                              }
                            },
                            icon: const Icon(Icons.add_circle_outline,
                                size: 18, color: Colors.white),
                            label: Text(
                              t('report_sighting_action'),
                              softWrap: false,
                              overflow: TextOverflow.visible,
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF388E3C),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                              padding: const EdgeInsets.symmetric(
                                  vertical: 14, horizontal: 16),
                              textStyle: const TextStyle(
                                  fontFamily: 'Sora',
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            t('risk_disclaimer_short'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontFamily: 'Sora',
                                color: Colors.black38,
                                fontSize: 11),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small pulsing dot used by the "Live" freshness indicator.
class _LiveDot extends StatefulWidget {
  const _LiveDot({required this.color});
  final Color color;

  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        return SizedBox(
          width: 12,
          height: 12,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 10 + 4 * _c.value,
                height: 10 + 4 * _c.value,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color.withOpacity(0.25 * (1 - _c.value)),
                ),
              ),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
