import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:firebase_performance/firebase_performance.dart';

/// Thin wrapper around Firebase Performance custom traces.
///
/// Use it to measure critical user-facing moments (app boot, first data
/// frame, map first render). Safe on web and in tests — all operations
/// are guarded and swallow errors so tracing never breaks the app.
class PerfTracer {
  final Trace? _trace;
  final String name;
  final Stopwatch _stopwatch;
  bool _stopped = false;

  PerfTracer._(this.name, this._trace, this._stopwatch);

  /// Starts a new custom trace. Returns `null` silently if Performance is
  /// not available on this platform (e.g. unsupported web build) — callers
  /// can do `PerfTracer.start(...)?.stop()` unconditionally.
  static PerfTracer? start(String name) {
    try {
      final trace = FirebasePerformance.instance.newTrace(name);
      trace.start();
      final sw = Stopwatch()..start();
      return PerfTracer._(name, trace, sw);
    } catch (e) {
      debugPrint('[perf] failed to start trace "$name": $e');
      return null;
    }
  }

  /// Records a metric (integer counter) on this trace, e.g. number of
  /// observations returned from Firestore.
  void setMetric(String metricName, int value) {
    try {
      _trace?.setMetric(metricName, value);
    } catch (_) {}
  }

  /// Records an attribute (string label) on this trace, e.g. cache hit/miss.
  void putAttribute(String attributeName, String value) {
    try {
      _trace?.putAttribute(attributeName, value);
    } catch (_) {}
  }

  /// Stops the trace. Idempotent — calling stop more than once is a no-op.
  void stop() {
    if (_stopped) return;
    _stopped = true;
    try {
      _stopwatch.stop();
      _trace?.stop();
      if (kDebugMode) {
        debugPrint('[perf] $name: ${_stopwatch.elapsedMilliseconds}ms');
      }
    } catch (_) {}
  }

  /// Stops the trace on the next frame's post-frame callback. Use this for
  /// "tap → first paint" measurements — call from a button handler and the
  /// trace will end after the destination has rendered its first frame.
  void stopOnNextFrame() {
    SchedulerBinding.instance.addPostFrameCallback((_) => stop());
  }

  /// Convenience: start a `tap_to_first_paint` style trace and have it
  /// auto-stop on the next frame. The returned tracer is already running;
  /// callers may add metrics/attributes before the next frame completes.
  static PerfTracer? trackTapToFirstPaint(String tapName) {
    final t = PerfTracer.start('tap_first_paint_$tapName');
    SchedulerBinding.instance.addPostFrameCallback((_) => t?.stop());
    return t;
  }
}
