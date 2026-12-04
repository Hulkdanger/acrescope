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

import 'package:cloud_firestore/cloud_firestore.dart';
import '/backend/observation_repository.dart';
import 'dart:math' as math;
import 'package:url_launcher/url_launcher.dart';
import 'package:provider/provider.dart';
import '/app_state.dart';
import '/app_localizations.dart';
import '/localization_helpers.dart';
import 'package:flutter/foundation.dart';
import 'locust_observations_isolate.dart';

const double _clusterRadiusKm = 50.0;

class _ObservationGroup {
  final String country;
  final List<Map<String, dynamic>> observations;
  final double closestDistance;

  _ObservationGroup({
    required this.country,
    required this.observations,
    required this.closestDistance,
  });

  bool get isGroup => observations.length > 1;
  int get count => observations.length;
}

class LocustObservationsWidget extends StatefulWidget {
  const LocustObservationsWidget({
    Key? key,
    this.width,
    this.height,
    this.maxDistance,
    this.maxResults,
    this.preloadedRecords,
    this.countryNameFontSize = 18.0,
  }) : super(key: key);

  final double? width;
  final double? height;
  final double? maxDistance;
  final int? maxResults;

  /// When supplied, the widget skips its own Firestore fetch and uses these
  /// records directly. This avoids a redundant full-collection download.
  final List<LocustObservationsRecord>? preloadedRecords;

  final double countryNameFontSize;

  @override
  _LocustObservationsWidgetState createState() =>
      _LocustObservationsWidgetState();
}

class _LocustObservationsWidgetState extends State<LocustObservationsWidget> {
  List<Map<String, dynamic>> allObservations = [];
  List<Map<String, dynamic>> filteredObservations = [];
  List<_ObservationGroup> groupedObservations = [];
  List<_ObservationGroup> displayedGroups = [];
  bool isLoading = true;
  Set<int> expandedGroups = {};
  Set<String> expandedChildObs = {};

  double selectedDaysFilter = 180.0;
  Set<String> selectedRiskLevels = {'Low', 'Medium', 'High'};

  double _tempDaysFilter = 180.0;
  Set<String> _tempRiskLevels = {'Low', 'Medium', 'High'};

  final ScrollController _scrollController = ScrollController();
  static const int itemsPerPage = 50;
  int currentPage = 0;
  bool _isLoadingMore = false;

  static final _tileBorder = Border.all(color: Colors.black, width: 1);
  static final _tileRadius = BorderRadius.circular(8);
  static const _creamColor = Color(0xFFFFFDEA);

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    FFAppState().reportsTabActive.addListener(_onReportsVisibilityChanged);

