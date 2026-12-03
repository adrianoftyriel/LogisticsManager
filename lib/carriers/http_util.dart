import 'dart:convert';

import 'package:http/http.dart' as http;

import 'tracker.dart';

/// OAuth2 client-credentials token, cached until shortly before it expires.
class TokenCache {
  String? _token;
  DateTime _expires = DateTime.fromMillisecondsSinceEpoch(0);

  Future<String> get(Future<(String, int)> Function() fetch) async {
    if (_token != null && DateTime.now().isBefore(_expires)) return _token!;
    final (token, ttlSeconds) = await fetch();
    _token = token;
    _expires = DateTime.now().add(
      Duration(seconds: ttlSeconds > 120 ? ttlSeconds - 60 : ttlSeconds ~/ 2),
    );
    return token;
  }

  void clear() => _token = null;
}

Map<String, dynamic> decodeJsonObject(http.Response r) {
  try {
    final v = jsonDecode(utf8.decode(r.bodyBytes));
    if (v is Map<String, dynamic>) return v;
  } catch (_) {}
  throw TrackingException(
    'Unexpected reply from carrier (HTTP ${r.statusCode}).',
  );
}

/// Turns common failure statuses into a message the user can act on.
void checkAuthStatus(http.Response r, String carrierName) {
  if (r.statusCode == 401 || r.statusCode == 403) {
    throw TrackingException(
      '$carrierName rejected the API credentials (HTTP ${r.statusCode}). Check them in Settings.',
    );
  }
  if (r.statusCode == 429) {
    throw TrackingException(
      '$carrierName rate limit reached. Try again later.',
    );
  }
  if (r.statusCode >= 500) {
    throw TrackingException(
      '$carrierName is having problems (HTTP ${r.statusCode}).',
    );
  }
}
