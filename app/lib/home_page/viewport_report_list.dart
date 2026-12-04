import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '/backend/schema/locust_observations_record.dart';
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import '/app_localizations.dart';
import '/localization_helpers.dart';
import '/app_state.dart';

/// Risk level buckets derived from an observation's behaviour/maturity.
/// Exposed at the top level so other widgets (e.g. the home page filter
/// chips) can apply the same heuristic without duplicating logic.
enum ReportRiskLevel { low, medium, high }

ReportRiskLevel reportRiskLevel(LocustObservationsRecord record) {
  final b = record.behaviour.toLowerCase();
  final m = record.maturity.toLowerCase();

  final bool high =
      (b.contains('group') || b.contains('band') || b.contains('swarm')) ||
          m.contains('adult');
  final bool low = b.contains('scattered') || b.contains('solitary');

  if (high) {
    return ReportRiskLevel.high;
  }
  if (low) {
    return ReportRiskLevel.low;
  }
  return ReportRiskLevel.medium;
}

Color reportRiskColor(ReportRiskLevel level) {
  switch (level) {
    case ReportRiskLevel.high:
      return Colors.red;
    case ReportRiskLevel.medium:
      return Colors.orange;
    case ReportRiskLevel.low:
      return Colors.green;
  }
}

String reportRiskLabel(ReportRiskLevel level) {
  switch (level) {
    case ReportRiskLevel.high:
      return t('risk_high');
    case ReportRiskLevel.medium:
      return t('risk_medium');
    case ReportRiskLevel.low:
      return t('risk_low');
  }
}

class ViewportReportList extends StatefulWidget {
  final List<LocustObservationsRecord> records;
  final ScrollController scrollController;
  final Function(LocustObservationsRecord) onCardTap;

  /// When set, the list will scroll to and highlight the card whose Firestore
  /// reference matches this value.
  final DocumentReference? selectedRecordRef;

  const ViewportReportList({
    Key? key,
    required this.records,
    required this.scrollController,
    required this.onCardTap,
    this.selectedRecordRef,
  }) : super(key: key);

  @override
  State<ViewportReportList> createState() => _ViewportReportListState();
}

class _ViewportReportListState extends State<ViewportReportList> {
  /// One GlobalKey per record (keyed by Firestore doc ID) so we can call
  /// Scrollable.ensureVisible on the selected item.
  final Map<String, GlobalKey> _itemKeys = {};

  List<LocustObservationsRecord> _sortedRecords = [];

  @override
  void didUpdateWidget(ViewportReportList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newRef = widget.selectedRecordRef;
    final oldRef = oldWidget.selectedRecordRef;
    if (newRef != null && newRef != oldRef) {
      // Delay scrolling slightly to allow the list layout to settle
      // (especially if the sheet is animating up).
      Future.delayed(const Duration(milliseconds: 150), () {
        if (mounted) {
          _scrollToSelected();
        }
      });
    }
  }

