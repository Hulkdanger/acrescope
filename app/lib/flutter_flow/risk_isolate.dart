import 'dart:math' as math;

/// Top-level function for use with compute(). [input] must be sendable:
/// {
///   'observations': List<Map<String, dynamic>> with keys:
///     lat (double), lon (double), obsDateMillis (int?), maturity (String),
///     behaviour (String), breeding (String),
///   'userLat': double?,
///   'userLon': double?,
/// }
/// Returns a Map with:
///   'risk'           – overall risk as decimal 0.0..1.0 for the progress bar
///   'maturityScore'  – maturity weight (0.0..1.0) of the highest-risk observation
///   'behaviourScore' – behaviour weight (0.0..1.0)
///   'breedingScore'  – breeding weight (0.0..1.0)
///   'distanceScore'  – distance decay (0.0..1.0), 1.0 when no user location
Map<String, double> calculateLocustRiskFromSerialized(
    Map<String, dynamic> input) {
  final zeroed = <String, double>{
    'risk': 0.0,
    'maturityScore': 0.0,
    'behaviourScore': 0.0,
    'breedingScore': 0.0,
    'distanceScore': 0.0,
  };

  final obsList = input['observations'] as List<dynamic>?;
  if (obsList == null || obsList.isEmpty) return zeroed;

  final userLat = input['userLat'] as double?;
  final userLon = input['userLon'] as double?;
  final hasUserLocation = userLat != null && userLon != null;

  const double timeHalfLife = 7.81;
  const double maxDaysOld = 180.0;
  const double distanceHalfLife = 127.49;
  double maxRisk = 0.0;
  final now = DateTime.now();

  // Component scores for the highest-risk observation
  double bestMaturity = 0.0;
  double bestBehaviour = 0.0;
  double bestBreeding = 0.0;
  double bestDistance = 0.0;

  double distanceKm(double lat1, double lon1, double lat2, double lon2) {
    const double R = 6371.0;
    final dLat = (lat2 - lat1) * (math.pi / 180);
    final dLon = (lon2 - lon1) * (math.pi / 180);
    final la1 = lat1 * (math.pi / 180);
    final la2 = lat2 * (math.pi / 180);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(la1) *
            math.cos(la2) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return R * c;
  }

  double getMaturityWeight(String? maturity) {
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

  double getBehaviourWeight(String? behaviour) {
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

  double getBreedingWeight(String? breeding) {
    switch (breeding) {
      case 'Copulating':
        return 0.85;
      case 'Laying':
        return 1.00;
      default:
        return 0.70;
    }
  }

  for (final o in obsList) {
    final obs = o as Map<String, dynamic>;
    final obsDateMillis = obs['obsDateMillis'] as int?;
    if (obsDateMillis == null) continue;
    final obsDate = DateTime.fromMillisecondsSinceEpoch(obsDateMillis);
    double daysSince = now.difference(obsDate).inDays.toDouble();
    if (daysSince > maxDaysOld) continue;
    daysSince = math.min(daysSince, maxDaysOld);
    final recencyDecay = math.pow(2, -daysSince / timeHalfLife).toDouble();
    final maturity = obs['maturity'] as String? ?? 'N/A';
    final behaviour = obs['behaviour'] as String? ?? 'N/A';
    final breeding = obs['breeding'] as String? ?? 'N/A';
    final wm = getMaturityWeight(maturity);
    final wb = getBehaviourWeight(behaviour);
    final wbr = getBreedingWeight(breeding);
    final severity = math.pow(wm * wb * wbr, 1.0 / 3.0).toDouble();

    if (!hasUserLocation) {
      final risk = (60.0 * recencyDecay * severity).clamp(0.0, 100.0);
      if (risk > maxRisk) {
        maxRisk = risk;
        bestMaturity = wm;
        bestBehaviour = wb;
        bestBreeding = wbr;
        bestDistance = 1.0; // No distance factor when no user location
      }
    } else {
      final lat = obs['lat'] as double?;
      final lon = obs['lon'] as double?;
      if (lat == null || lon == null) continue;
      final distance = distanceKm(userLat!, userLon!, lat, lon);
      final distanceDecay =
          math.pow(2, -distance / distanceHalfLife).toDouble();
      final risk = (100.0 * distanceDecay * recencyDecay * severity)
          .clamp(0.0, 100.0);
      if (risk > maxRisk) {
        maxRisk = risk;
        bestMaturity = wm;
        bestBehaviour = wb;
        bestBreeding = wbr;
        bestDistance = distanceDecay;
      }
    }
  }

  if (maxRisk <= 0.0) return zeroed;

  double finalRisk;
  if (maxRisk < 5.0) {
    finalRisk = 0.05;
  } else if (maxRisk >= 1.0) {
    finalRisk = maxRisk.roundToDouble() / 100.0;
  } else {
    finalRisk = ((maxRisk * 10).roundToDouble() / 10) / 100.0;
  }

  // Ensure distance score has a visible minimum for the bar
  double displayDistance = bestDistance;
  if (displayDistance == 0.0) {
    displayDistance = 0.3;
  } else if (displayDistance < 0.03) {
    displayDistance = 0.03;
  }

  return <String, double>{
    'risk': finalRisk,
    'maturityScore': bestMaturity,
    'behaviourScore': bestBehaviour,
    'breedingScore': bestBreeding,
    'distanceScore': displayDistance,
  };
}
