import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// reCAPTCHA v3 site key for App Check on web. Override at build time with
/// --dart-define=FF_RECAPTCHA_V3_SITE_KEY=<key> after registering the site
/// in the Firebase console (App Check → Web apps).
const String _kRecaptchaV3SiteKey = String.fromEnvironment(
  'FF_RECAPTCHA_V3_SITE_KEY',
  defaultValue: '',
);

Future<void> initFirebase() async {
  if (kIsWeb) {
    // Intentionally no measurementId: this app does not include
    // firebase_analytics_web. If a future contributor adds Analytics, they
    // must (a) re-register a fresh GA4 stream, (b) update the privacy policy
    // to disclose Analytics as a sub-processor, and (c) only then set the
    // measurementId here. Leaving a stale ID in place would silently start
    // collecting Analytics the moment firebase_analytics_web is added.
    await Firebase.initializeApp(
        options: const FirebaseOptions(
            apiKey: 'YOUR_FIREBASE_WEB_API_KEY',
            authDomain: 'swarmify-16a5a.firebaseapp.com',
            projectId: 'swarmify-16a5a',
            storageBucket: 'swarmify-16a5a.firebasestorage.app',
            messagingSenderId: '585338785973',
            appId: '1:585338785973:web:e2ea4aafe876f1caaa2efc'));
  } else {
    await Firebase.initializeApp();
  }

  await _initAppCheck();

  // Ensure offline persistence is enabled and cache is unlimited.
  // On mobile this is a no-op (persistence defaults to true), but on web
  // it's off by default. Unlimited cache ensures the full observation
  // dataset stays available for instant cold starts.
  FirebaseFirestore.instance.settings = const Settings(
    persistenceEnabled: true,
    cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
  );
}

/// Activate App Check so Firestore reads, Cloud Function calls, and Storage
/// requests from this build are attested by Play Integrity (Android), App
/// Attest (iOS), or reCAPTCHA v3 (web).
///
/// We deliberately do NOT add Firebase Auth — the app has no user-account
/// concept and Apple flags forced sign-in on apps that don't need it.
/// Security is enforced via:
///   1. App Check (this call) — proves the request comes from a legitimate
///      build of this app, not a curl script or scraper.
///   2. Firestore Security Rules — restrict shape/size of every write and
///      hide collections that should never be client-readable.
///   3. Cloud Functions input validation + App Check enforcement.
///
/// Failures here must not block app boot — we still want the app to launch
/// on dev devices without provider configuration so we log and continue.
Future<void> _initAppCheck() async {
  try {
    await FirebaseAppCheck.instance.activate(
      androidProvider:
          kDebugMode ? AndroidProvider.debug : AndroidProvider.playIntegrity,
      appleProvider:
          kDebugMode ? AppleProvider.debug : AppleProvider.appAttestWithDeviceCheckFallback,
      webProvider: _kRecaptchaV3SiteKey.isNotEmpty
          ? ReCaptchaV3Provider(_kRecaptchaV3SiteKey)
          : null,
    );
  } catch (e, st) {
    debugPrint('[firebase] App Check activation failed: $e');
    debugPrint(st.toString());
  }
}