  Future<void> _scrollToSelected() async {
    final ref = widget.selectedRecordRef;
    if (ref == null) return;
    
    // Check if the item is already rendered
    var key = _itemKeys[ref.id];
    var ctx = key?.currentContext;
    
    // If not rendered (because it's far down the lazy list), estimate offset and jump near it first
    if (ctx == null) {
      final index = _sortedRecords.indexWhere((r) => r.reference.id == ref.id);
      if (index != -1) {
        // Average item height is ~110px + 12px separator
        final estimatedOffset = index * 122.0;
        
        // Jump close to the item to force the ListView to build it
        widget.scrollController.jumpTo(
          estimatedOffset.clamp(0.0, widget.scrollController.position.maxScrollExtent),
        );
        
        // Wait a frame for it to build
        await Future.delayed(const Duration(milliseconds: 30));
        
        // Try getting context again
        key = _itemKeys[ref.id];
        ctx = key?.currentContext;
      }
    }
    
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
        // Place the item roughly 20% from the top of the visible area
        alignment: 0.2,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.records.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Text(
            t('no_sightings_nearby'),
            style: FlutterFlowTheme.of(context).bodyMedium.override(
                  fontFamily: 'Sora',
                  color: Colors.grey[600],
                ),
          ),
        ),
      );
    }

    _sortedRecords = List<LocustObservationsRecord>.from(widget.records)
      ..sort((a, b) {
        if (a.obsDate == null && b.obsDate == null) return 0;
        if (a.obsDate == null) return 1;
        if (b.obsDate == null) return -1;
        return b.obsDate!.compareTo(a.obsDate!);
      });

    // Prune keys for records no longer in the list.
    final currentIds = _sortedRecords.map((r) => r.reference.id).toSet();
    _itemKeys.removeWhere((id, _) => !currentIds.contains(id));

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            // Interleave separators: even indices are items, odd are spacers.
            if (index.isOdd) {
              return const SizedBox(height: 12);
            }
            final itemIndex = index ~/ 2;
            final record = _sortedRecords[itemIndex];
            final docId = record.reference.id;
            final level = reportRiskLevel(record);
            final riskColor = reportRiskColor(level);
            final riskLevelLabel = reportRiskLabel(level);
            final dateStr = record.obsDate != null
                ? DateFormat.yMMMd(FFAppState().languageCode).format(record.obsDate!)
                : t('unknown_date');

            final isSelected = widget.selectedRecordRef?.id == docId;

            // Lazily create a stable GlobalKey for each record.
            _itemKeys.putIfAbsent(docId, () => GlobalKey());

            return _ReportCard(
              key: _itemKeys[docId],
              record: record,
              riskLevel: riskLevelLabel,
              riskColor: riskColor,
              dateStr: dateStr,
              isSelected: isSelected,
              onTap: () => widget.onCardTap(record),
            );
          },
          childCount: _sortedRecords.length * 2 - 1,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    Key? key,
    required this.record,
    required this.riskLevel,
    required this.riskColor,
    required this.dateStr,
    required this.isSelected,
    required this.onTap,
  }) : super(key: key);

  final LocustObservationsRecord record;
  final String riskLevel;
  final Color riskColor;
  final String dateStr;
  final bool isSelected;
  final VoidCallback onTap;

  /// Consistent green used for the selected-card chrome so the selection
  /// stands out regardless of the underlying risk level.
  static const Color _selectedGreen = Color(0xFF43A047);

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      // Slightly enlarge the selected card via margin reduction (gives a
      // "pop-out" effect without changing the list's scroll extent).
      margin: isSelected
          ? const EdgeInsets.symmetric(horizontal: 0)
          : const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: isSelected ? _selectedGreen.withOpacity(0.06) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: isSelected
                ? _selectedGreen.withOpacity(0.22)
                : Colors.black.withOpacity(0.05),
            blurRadius: isSelected ? 16 : 8,
            spreadRadius: isSelected ? 1 : 0,
            offset: const Offset(0, 4),
          ),
        ],
        border: Border.all(
          color: isSelected ? _selectedGreen : Colors.grey.shade200,
          width: isSelected ? 2.0 : 1.0,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: EdgeInsets.all(isSelected ? 18.0 : 16.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Risk indicator dot — stays the risk color for context;
              // slightly larger when selected.
              AnimatedContainer(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
                width: isSelected ? 14 : 12,
                height: isSelected ? 14 : 12,
                margin: const EdgeInsets.only(top: 6, right: 12),
                decoration: BoxDecoration(
                  color: riskColor,
                  shape: BoxShape.circle,
                  boxShadow: isSelected
                      ? [
                          BoxShadow(
                            color: riskColor.withOpacity(0.5),
                            blurRadius: 6,
                            spreadRadius: 1,
                          )
                        ]
                      : null,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            record.country.isNotEmpty
                                ? tCountry(record.country)
                                : t('unknown_location'),
                            style: TextStyle(
                              fontFamily: 'Sora',
                              fontWeight: FontWeight.w600,
                              fontSize: isSelected ? 17 : 16,
                              color: Colors.black87,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          dateStr,
                          style: TextStyle(
                            fontFamily: 'Sora',
                            fontSize: 12,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${record.behaviour.isNotEmpty ? tBehaviour(record.behaviour) : t('no_behaviour_specified')} • ${record.maturity.isNotEmpty ? tMaturity(record.maturity) : t('no_maturity_specified')}',
                      style: TextStyle(
                        fontFamily: 'Sora',
                        fontSize: 13,
                        color: Colors.grey.shade700,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (isSelected) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: _selectedGreen.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          t('risk_label').replaceAll('{level}', riskLevel),
                          style: TextStyle(
                            fontFamily: 'Sora',
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _selectedGreen,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