    if (widget.preloadedRecords != null && widget.preloadedRecords!.isNotEmpty) {
      _populateFromRecords(widget.preloadedRecords!);
    } else {
      final cache = FFAppState().reportsPageCache;
      if (cache != null && cache.isNotEmpty) {
        if (mounted) {
          setState(() {
            allObservations = List<Map<String, dynamic>>.from(cache);
            applyFilters();
            isLoading = false;
          });
        }
      } else {
        fetchObservations();
      }
    }
  }

  void _populateFromRecords(List<LocustObservationsRecord> records) {
    final userLocation = FFAppState().userLocation;
    if (userLocation == null) {
      if (mounted) setState(() => isLoading = false);
      return;
    }

    final userLat = userLocation.latitude;
    final userLon = userLocation.longitude;
    final maxDist = widget.maxDistance;
    final List<Map<String, dynamic>> temp = [];

    for (final doc in records) {
      final loc = doc.location;
      if (loc == null) continue;

      final locustType = doc.snapshotData['RAMSES_Locust_Type'];
      if (locustType is String && locustType == 'NO LOCUST') continue;

      final distance = _calculateDistanceFast(
        userLat, userLon, loc.latitude, loc.longitude,
      );
      if (maxDist != null && distance > maxDist) continue;

      temp.add({
        'id': doc.reference.id,
        'Country': doc.country.isNotEmpty ? doc.country : 'Unknown',
        'obsDate': doc.obsDate != null ? Timestamp.fromDate(doc.obsDate!) : null,
        'obsDateMillis': doc.obsDate?.millisecondsSinceEpoch,
        'distance': distance,
        'Breeding': doc.breeding.isNotEmpty ? doc.breeding : 'Unknown',
        'Maturity': doc.maturity.isNotEmpty ? doc.maturity : 'Unknown',
        'Behaviour': doc.behaviour.isNotEmpty ? doc.behaviour : 'Unknown',
        'latitude': loc.latitude,
        'longitude': loc.longitude,
      });
    }

    temp.sort((a, b) => (a['distance'] as double).compareTo(b['distance'] as double));

    final limited = (widget.maxResults != null && temp.length > widget.maxResults!)
        ? temp.take(widget.maxResults!).toList()
        : temp;

    if (mounted) {
      setState(() {
        allObservations = limited;
      });
      applyFilters();
    }
  }

  void _onReportsVisibilityChanged() {
    if (!mounted) return;

    if (!FFAppState().reportsTabActive.value) {
      // Tab going hidden — persist top 200 and release all lists.
      if (allObservations.isNotEmpty) {
        FFAppState().reportsPageCache = allObservations.length > 200
            ? allObservations.sublist(0, 200)
            : List<Map<String, dynamic>>.from(allObservations);
      }
      setState(() {
        allObservations = [];
        filteredObservations = [];
        groupedObservations = [];
        displayedGroups = [];
        _resetPagination();
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
      });
    } else {
      // Tab becoming visible — restore from cache or re-fetch.
      final cache = FFAppState().reportsPageCache;
      if (cache != null && cache.isNotEmpty) {
        setState(() {
          allObservations = List<Map<String, dynamic>>.from(cache);
          applyFilters();
          isLoading = false;
        });
      } else if (allObservations.isEmpty) {
        fetchObservations();
      }
    }
  }

  @override
  void dispose() {
    FFAppState().reportsTabActive.removeListener(_onReportsVisibilityChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    if (allObservations.isNotEmpty) {
      final toCache = allObservations.length > 200
          ? allObservations.sublist(0, 200)
          : List<Map<String, dynamic>>.from(allObservations);
      FFAppState().reportsPageCache = toCache;
    }
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 200 &&
        !_isLoadingMore) {
      _loadMoreItems();
    }
  }

  void _loadMoreItems() {
    if (displayedGroups.length < groupedObservations.length &&
        !_isLoadingMore) {
      _isLoadingMore = true;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            currentPage++;
            int endIndex = (currentPage + 1) * itemsPerPage;
            if (endIndex > groupedObservations.length) {
              endIndex = groupedObservations.length;
            }
            displayedGroups = groupedObservations.sublist(0, endIndex);
            _isLoadingMore = false;
          });
        }
      });
    }
  }

  void _resetPagination() {
    currentPage = 0;
    int endIndex = itemsPerPage;
    if (endIndex > groupedObservations.length) {
      endIndex = groupedObservations.length;
    }
    displayedGroups = groupedObservations.sublist(0, endIndex);
  }

  /// Fetches observations via the centralized [ObservationRepository]
  /// instead of firing an independent Firestore query. The repository
  /// stream is already warm from the home page, so this is essentially
  /// a cache hit in most cases.
  Future<void> fetchObservations() async {
    try {
      final userLocation = FFAppState().userLocation;

      if (userLocation == null) {
        if (mounted) {
          setState(() {
            isLoading = false;
          });
        }
        return;
      }

      // Reuse the centralized stream — avoids a second full-collection download.
      final records = await ObservationRepository().awaitObservations();
      _populateFromRecords(records.take(500).toList());
    } catch (e) {
      print('Error fetching observations: $e');
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  Future<void> applyFilters() async {
    setState(() {
      isLoading = true;
    });

    final input = {
      'allObservations': allObservations,
      'selectedDaysFilter': selectedDaysFilter,
      'selectedRiskLevels': selectedRiskLevels.toList(),
      'userLat': FFAppState().userLocation?.latitude,
      'userLon': FFAppState().userLocation?.longitude,
      'nowMillis': DateTime.now().millisecondsSinceEpoch,
    };

    final result = await compute(processObservationsInIsolate, input);

    if (mounted) {
      setState(() {
        filteredObservations =
            List<Map<String, dynamic>>.from(result['filteredObservations']);
            
        final rawGroups = List<Map<String, dynamic>>.from(result['groupedObservations']);
        groupedObservations = rawGroups.map((g) => _ObservationGroup(
          country: g['country'] as String,
          observations: List<Map<String, dynamic>>.from(g['observations']),
          closestDistance: g['closestDistance'] as double,
        )).toList();
        
        expandedGroups.clear();
        expandedChildObs.clear();
        _resetPagination();
        isLoading = false;
      });
    }
  }

  List<_ObservationGroup> _clusterObservations(
      List<Map<String, dynamic>> observations) {
    if (observations.isEmpty) return [];

    final int n = observations.length;
    final assigned = List<bool>.filled(n, false);
    final groups = <_ObservationGroup>[];

    for (int i = 0; i < n; i++) {
      if (assigned[i]) continue;
      assigned[i] = true;

      final anchor = observations[i];
      final aLat = anchor['latitude'] as double;
      final aLon = anchor['longitude'] as double;

      final cluster = <Map<String, dynamic>>[anchor];

      for (int j = i + 1; j < n; j++) {
        if (assigned[j]) continue;
        final d = _calculateDistanceFast(
          aLat,
          aLon,
          observations[j]['latitude'] as double,
          observations[j]['longitude'] as double,
        );
        if (d <= _clusterRadiusKm) {
          cluster.add(observations[j]);
          assigned[j] = true;
        }
      }

      final countryCounts = <String, int>{};
      for (final obs in cluster) {
        final c = obs['Country'] as String? ?? 'Unknown';
        countryCounts[c] = (countryCounts[c] ?? 0) + 1;
      }
      final mainCountry =
          countryCounts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;

      cluster
          .sort((a, b) => (a['distance'] as double).compareTo(b['distance'] as double));

      groups.add(_ObservationGroup(
        country: mainCountry,
        observations: cluster,
        closestDistance: cluster.first['distance'] as double,
      ));
    }

    groups.sort((a, b) => a.closestDistance.compareTo(b.closestDistance));
    return groups;
  }

  String _highestRiskInGroup(_ObservationGroup group) {
    const riskOrder = {'High': 3, 'Medium': 2, 'Low': 1};
    String highest = 'Low';
    int highestVal = 0;
    for (final obs in group.observations) {
      final risk = _calculateRiskLevel(obs);
      final val = riskOrder[risk] ?? 0;
      if (val > highestVal) {
        highestVal = val;
        highest = risk;
      }
    }
    return highest;
  }

  double _calculateDistanceFast(
      double lat1, double lon1, double lat2, double lon2) {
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

  String _calculateRiskLevel(Map<String, dynamic> observation) {
    final userLocation = FFAppState().userLocation;
    if (userLocation == null) return 'Unknown';

    final obsDate = observation['obsDate'] as Timestamp?;
    final maturity = observation['Maturity'] as String?;
    final behaviour = observation['Behaviour'] as String?;
    final breeding = observation['Breeding'] as String?;
    final latitude = observation['latitude'] as double?;
    final longitude = observation['longitude'] as double?;

    if (obsDate == null || latitude == null || longitude == null) {
      return 'Unknown';
    }

    final distance = _calculateDistanceFast(
      userLocation.latitude,
      userLocation.longitude,
      latitude,
      longitude,
    );

    final daysSince =
        DateTime.now().difference(obsDate.toDate()).inDays.toDouble();

    if (daysSince > 120.0) {
      return 'Low';
    }

    const double timeHalfLife = 30.0;
    const double distanceHalfLife = 100.0;

    final distanceDecay = math.pow(2, -distance / distanceHalfLife).toDouble();
    final recencyDecay = math.pow(2, -daysSince / timeHalfLife).toDouble();

    final wm = _getMaturityWeight(maturity ?? 'N/A');
    final wb = _getBehaviourWeight(behaviour ?? 'N/A');
    final wbr = _getBreedingWeight(breeding ?? 'N/A');

    final severity = math.pow(wm * wb * wbr, 1.0 / 3.0).toDouble();
    final risk = 100.0 * distanceDecay * recencyDecay * severity;

    if (risk >= 60.0) {
      return 'High';
    } else if (risk >= 30.0) {
      return 'Medium';
    } else {
      return 'Low';
    }
  }

  double _getMaturityWeight(String maturity) {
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

  double _getBehaviourWeight(String behaviour) {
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

  double _getBreedingWeight(String breeding) {
    switch (breeding) {
      case 'Copulating':
        return 0.85;
      case 'Laying':
        return 1.00;
      default:
        return 0.70;
    }
  }

  String _getFilterSummary() {
    List<String> activeFilters = [];

    if (selectedDaysFilter < 120.0) {
      activeFilters.add('${selectedDaysFilter.round()}d');
    }

    if (selectedRiskLevels.length < 3) {
      if (selectedRiskLevels.length == 1) {
        activeFilters.add(selectedRiskLevels.first);
      } else if (selectedRiskLevels.length == 2) {
        activeFilters.add(selectedRiskLevels.join(' & '));
      }
    }

    return activeFilters.isEmpty ? t('all') : activeFilters.join(' • ');
  }

  List<Widget> _buildFilterSummaryChips() {
    const riskOrder = ['Low', 'Medium', 'High'];
    final riskColors = {
      'Low': Colors.green.shade700,
      'Medium': Colors.orange.shade700,
      'High': Colors.red.shade700,
    };
    final chipTextStyle = TextStyle(
      fontFamily: 'Sora',
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: Colors.black,
    );

    List<Widget> chips = [];

    if (selectedDaysFilter < 120.0) {
      chips.add(Text('${selectedDaysFilter.round()}d', style: chipTextStyle));
    }

    if (selectedRiskLevels.length < 3) {
      if (chips.isNotEmpty) {
        chips.add(Padding(
          padding: EdgeInsets.symmetric(horizontal: 6),
          child: Text('·', style: chipTextStyle),
        ));
      }
      bool first = true;
      for (final risk in riskOrder) {
        if (selectedRiskLevels.contains(risk)) {
          if (!first) chips.add(SizedBox(width: 4));
          chips.add(Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: riskColors[risk],
              borderRadius: BorderRadius.circular(3),
            ),
          ));
          first = false;
        }
      }
    }

    if (chips.isEmpty) {
      chips.add(Text(t('all'), style: chipTextStyle));
    }

    return chips;
  }

  void _showFilterModal() {
    _tempDaysFilter = selectedDaysFilter;
    _tempRiskLevels = Set.from(selectedRiskLevels);

    if (_tempDaysFilter < 10.0 || _tempDaysFilter > 120.0) {
      _tempDaysFilter = 120.0;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setModalState) {
            return Container(
              decoration: BoxDecoration(
                color: _creamColor,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(20),
                  topRight: Radius.circular(20),
                ),
                border: Border.all(color: Colors.black, width: 2),
              ),
              padding: EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        t('filter_observations'),
                        style: TextStyle(
                          fontFamily: 'Sora',
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Colors.black,
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: Icon(Icons.close, color: Colors.black),
                      ),
                    ],
                  ),
                  SizedBox(height: 24),
                  Text(
                    t('date_range'),
                    style: TextStyle(
                      fontFamily: 'Sora',
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: Colors.black,
                    ),
                  ),
                  SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: SliderTheme(
                          data: SliderThemeData(
                            activeTrackColor: Colors.black,
                            inactiveTrackColor: Colors.black.withOpacity(0.2),
                            thumbColor: Colors.black,
                            overlayColor: Colors.black.withOpacity(0.2),
                            valueIndicatorColor: Colors.black,
                            valueIndicatorTextStyle: TextStyle(
                              color: Color(0xFFFFFDEA),
                              fontFamily: 'Sora',
                            ),
                          ),
                          child: Slider(
                            value: _tempDaysFilter,
                            min: 10.0,
                            max: 120.0,
                            divisions: 11,
                            label: _tempDaysFilter >= 120.0
                                ? t('all')
                                : '${_tempDaysFilter.round()} ${t('days')}',
                            onChanged: (value) {
                              setModalState(() {
                                double snapped = (value / 10).round() * 10.0;
                                _tempDaysFilter = snapped.clamp(10.0, 120.0);
                              });
                            },
                          ),
                        ),
                      ),
                      SizedBox(width: 12),
                      Container(
                        padding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.black, width: 1),
                        ),
                        child: Text(
                          _tempDaysFilter >= 120.0
                              ? t('all')
                              : '${_tempDaysFilter.round()}d',
                          style: TextStyle(
                            fontFamily: 'Sora',
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Colors.black,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 24),
                  Text(
                    t('risk_levels'),
                    style: TextStyle(
                      fontFamily: 'Sora',
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: Colors.black,
                    ),
                  ),
                  SizedBox(height: 12),
                  _buildRiskCheckbox(
                    t('risk_low'),
                    Colors.green.shade700,
                    _tempRiskLevels.contains('Low'),
                    (value) {
                      setModalState(() {
                        if (value == true) {
                          _tempRiskLevels.add('Low');
                        } else {
                          _tempRiskLevels.remove('Low');
                        }
                      });
                    },
                  ),
                  SizedBox(height: 8),
                  _buildRiskCheckbox(
                    t('risk_medium'),
                    Colors.orange.shade700,
                    _tempRiskLevels.contains('Medium'),
                    (value) {
                      setModalState(() {
                        if (value == true) {
                          _tempRiskLevels.add('Medium');
                        } else {
                          _tempRiskLevels.remove('Medium');
                        }
                      });
                    },
                  ),
                  SizedBox(height: 8),
                  _buildRiskCheckbox(
                    t('risk_high'),
                    Colors.red.shade700,
                    _tempRiskLevels.contains('High'),
                    (value) {
                      setModalState(() {
                        if (value == true) {
                          _tempRiskLevels.add('High');
                        } else {
                          _tempRiskLevels.remove('High');
                        }
                      });
                    },
                  ),
                  SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            setModalState(() {
                              _tempDaysFilter = 120.0;
                              _tempRiskLevels = {'Low', 'Medium', 'High'};
                            });
                          },
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: Colors.black, width: 2),
                            padding: EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          child: Text(
                            t('reset'),
                            style: TextStyle(
                              fontFamily: 'Sora',
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: Colors.black,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          onPressed: () {
                            setState(() {
                              selectedDaysFilter = _tempDaysFilter;
                              selectedRiskLevels = Set.from(_tempRiskLevels);
                              applyFilters();
                            });
                            Navigator.pop(context);
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.black,
                            foregroundColor: _creamColor,
                            padding: EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          child: Text(
                            t('apply_filters'),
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
                  SizedBox(height: 8),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildRiskCheckbox(
      String label, Color color, bool value, Function(bool?) onChanged) {
    return GestureDetector(
      onTap: () => onChanged(!value),
      child: Container(
        padding: EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: value ? color.withOpacity(0.1) : Colors.transparent,
          border: Border.all(
            color: value ? color : Colors.black.withOpacity(0.3),
            width: value ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: value ? color : Colors.transparent,
                border: Border.all(color: color, width: 2),
                borderRadius: BorderRadius.circular(4),
              ),
              child: value
                  ? Icon(Icons.check, color: Colors.white, size: 16)
                  : null,
            ),
            SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(
                fontFamily: 'Sora',
                fontSize: 15,
                fontWeight: value ? FontWeight.w600 : FontWeight.normal,
                color: Colors.black,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String formatDate(Timestamp? timestamp) {
    if (timestamp == null) return t('unknown_date');
    final date = timestamp.toDate();
    return '${date.day}/${date.month}/${date.year}';
  }

  String formatDistance(double distance) {
    if (distance < 1) {
      return '${(distance * 1000).round()} m';
    } else {
      return '${distance.toStringAsFixed(1)} km';
    }
  }

  Future<void> openInMaps(
      double latitude, double longitude, String country) async {
    final url =
        Uri.parse('http://maps.apple.com/?ll=$latitude,$longitude&q=$country');

    try {
      if (await canLaunchUrl(url)) {
        await launchUrl(url);
      } else {
        final googleMapsUrl = Uri.parse(
            'https://www.google.com/maps/search/?api=1&query=$latitude,$longitude');
        if (await canLaunchUrl(googleMapsUrl)) {
          await launchUrl(googleMapsUrl);
        }
      }
    } catch (e) {
      print('Error opening maps: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Only rebuild when language or user location changes.
    context.select<FFAppState, String>((s) => s.languageCode);
    context.select<FFAppState, LatLng?>((s) => s.userLocation);

    if (selectedDaysFilter < 10.0 || selectedDaysFilter > 120.0) {
      selectedDaysFilter = 120.0;
    }

    if (isLoading) {
      return Container(
        width: widget.width,
        height: widget.height,
        child: Center(
          child: CircularProgressIndicator(
            color: Colors.black,
          ),
        ),
      );
    }

    final int totalObsShown =
        displayedGroups.fold<int>(0, (sum, g) => sum + g.count);
    final int totalObsFiltered = filteredObservations.length;

    return Container(
      width: widget.width,
      height: widget.height,
      child: Column(
        children: [
          Container(
            padding: EdgeInsets.all(12),
            child: GestureDetector(
              onTap: _showFilterModal,
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: _creamColor,
                  border: _tileBorder,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.filter_list, color: Colors.black, size: 20),
                        SizedBox(width: 12),
                        Text(
                          t('filter'),
                          style: TextStyle(
                            fontFamily: 'Sora',
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: Colors.black,
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: _buildFilterSummaryChips(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Container(
            height: 1,
            color: Colors.black.withOpacity(0.2),
            margin: EdgeInsets.only(bottom: 4),
          ),
          Expanded(
            child: displayedGroups.isEmpty
                ? Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        t('no_observations_match'),
                        style: TextStyle(
                          fontFamily: 'Sora',
                          color: Colors.black,
                          fontSize: 16,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: EdgeInsets.all(8),
                    itemCount: displayedGroups.length,
                    itemBuilder: (context, index) {
                      final group = displayedGroups[index];

                      if (group.isGroup) {
                        return _GroupTile(
                          group: group,
                          groupIndex: index,
                          isExpanded: expandedGroups.contains(index),
                          riskLevel: _highestRiskInGroup(group),
                          expandedChildKeys: expandedChildObs,
                          countryNameFontSize: widget.countryNameFontSize,
                          onTap: () {
                            setState(() {
                              if (expandedGroups.contains(index)) {
                                expandedGroups.remove(index);
                              } else {
                                expandedGroups.add(index);
                              }
                            });
                          },
                          onChildTap: (key) {
                            setState(() {
                              if (expandedChildObs.contains(key)) {
                                expandedChildObs.remove(key);
                              } else {
                                expandedChildObs.add(key);
                              }
                            });
                          },
                          onOpenMaps: openInMaps,
                          formatDate: formatDate,
                          formatDistance: formatDistance,
                          calculateRiskLevel: _calculateRiskLevel,
                        );
                      } else {
                        final obs = group.observations.first;
                        final riskLevel = _calculateRiskLevel(obs);
                        return _ObservationTile(
                          observation: obs,
                          index: index,
                          isExpanded: expandedGroups.contains(index),
                          riskLevel: riskLevel,
                          countryNameFontSize: widget.countryNameFontSize,
                          onTap: () {
                            setState(() {
                              if (expandedGroups.contains(index)) {
                                expandedGroups.remove(index);
                              } else {
                                expandedGroups.add(index);
                              }
                            });
                          },
                          onOpenMaps: openInMaps,
                          formatDate: formatDate,
                          formatDistance: formatDistance,
                        );
                      }
                    },
                  ),
          ),
          Container(
            padding: EdgeInsets.all(8),
            child: Text(
              t('showing_observations')
                  .replaceAll('{shown}', '$totalObsShown')
                  .replaceAll('{total}', '$totalObsFiltered'),
              style: TextStyle(
                fontFamily: 'Sora',
                color: Colors.black.withOpacity(0.6),
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
//  Group tile — shows a cluster of 2+ nearby observations
// ---------------------------------------------------------------------------
class _GroupTile extends StatelessWidget {
  final _ObservationGroup group;
  final int groupIndex;
  final bool isExpanded;
  final String riskLevel;
  final Set<String> expandedChildKeys;
  final double countryNameFontSize;
  final VoidCallback onTap;
  final Function(String) onChildTap;
  final Function(double, double, String) onOpenMaps;
  final String Function(Timestamp?) formatDate;
  final String Function(double) formatDistance;
  final String Function(Map<String, dynamic>) calculateRiskLevel;

  const _GroupTile({
    required this.group,
    required this.groupIndex,
    required this.isExpanded,
    required this.riskLevel,
    required this.expandedChildKeys,
    required this.countryNameFontSize,
    required this.onTap,
    required this.onChildTap,
    required this.onOpenMaps,
    required this.formatDate,
    required this.formatDistance,
    required this.calculateRiskLevel,
  });

  static const _creamColor = Color(0xFFFFFDEA);

  Color _getRiskColor() {
    switch (riskLevel) {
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

  @override
  Widget build(BuildContext context) {
    final sightingsLabel =
        t('n_sightings').replaceAll('{count}', '${group.count}');

    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4),
      child: AnimatedContainer(
        duration: Duration(milliseconds: 300),
        decoration: BoxDecoration(
          color: _creamColor,
          border: Border.all(color: Colors.black, width: 1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Tappable header
            GestureDetector(
              onTap: onTap,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      tCountry(group.country),
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontFamily: 'Sora',
                                        color: Colors.black,
                                        fontSize: countryNameFontSize,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  SizedBox(width: 8),
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: _getRiskColor(),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ],
                              ),
                              SizedBox(height: 4),
                              Text(
                                sightingsLabel,
                                style: TextStyle(
                                  fontFamily: 'Sora',
                                  color: Colors.black,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(width: 8),
                        Container(
                          padding:
                              EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '~${formatDistance(group.closestDistance)}',
                            style: TextStyle(
                              fontFamily: 'Sora',
                              color: Colors.black,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (!isExpanded) ...[
                      SizedBox(height: 8),
                      Center(
                        child: Text(
                          t('tap_to_view_sightings'),
                          style: TextStyle(
                            fontFamily: 'Sora',
                            color: Colors.black.withOpacity(0.5),
                            fontSize: 12,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Expanded children
            if (isExpanded) ...[
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Container(
                  width: double.infinity,
                  height: 1,
                  color: Colors.black.withOpacity(0.2),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(8, 8, 8, 12),
                child: Column(
                  children: [
                    for (int i = 0; i < group.observations.length; i++)
                      _ObservationTile(
                        observation: group.observations[i],
                        index: i,
                        isExpanded:
                            expandedChildKeys.contains('$groupIndex:$i'),
                        riskLevel: calculateRiskLevel(group.observations[i]),
                        countryNameFontSize: countryNameFontSize,
                        onTap: () => onChildTap('$groupIndex:$i'),
                        onOpenMaps: onOpenMaps,
                        formatDate: formatDate,
                        formatDistance: formatDistance,
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
//  Individual observation tile
// ---------------------------------------------------------------------------
class _ObservationTile extends StatelessWidget {
  final Map<String, dynamic> observation;
  final int index;
  final bool isExpanded;
  final String riskLevel;
  final double countryNameFontSize;
  final VoidCallback onTap;
  final Function(double, double, String) onOpenMaps;
  final String Function(Timestamp?) formatDate;
  final String Function(double) formatDistance;

  const _ObservationTile({
    required this.observation,
    required this.index,
    required this.isExpanded,
    required this.riskLevel,
    required this.countryNameFontSize,
    required this.onTap,
    required this.onOpenMaps,
    required this.formatDate,
    required this.formatDistance,
  });

  static const _creamColor = Color(0xFFFFFDEA);

  Color _getRiskColor() {
    switch (riskLevel) {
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

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: Duration(milliseconds: 300),
          decoration: BoxDecoration(
            color: _creamColor,
            border: Border.all(color: Colors.black, width: 1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  tCountry(observation['Country'] ?? ''),
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontFamily: 'Sora',
                                    color: Colors.black,
                                    fontSize: countryNameFontSize,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              SizedBox(width: 8),
                              Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: _getRiskColor(),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 4),
                          Text(
                            '${t('date_colon')} ${formatDate(observation['obsDate'])}',
                            style: TextStyle(
                              fontFamily: 'Sora',
                              color: Colors.black,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: 8),
                    Container(
                      padding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        formatDistance(observation['distance']),
                        style: TextStyle(
                          fontFamily: 'Sora',
                          color: Colors.black,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (isExpanded) ...[
                  SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    height: 1,
                    color: Colors.black.withOpacity(0.2),
                  ),
                  SizedBox(height: 12),
                  _InfoRow(
                      label: t('behaviour'),
                      value:
                          tBehaviour(observation['Behaviour'] ?? '')),
                  SizedBox(height: 8),
                  _InfoRow(
                      label: t('breeding_status'),
                      value: tBreeding(observation['Breeding'] ?? '')),
                  SizedBox(height: 8),
                  _InfoRow(
                      label: t('maturity'),
                      value: tMaturity(observation['Maturity'] ?? '')),
                  SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        onOpenMaps(
                          observation['latitude'],
                          observation['longitude'],
                          observation['Country'],
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.black,
                        foregroundColor: _creamColor,
                        padding: EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.map, size: 18),
                          SizedBox(width: 8),
                          Text(
                            t('open_in_maps'),
                            style: TextStyle(
                              fontFamily: 'Sora',
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (!isExpanded) ...[
                  SizedBox(height: 8),
                  Center(
                    child: Text(
                      t('tap_for_details'),
                      style: TextStyle(
                        fontFamily: 'Sora',
                        color: Colors.black.withOpacity(0.5),
                        fontSize: 12,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$label: ',
          style: TextStyle(
            fontFamily: 'Sora',
            color: Colors.black,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontFamily: 'Sora',
              color: Colors.black,
              fontSize: 14,
            ),
          ),
        ),
      ],
    );
  }
}
