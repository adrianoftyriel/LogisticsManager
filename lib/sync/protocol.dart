import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Authentication shared by discovery and sync.
///
/// Every device that should sync holds the same sync code. From it we derive a
/// key; beacons carry only a short tag derived from that key (so devices
/// outside the group are ignored), and every sync request and response is
/// HMAC-signed with a timestamp (so nobody on the network can read or inject
/// packages without the code). The traffic itself is not encrypted: it is
/// package numbers and labels on your own Wi-Fi, and API keys never sync.
class SyncAuth {
  SyncAuth(String code)
    : _key = sha256
          .convert(utf8.encode('LogisticsManager/sync/v1/$code'))
          .bytes;

  final List<int> _key;

  static const maxSkew = Duration(minutes: 5);

  String _hmac(String message) =>
      Hmac(sha256, _key).convert(utf8.encode(message)).toString();

  /// Public group tag for beacons. Reveals nothing usable about the code.
  String get groupTag => _hmac('group-tag').substring(0, 16);

  String sign(String deviceId, int timeMs, String body) =>
      _hmac('$timeMs.$deviceId.$body');

  bool verify(
    String deviceId,
    int timeMs,
    String body,
    String signature, {
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    if ((now - timeMs).abs() > maxSkew.inMilliseconds) return false;
    final expected = sign(deviceId, timeMs, body);
    if (expected.length != signature.length) return false;
    // Constant-time compare.
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= expected.codeUnitAt(i) ^ signature.codeUnitAt(i);
    }
    return diff == 0;
  }
}

const hDevice = 'x-lm-device';
const hTime = 'x-lm-time';
const hSig = 'x-lm-sig';

/// UDP port for discovery beacons.
const discoveryPort = 47321;
