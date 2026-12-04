import 'dart:async';
import 'dart:io' show InternetAddress, SocketException;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// App-wide network reachability signal.
///
/// `connectivity_plus` only reports whether a network *interface* exists (e.g.
/// connected to Wi-Fi), not whether the internet is actually reachable. In a
/// remote breeding zone a farmer can be "on Wi-Fi" with no upstream link, so
/// we confirm real reachability with a cheap DNS lookup before flipping the
/// flag to online. Web has no `dart:io` socket, so there we trust the
/// interface result (web keeps the online-only path anyway).
class ConnectivityService {
  ConnectivityService._internal();
  static final ConnectivityService _instance =
      ConnectivityService._internal();
  factory ConnectivityService() => _instance;

  final Connectivity _connectivity = Connectivity();
  StreamSubscription<List<ConnectivityResult>>? _sub;

  /// `true` when the device most likely has a working internet connection.
  /// Defaults optimistically to `true` so the first frame doesn't render a
  /// scary "offline" state before the first probe completes.
  final ValueNotifier<bool> isOnline = ValueNotifier<bool>(true);

  /// Callbacks fired when connectivity transitions from offline -> online.
  /// Used to auto-flush the sighting outbox and refresh risk briefings.
  final List<VoidCallback> _onRestored = <VoidCallback>[];

  bool _started = false;

  void addOnRestored(VoidCallback cb) => _onRestored.add(cb);
  void removeOnRestored(VoidCallback cb) => _onRestored.remove(cb);

  /// Begin listening. Safe to call multiple times.
  Future<void> start() async {
    if (_started) return;
    _started = true;

    try {
      final initial = await _connectivity.checkConnectivity();
      await _evaluate(initial);
    } catch (e) {
      debugPrint('[connectivity] initial check failed: $e');
    }

    _sub = _connectivity.onConnectivityChanged.listen(
      (results) => _evaluate(results),
      onError: (e) => debugPrint('[connectivity] stream error: $e'),
    );
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
    _started = false;
  }

  /// Force a re-probe (e.g. on app resume).
  Future<void> refresh() async {
    try {
      final results = await _connectivity.checkConnectivity();
      await _evaluate(results);
    } catch (e) {
      debugPrint('[connectivity] refresh failed: $e');
    }
  }

  Future<void> _evaluate(List<ConnectivityResult> results) async {
    final hasInterface =
        results.isNotEmpty && !results.contains(ConnectivityResult.none);

    bool online = hasInterface;
    if (hasInterface && !kIsWeb) {
      online = await _hasInternet();
    }

    _setOnline(online);
  }

  /// Cheap DNS-based reachability confirm. A few short-timeout lookups against
  /// well-known hosts so a single down resolver doesn't produce a false
  /// negative.
  Future<bool> _hasInternet() async {
    for (final host in const ['firestore.googleapis.com', 'google.com']) {
      try {
        final result = await InternetAddress.lookup(host)
            .timeout(const Duration(seconds: 3));
        if (result.isNotEmpty && result.first.rawAddress.isNotEmpty) {
          return true;
        }
      } on SocketException catch (_) {
        // try next host
      } on TimeoutException catch (_) {
        // try next host
      } catch (_) {
        // try next host
      }
    }
    return false;
  }

  void _setOnline(bool value) {
    final was = isOnline.value;
    if (was == value) return;
    isOnline.value = value;
    if (!was && value) {
      // Offline -> online: notify listeners that want to sync.
      for (final cb in List<VoidCallback>.from(_onRestored)) {
        try {
          cb();
        } catch (e) {
          debugPrint('[connectivity] onRestored callback failed: $e');
        }
      }
    }
  }
}
