import 'dart:async';
import 'dart:io' show HttpClient, HttpException, SocketException;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, kIsWeb;

/// Compile-time config for Martin MVT risk tiles + cache busting.
///
/// **Physical iPhone/Android + Docker on Mac:** `127.0.0.1` / `localhost` in
/// the tile URL points at the **phone**, not your laptop — MVT will be empty.
/// Use [RISK_TILES_LAN_HOST] or a full `http://192.168.x.x:3000/...` URL (same
/// Wi‑Fi as the Mac). Simulator on the same Mac can use `127.0.0.1`.
///
/// **Defaults are empty** so the app uses Google Maps and loads risk areas from
/// Firestore polygons unless you configure tiles below.
///
/// ## Production (App Store / Play)
///
/// Pass your **HTTPS** Martin URL once in CI or Xcode/Android Studio build
/// settings (use the exact template from Martin’s `/catalog`):
///
/// ```sh
/// flutter build apk \
///   --dart-define=RISK_TILES_PRODUCTION_URL=https://risk-martin-bjj6exybwa-uc.a.run.app/risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y} \
///   --dart-define=RISK_TILES_CACHE_VERSION=2026-04-14
/// ```
///
/// Or use **`scripts/build_production_risk_tiles.sh`** (same URL/cache baked in).
///
/// `RISK_TILES_PRODUCTION_URL` is used in **release and profile** builds when
/// `RISK_TILES_URL` is unset. Debug builds ignore it so local dev stays on
/// Google Maps unless you set `RISK_TILES_URL` explicitly.
///
/// ## Local dev override (any build mode)
///
/// ```sh
/// flutter run --dart-define=RISK_TILES_URL=http://127.0.0.1:3000/risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y}
/// ```
///
/// **Android emulator:** `--dart-define=RISK_TILES_URL=http://10.0.2.2:3000/risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y}`
///
/// **Physical device:** use your computer’s **LAN IP**, not `127.0.0.1`.
class RiskVectorMapConfig {
  RiskVectorMapConfig._();

  static const String _envOverride = String.fromEnvironment(
    'RISK_TILES_URL',
    defaultValue: '',
  );

  /// Dev-only: your Mac’s LAN IP (e.g. `192.168.1.42`). Builds
  /// `http://HOST:3000/risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y}` so a **physical device** can
  /// reach Docker on the host. Ignored if [RISK_TILES_URL] is set.
  static const String _envLanHost = String.fromEnvironment(
    'RISK_TILES_LAN_HOST',
    defaultValue: '',
  );

  /// Baked into **release/profile** builds via `--dart-define=` (HTTPS Martin on Cloud Run, etc.).
  static const String _envProduction = String.fromEnvironment(
    'RISK_TILES_PRODUCTION_URL',
    defaultValue: 'https://risk-martin-bjj6exybwa-uc.a.run.app/risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y}',
  );

  /// Resolved MVT tile URL template, or empty to use Google Maps + Firestore risk polygons.
  ///
  /// Priority: [RISK_TILES_URL] if non-empty; else [RISK_TILES_LAN_HOST] (port 3000);
  /// else [RISK_TILES_PRODUCTION_URL] when not in debug.
  static String get tileUrlTemplate {
    final o = _envOverride.trim();
    if (o.isNotEmpty) return o;
    final lan = _envLanHost.trim();
    if (lan.isNotEmpty) {
      return 'http://$lan:3000/risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y}';
    }
    final p = _envProduction.trim();
    if (p.isNotEmpty && !kDebugMode) return p;
    return '';
  }

  /// Cache-busting version. The legacy form was `?v=N` query string; a
  /// path-segment form (`/v<N>/...`) is preferred because MapLibre and
  /// on-disk tile caches treat each unique query string as a fresh URL
  /// forever, which both bypasses shared CDN caches on every version bump
  /// and causes the device tile store to grow unbounded across versions.
  ///
  /// **Path versioning requires an edge rewrite.** Martin itself does not
  /// know about the `/v<N>` segment — Cloud CDN / nginx / a Cloud Run URL
  /// rewrite must strip it before forwarding. Until that is wired up, opt
  /// in via `--dart-define=RISK_TILES_PATH_VERSIONING=true`.
  static const String cacheVersion = String.fromEnvironment(
    'RISK_TILES_CACHE_VERSION',
    defaultValue: '2026-04-14',
  );

  static const bool _envPathVersioning = bool.fromEnvironment(
    'RISK_TILES_PATH_VERSIONING',
    defaultValue: false,
  );

  static bool get enabled => tileUrlTemplate.trim().isNotEmpty;

  static String get resolvedTileUrlTemplate {
    final t = tileUrlTemplate.trim();
    if (t.isEmpty) return t;
    final v = cacheVersion.trim();
    if (v.isEmpty) return t;
    final escaped = Uri.encodeComponent(v);

    if (_envPathVersioning) {
      final zIdx = t.indexOf('{z}');
      if (zIdx > 0) {
        final prefix = t.substring(0, zIdx);
        final rest = t.substring(zIdx);
        final cleanPrefix = prefix.endsWith('/')
            ? prefix.substring(0, prefix.length - 1)
            : prefix;
        return '$cleanPrefix/v$escaped/$rest';
      }
    }

    final sep = t.contains('?') ? '&' : '?';
    return '$t${sep}v=$escaped';
  }

