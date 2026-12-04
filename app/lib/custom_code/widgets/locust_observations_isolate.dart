import 'dart:math' as math;

const double _clusterRadiusKm = 50.0;

Map<String, dynamic> processObservationsInIsolate(Map<String, dynamic> input) {
  final List<Map<String, dynamic>> allObservations = input['allObservations'];
  final double selectedDaysFilter = input['selectedDaysFilter'];
  final List<String> selectedRiskLevels = input['selectedRiskLevels'];
  final double? userLat = input['userLat'];
  final double? userLon = input['userLon'];
  final int nowMillis = input['nowMillis'];

  List<Map<String, dynamic>> tempFiltered = allObservations;

  if (selectedDaysFilter < 120.0) {
    final cutoffMillis =
        nowMillis - (selectedDaysFilter.round() * 24 * 60 * 60 * 1000);
    tempFiltered = tempFiltered.where((obs) {
      final obsTimestamp = obs['obsDateMillis'] as int?;
      if (obsTimestamp == null) return false;
      return obsTimestamp > cutoffMillis;
    }).toList();
  }

  if (selectedRiskLevels.length < 3) {
    tempFiltered = tempFiltered.where((obs) {
      final riskLevel = _calculateRiskLevelIsolate(
          obs, userLat, userLon, nowMillis);
      return selectedRiskLevels.contains(riskLevel);
    }).toList();
  }

  final groups = _clusterObservationsIsolate(tempFiltered);

  return {
    'filteredObservations': tempFiltered,
    'groupedObservations': groups,
  };
}

List<Map<String, dynamic>> _clusterObservationsIsolate(
    List<Map<String, dynamic>> observations) {
  if (observations.isEmpty) return [];

  final int n = observations.length;
  final assigned = List<bool>.filled(n, false);
  final groups = <Map<String, dynamic>>[];

  for (int i = 0; i < n; i++) {
    if (assigned[i]) continue;
    assigned[i] = true;

    final anchor = observations[i];
    final aLat = anchor['latitude'] as double;
    final aLon = anchor['longitude'] as double;

    final cluster = <Map<String, dynamic>>[anchor];

    for (int j = i + 1; j < n; j++) {
      if (assigned[j]) continue;
      final d = _calculateDistanceFastIsolate(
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

    cluster.sort(
        (a, b) => (a['distance'] as double).compareTo(b['distance'] as double));

    groups.add({
      'country': mainCountry,
      'observations': cluster,
      'closestDistance': cluster.first['distance'] as double,
    });
  }

  groups.sort((a, b) =>
      (a['closestDistance'] as double).compareTo(b['closestDistance'] as double));
  return groups;
}

double _calculateDistanceFastIsolate(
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

String _calculateRiskLevelIsolate(Map<String, dynamic> observation,
    double? userLat, double? userLon, int nowMillis) {
  if (userLat == null || userLon == null) return 'Unknown';

  final obsDateMillis = observation['obsDateMillis'] as int?;
  final maturity = observation['Maturity'] as String?;
  final behaviour = observation['Behaviour'] as String?;
  final breeding = observation['Breeding'] as String?;
  final latitude = observation['latitude'] as double?;
  final longitude = observation['longitude'] as double?;

  if (obsDateMillis == null || latitude == null || longitude == null) {
    return 'Unknown';
  }

  final distance = _calculateDistanceFastIsolate(
    userLat,
    userLon,
    latitude,
    longitude,
  );

  final daysSince =
      (nowMillis - obsDateMillis) / (1000 * 60 * 60 * 24).toDouble();

  if (daysSince > 120.0) {
    return 'Low';
  }

  const double timeHalfLife = 30.0;
  const double distanceHalfLife = 100.0;

  final distanceDecay = math.pow(2, -distance / distanceHalfLife).toDouble();
  final recencyDecay = math.pow(2, -daysSince / timeHalfLife).toDouble();

  final wm = _getMaturityWeightIsolate(maturity ?? 'N/A');
  final wb = _getBehaviourWeightIsolate(behaviour ?? 'N/A');
  final wbr = _getBreedingWeightIsolate(breeding ?? 'N/A');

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

double _getMaturityWeightIsolate(String maturity) {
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

double _getBehaviourWeightIsolate(String behaviour) {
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

double _getBreedingWeightIsolate(String breeding) {
  switch (breeding) {
    case 'Copulating':
      return 0.85;
    case 'Laying':
      return 1.00;
    default:
      return 0.70;
  }
}
