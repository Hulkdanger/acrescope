// Initialises Firebase Cloud Messaging:
//  • Requests notification permission (required on iOS; Android 13+)
//  • Configures iOS foreground presentation (alert / badge / sound)
//  • Listens for foreground messages and shows a local notification (Android)
//  • Registers a background-message handler
//  • Listens for token-refresh and re-registers with the backend
//  • Handles notification taps (cold-start + background-resume)

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:go_router/go_router.dart';

import '/app_state.dart';
import '/flutter_flow/nav/nav.dart' show appNavigatorKey;
import 'register_push_device.dart';

// ──────────────────────────────────────────────
//  Android notification channel (high-importance)
// ──────────────────────────────────────────────
const AndroidNotificationChannel _androidChannel = AndroidNotificationChannel(
  'locust_alerts', // id – must match the one in AndroidManifest.xml if overridden
  'Locust Swarm Alerts', // user-visible name
  description: 'Notifications for nearby locust sightings',
  importance: Importance.high,
);

final FlutterLocalNotificationsPlugin _localNotifications =
    FlutterLocalNotificationsPlugin();

// ──────────────────────────────────────────────
//  Top-level background handler (MUST be top-level or static)
// ──────────────────────────────────────────────
@pragma('vm:entry-point')
Future<void> _firebaseBackgroundHandler(RemoteMessage message) async {
  // No-op for now: the notification payload is shown by the OS automatically.
  // Add custom logic here if you need to process data-only messages in the
  // background (e.g. updating a local DB).
  debugPrint('[FCM] Background message: ${message.messageId}');
}

// ──────────────────────────────────────────────
//  Public entry-point – call once from main()
// ──────────────────────────────────────────────
Future<void> initPushNotifications() async {
  if (kIsWeb) return; // FCM push not supported on web in this app

  final messaging = FirebaseMessaging.instance;

  // 1. Request permission (shows the iOS system prompt; Android 13+ runtime prompt)
  final settings = await messaging.requestPermission(
    alert: true,
    badge: true,
    sound: true,
    provisional: false, // set to true if you want quiet/provisional on iOS
  );
  debugPrint('[FCM] Permission status: ${settings.authorizationStatus}');

  if (settings.authorizationStatus == AuthorizationStatus.denied) {
    debugPrint('[FCM] User denied notification permission.');
    return; // Nothing else to do – no token will be issued
  }

  // 2. iOS foreground presentation – show banner + badge + sound even when foregrounded
  await messaging.setForegroundNotificationPresentationOptions(
    alert: true,
    badge: true,
    sound: true,
  );

  // 3. Create the Android high-importance channel (no-op if it already exists)
  if (!kIsWeb && Platform.isAndroid) {
    await _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(_androidChannel);
  }

  // Initialise flutter_local_notifications (needed for Android foreground display)
  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  const iosInit = DarwinInitializationSettings(); // iOS handled by FCM presentation options above
  await _localNotifications.initialize(
    const InitializationSettings(android: androidInit, iOS: iosInit),
    onDidReceiveNotificationResponse: _onLocalNotificationTap,
  );

  // 4. Register the background handler
  FirebaseMessaging.onBackgroundMessage(_firebaseBackgroundHandler);

  // 5. Foreground messages – show a local notification on Android so the user sees it
  FirebaseMessaging.onMessage.listen(_handleForegroundMessage);

  // 6. Token refresh – re-register with backend whenever the token rotates
  messaging.onTokenRefresh.listen((newToken) {
    debugPrint('[FCM] Token refreshed.');
    final appState = FFAppState();
    appState.update(() => appState.fcmToken = newToken);
    registerPushDeviceIfReady(); // fire-and-forget
  });

  // 7. Fetch the initial token and store it
  try {
    final token = await messaging.getToken();
    if (token != null && token.isNotEmpty) {
      final appState = FFAppState();
      appState.update(() => appState.fcmToken = token);
      debugPrint('[FCM] Initial token obtained.');
    }
  } catch (e) {
    debugPrint('[FCM] getToken error: $e');
  }

  // 8. Handle notification taps
  //    a) Cold start – the app was killed and launched via notification tap
  final initialMessage = await messaging.getInitialMessage();
  if (initialMessage != null) {
    _handleNotificationTap(initialMessage);
  }
  //    b) Background resume – the app was in background and user tapped the notification
  FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);
}