  // ─────────────────────────────────────────────────────────────────
  //  Reachability probe
  // ─────────────────────────────────────────────────────────────────
  //
  // MapLibre on iOS (and Android, though less visibly) uses NSURLSession /
  // OkHttp under the hood with a default ~30-60s timeout per tile request.
  // When the configured Martin URL is unreachable — typical case: a
  // physical device on cellular while `RISK_TILES_LAN_HOST` points at the
  // Mac's LAN IP — every visible tile fires a request that hangs for the
  // full timeout, starving the iOS network stack and producing the
  // `Code=-1001 The request timed out` bursts seen in production logs.
  //
  // We avoid that by probing the configured tile origin once with a tight
  // 2-second budget. If the probe fails we never add the vector source,
  // so MapLibre never issues those tile fetches. Markers + base map still
  // render normally; only the heatmap-style risk overlay is suppressed.

  static Future<bool>? _probeFuture;
  static bool? _probeResult;

  /// True when the configured tile URL uses plain HTTP (e.g. a LAN/loopback
  /// address like `http://192.168.x.x:3000/...`). HTTPS endpoints (Cloud Run,
  /// Firebase Hosting, any production CDN) always respond with a proper HTTP
  /// status code — they never silently drop connections — so no reachability
  /// probe is needed. We only probe HTTP URLs because an unreachable LAN IP
  /// never responds at all, hanging MapLibre's tile fetcher indefinitely.
  static bool get _needsProbe {
    final url = tileUrlTemplate.trim().toLowerCase();
    return url.startsWith('http://');
  }

  /// Returns true once the configured tile URL has been confirmed reachable.
  ///
  /// * HTTPS URLs → always returns `true` immediately (no probe issued).
  /// * HTTP URLs  → probes with a 3-second budget; result is memoised for
  ///   the session. Call [resetProbe] to retry after a connectivity change
  ///   (e.g. device moves from cellular to Wi-Fi).
  static Future<bool> probeReachability({
    Duration timeout = const Duration(seconds: 3),
  }) {
    if (!enabled) {
      _probeResult = false;
      return Future.value(false);
    }
    // HTTPS endpoints (Cloud Run, etc.) always respond — no probe needed.
    if (!_needsProbe) {
      if (kDebugMode) {
        debugPrint(
          '[RiskVectorMapConfig] HTTPS tile URL detected — skipping probe, '
          'overlay will be enabled directly.',
        );
      }
      _probeResult = true;
      return Future.value(true);
    }
    if (kIsWeb) {
      _probeResult = false;
      return Future.value(false);
    }
    final cached = _probeResult;
    if (cached != null) return Future.value(cached);
    return _probeFuture ??= _runProbe(timeout);
  }

  /// Forget the cached probe result so the next [probeReachability] call
  /// re-checks the network. Useful after a connectivity change.
  static void resetProbe() {
    _probeFuture = null;
    _probeResult = null;
  }

  static Future<bool> _runProbe(Duration timeout) async {
    bool finalize(bool ok) {
      _probeResult = ok;
      _probeFuture = null;
      return ok;
    }

    final probeUrl = resolvedTileUrlTemplate
        .replaceAll('{z}', '0')
        .replaceAll('{x}', '0')
        .replaceAll('{y}', '0');
    if (probeUrl.isEmpty) return finalize(false);

    Uri uri;
    try {
      uri = Uri.parse(probeUrl);
    } catch (_) {
      return finalize(false);
    }

    final client = HttpClient()
      ..connectionTimeout = timeout
      ..idleTimeout = timeout;
    try {
      // Issue a HEAD when possible — Martin replies with the same headers
      // for HEAD as GET, so we get reachability info without paying the
      // tile payload cost. Some proxies (e.g. older Cloud Run revisions)
      // 405 a HEAD; treat 4xx as "reachable but unhappy" so the overlay
      // still tries to render.
      final req = await client.headUrl(uri).timeout(timeout);
      final res = await req.close().timeout(timeout);
      await res.drain<void>().timeout(timeout);
      final ok = res.statusCode > 0 && res.statusCode < 500;
      if (kDebugMode) {
        debugPrint(
          '[RiskVectorMapConfig] probe ${ok ? "OK" : "FAIL"} '
          'status=${res.statusCode} url=$probeUrl',
        );
      }
      return finalize(ok);
    } on TimeoutException {
      if (kDebugMode) {
        debugPrint(
          '[RiskVectorMapConfig] probe TIMEOUT after ${timeout.inMilliseconds}ms '
          'url=$probeUrl — vector risk overlay will be skipped.',
        );
      }
      return finalize(false);
    } on SocketException catch (e) {
      if (kDebugMode) {
        debugPrint('[RiskVectorMapConfig] probe SOCKET ERROR ${e.message} '
            'url=$probeUrl — vector risk overlay will be skipped.');
      }
      return finalize(false);
    } on HttpException catch (e) {
      if (kDebugMode) {
        debugPrint('[RiskVectorMapConfig] probe HTTP ERROR ${e.message} '
            'url=$probeUrl — vector risk overlay will be skipped.');
      }
      return finalize(false);
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
            '[RiskVectorMapConfig] probe UNEXPECTED $e url=$probeUrl');
      }
      return finalize(false);
    } finally {
      client.close(force: true);
    }
  }
}
