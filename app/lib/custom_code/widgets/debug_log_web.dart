// Web: send debug payload to ingest endpoint (Flutter web only).
// Gated behind kDebugMode so the endpoint URL and UUID are stripped from
// release / profile builds.
import 'dart:convert';
import 'package:flutter/foundation.dart' show kDebugMode;

// Conditionally import dart:html only on web; on mobile this file is
// never invoked (see debug_log_stub.dart).
import 'dart:html' as html;

void logDebug({
  required String location,
  required String message,
  required Map<String, dynamic> data,
  String? hypothesisId,
}) {
  if (!kDebugMode) return; // no-op in release / profile builds

  try {
    final payload = {
      'location': location,
      'message': message,
      'data': data,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'sessionId': 'debug-session',
      if (hypothesisId != null) 'hypothesisId': hypothesisId,
    };
    const endpoint = String.fromEnvironment('DEBUG_INGEST_URL', defaultValue: '');
    if (endpoint.isEmpty) return;

    html.HttpRequest.request(
      endpoint,
      method: 'POST',
      sendData: jsonEncode(payload),
      requestHeaders: {'Content-Type': 'application/json'},
    ).catchError((_) {});
  } catch (_) {}
}