// ──────────────────────────────────────────────
//  Foreground message handler
// ──────────────────────────────────────────────
Future<void> _handleForegroundMessage(RemoteMessage message) async {
  debugPrint('[FCM] Foreground message: ${message.messageId}');

  final notification = message.notification;
  if (notification == null) return;

  // On Android, show a local notification so the user sees a heads-up banner.
  // (iOS is already handled by setForegroundNotificationPresentationOptions.)
  if (!kIsWeb && Platform.isAndroid) {
    await _localNotifications.show(
      notification.hashCode, // unique id
      notification.title,
      notification.body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _androidChannel.id,
          _androidChannel.name,
          channelDescription: _androidChannel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
        ),
      ),
      payload: jsonEncode({
        'docId': message.data['docId'] ?? '',
        'latitude': message.data['latitude'] ?? '',
        'longitude': message.data['longitude'] ?? '',
      }),
    );
  }
}

// ──────────────────────────────────────────────
//  Notification tap handlers
// ──────────────────────────────────────────────

/// Called when the user taps a system-tray FCM notification (background-resume
/// via onMessageOpenedApp, or cold-start via getInitialMessage).
void _handleNotificationTap(RemoteMessage message) {
  debugPrint('[FCM] Notification tapped – data: ${message.data}');

  final docId = message.data['docId'] as String?;
  if (docId == null || docId.isEmpty) return;

  final lat = double.tryParse(message.data['latitude'] ?? '');
  final lng = double.tryParse(message.data['longitude'] ?? '');

  _setPendingObservation(docId, lat, lng);
  _navigateToHome();
}

/// Called when the user taps a local notification (Android foreground).
void _onLocalNotificationTap(NotificationResponse response) {
  debugPrint('[FCM] Local notification tapped – payload: ${response.payload}');

  if (response.payload == null || response.payload!.isEmpty) return;

  try {
    final data = jsonDecode(response.payload!) as Map<String, dynamic>;
    final docId = data['docId'] as String?;
    if (docId == null || docId.isEmpty) return;

    final lat = double.tryParse(data['latitude']?.toString() ?? '');
    final lng = double.tryParse(data['longitude']?.toString() ?? '');

    _setPendingObservation(docId, lat, lng);
    _navigateToHome();
  } catch (e) {
    debugPrint('[FCM] Failed to parse local notification payload: $e');
  }
}

/// Returns true if docId looks like a risk tile ID (e.g. "12.50_45.00").
bool _isRiskTileId(String docId) {
  final parts = docId.split('_');
  if (parts.length != 2) return false;
  return double.tryParse(parts[0]) != null && double.tryParse(parts[1]) != null;
}

/// Writes the pending observation or risk-tile fields into FFAppState so the
/// home page / map can pick them up on the next build cycle.
void _setPendingObservation(String docId, double? lat, double? lng) {
  final appState = FFAppState();
  if (_isRiskTileId(docId)) {
    appState.update(() {
      appState.pendingRiskTileLat = lat;
      appState.pendingRiskTileLng = lng;
      appState.pendingObservationDocId = null;
    });
  } else {
    appState.update(() {
      appState.pendingObservationDocId = docId;
      appState.pendingCenterLat = lat;
      appState.pendingCenterLng = lng;
      appState.pendingRiskTileLat = null;
      appState.pendingRiskTileLng = null;
    });
  }
}

/// Navigates to the home page. For cold-start the default route is already
/// homePage, so navigation is a no-op (appNavigatorKey.currentContext will be
/// null until the widget tree is built).
void _navigateToHome() {
  final ctx = appNavigatorKey.currentContext;
  if (ctx == null) return; // cold-start — home page is the default route anyway
  try {
    GoRouter.of(ctx).go('/homePage');
  } catch (e) {
    debugPrint('[FCM] Navigation to home failed: $e');
  }
}
