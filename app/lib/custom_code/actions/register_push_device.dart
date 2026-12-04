// Call the registerPushDevice Cloud Function to update Push_notifications in Firestore.
// Call this when FCM token, location, installID, or notificationDistanceKm changes.

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '/app_localizations.dart';
import '/app_state.dart';

/// Region where registerPushDevice is deployed (must match functions/src/index.ts REGION).
const String _kFunctionsRegion = 'us-central1';

/// Registers the current device with the backend for push notifications.
/// Uses FFAppState: installID, fcmToken, userLocation, notificationDistanceKm.
/// No-op if installID, fcmToken, or userLocation is missing (e.g. on web).
/// On success, a document is created/updated in Firestore collection Push_notifications.
Future<void> registerPushDeviceIfReady() async {
  await registerPushDeviceIfReadyWithResult();
}

/// Same as [registerPushDeviceIfReady] but returns a short message for UI (e.g. SnackBar).
/// Returns null if skipped (no user message), or a string like "Registered for push" / "Error: ...".
Future<String?> registerPushDeviceIfReadyWithResult() async {
  if (kIsWeb) return null;

  final appState = FFAppState();
  String installID = appState.installID;
  String fcmToken = appState.fcmToken;
  final location = appState.userLocation;
  final distanceKm = appState.notificationDistanceKm.round();

  // If token is missing, try to fetch it now (e.g. it may not have been ready at startup).
  if (fcmToken.isEmpty) {
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null && token.isNotEmpty) {
        appState.update(() => appState.fcmToken = token);
        fcmToken = token;
        debugPrint('[registerPushDevice] FCM token obtained on demand.');
      }
    } catch (e) {
      debugPrint('[registerPushDevice] getToken failed: $e');
    }
  }

  // Treat (0,0) as missing – getCurrentUserLocation returns LatLng(0,0) as a
  // default when the real position isn't available yet.
  final bool locationMissing = location == null ||
      (location.latitude == 0.0 && location.longitude == 0.0);

  if (installID.isEmpty || fcmToken.isEmpty || locationMissing) {
    debugPrint(
      '[registerPushDevice] Skip: installID=${installID.isEmpty}, '
      'token=${fcmToken.isEmpty}, location=${location == null}, '
      'locationIsZero=${location != null && location.latitude == 0.0 && location.longitude == 0.0}',
    );
    if (fcmToken.isEmpty) {
      return t('push_skip_no_token');
    }
    if (locationMissing) {
      return t('push_skip_no_location');
    }
    return t('push_skip_no_device_id');
  }

  try {
    final callable = FirebaseFunctions.instanceFor(region: _kFunctionsRegion)
        .httpsCallable('registerPushDevice');
    final result = await callable.call<Map<String, dynamic>>({
      'installID': installID,
      'fcmToken': fcmToken,
      'latitude': location.latitude,
      'longitude': location.longitude,
      'notificationDistanceKm': distanceKm,
    });
    if (result.data['success'] == true) {
      debugPrint(
        '[registerPushDevice] OK — device registered in Push_notifications '
        '(installID: ${installID.substring(0, installID.length > 6 ? 6 : installID.length)}..., '
        '${distanceKm} km)',
      );
      return t('push_registered');
    }
  } catch (e, st) {
    debugPrint('[registerPushDevice] Error: $e');
    debugPrint(st.toString());
    final msg = e.toString();
    final truncated = msg.length > 80 ? '${msg.substring(0, 80)}…' : msg;
    return t('push_error').replaceAll('{msg}', truncated);
  }
  return null;
}
