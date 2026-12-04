import 'package:flutter/material.dart';
import '/app_localizations.dart';

/// Returns the seasonal risk factor based on astronomical season cutoff dates.
double seasonalRisk() {
  final now = DateTime.now();
  final md = now.month * 100 + now.day;
  if (md >= 1221 || md <= 319) return 0.2;
  if (md >= 320 && md <= 620) return 0.3;
  if (md >= 621 && md <= 922) return 0.4;
  return 0.3;
}

Color riskColor(double risk) {
  if (risk >= 0.6) return const Color(0xFFD32F2F);
  if (risk >= 0.3) return const Color(0xFFF57C00);
  return const Color(0xFF388E3C);
}

String riskLevelLabel(double risk) {
  if (risk >= 0.6) return t('risk_level_critical');
  if (risk >= 0.45) return t('risk_level_high');
  if (risk >= 0.15) return t('risk_level_medium');
  return t('risk_level_low');
}

Color factorBarColor(double value) {
  if (value > 0.7) return const Color(0xFFD32F2F);
  if (value > 0.3) return const Color(0xFFF57C00);
  return const Color(0xFF388E3C);
}

String getEnvExplanation(int index, double value) {
  if (index == 0) {
    if (value > 0.7) return t('env_exp_precip_high');
    if (value > 0.3) return t('env_exp_precip_mod');
    return t('env_exp_precip_low');
  } else if (index == 1) {
    if (value > 0.7) return t('env_exp_soil_high');
    if (value > 0.3) return t('env_exp_soil_mod');
    return t('env_exp_soil_low');
  } else if (index == 2) {
    if (value > 0.7) return t('env_exp_veg_high');
    if (value > 0.3) return t('env_exp_veg_mod');
    return t('env_exp_veg_low');
  } else if (index == 3) {
    if (value > 0.7) return t('env_exp_temp_high');
    if (value > 0.3) return t('env_exp_temp_mod');
    return t('env_exp_temp_low');
  } else if (index == 4) {
    if (value > 0.7) return t('env_exp_wind_speed_high');
    if (value > 0.3) return t('env_exp_wind_speed_mod');
    return t('env_exp_wind_speed_low');
  } else {
    if (value > 0.7) return t('env_exp_wind_dir_high');
    if (value > 0.3) return t('env_exp_wind_dir_mod');
    return t('env_exp_wind_dir_low');
  }
}

String getSightingExplanation(int index, double value) {
  if (index == 0) {
    if (value > 0.7) return t('sight_exp_mat_high');
    if (value > 0.3) return t('sight_exp_mat_mod');
    return t('sight_exp_mat_low');
  } else if (index == 1) {
    if (value > 0.7) return t('sight_exp_beh_high');
    if (value > 0.3) return t('sight_exp_beh_mod');
    return t('sight_exp_beh_low');
  } else if (index == 2) {
    if (value > 0.7) return t('sight_exp_breed_high');
    if (value > 0.3) return t('sight_exp_breed_mod');
    return t('sight_exp_breed_low');
  } else {
    if (value > 0.7) return t('sight_exp_dist_high');
    if (value > 0.3) return t('sight_exp_dist_mod');
    return t('sight_exp_dist_low');
  }
}

List<String> envLabels() => [t('precipitation'), t('soil_moisture'), t('vegetation_ndvi'), t('temperature_lst'), t('wind_speed'), t('wind_direction')];
List<String> sightingLabels() => [t('maturity'), t('behaviour'), t('breeding_status'), t('distance')];
