import 'dart:math';

import 'package:flutter/foundation.dart';

import 'json_file.dart';

/// Per-device settings. API keys are deliberately never synced: each device
/// keeps its own, and they never leave it.
class AppSettings extends ChangeNotifier {
  AppSettings(this._file);
  final JsonFile _file;

  String deviceId = '';
  String deviceName = 'This device';
  bool syncEnabled = true;

  /// Shared secret entered on (or generated for) every device that should sync.
  String syncCode = '';
  final Map<String, String> keys = {};

  static const keyFields =
      <String, List<(String id, String label, bool secret)>>{
        'UPS': [
          ('ups_id', 'Client ID', false),
          ('ups_secret', 'Client secret', true),
        ],
        'Canada Post': [
          ('cp_key', 'API key', false),
          ('cp_secret', 'API secret', true),
        ],
        'USPS': [
          ('usps_id', 'Consumer key', false),
          ('usps_secret', 'Consumer secret', true),
        ],
        'FedEx': [
          ('fedex_id', 'API key', false),
          ('fedex_secret', 'Secret key', true),
        ],
        'DHL': [('dhl_key', 'API key', true)],
      };

  Future<void> load() async {
    final j = await _file.read();
    deviceId = (j['deviceId'] as String?) ?? '';
    if (deviceId.isEmpty) deviceId = _randomId(16);
    deviceName = (j['deviceName'] as String?) ?? deviceName;
    syncEnabled = (j['syncEnabled'] as bool?) ?? true;
    syncCode = (j['syncCode'] as String?) ?? '';
    keys
      ..clear()
      ..addAll(
        ((j['keys'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v')),
      );
    await _save();
  }

  Future<void> _save() => _file.write({
    'deviceId': deviceId,
    'deviceName': deviceName,
    'syncEnabled': syncEnabled,
    'syncCode': syncCode,
    'keys': keys,
  });

  String key(String id) => keys[id] ?? '';

  Future<void> update({
    String? deviceName,
    bool? syncEnabled,
    String? syncCode,
    Map<String, String>? keys,
  }) async {
    if (deviceName != null) {
      this.deviceName = deviceName.trim().isEmpty
          ? 'This device'
          : deviceName.trim();
    }
    if (syncEnabled != null) this.syncEnabled = syncEnabled;
    if (syncCode != null) this.syncCode = normaliseCode(syncCode);
    if (keys != null) {
      for (final e in keys.entries) {
        if (e.value.trim().isEmpty) {
          this.keys.remove(e.key);
        } else {
          this.keys[e.key] = e.value.trim();
        }
      }
    }
    await _save();
    notifyListeners();
  }

  static String normaliseCode(String s) =>
      s.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();

  /// 16 characters from an alphabet without look-alikes (~80 bits), shown as
  /// ABCD-EFGH-JKLM-NPQR. Long enough that a passer-by on the same Wi-Fi can't
  /// guess it from the discovery beacons.
  static String generateCode() {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    final raw = List.generate(
      16,
      (_) => alphabet[r.nextInt(alphabet.length)],
    ).join();
    return formatCode(raw);
  }

  static String formatCode(String raw) {
    final n = normaliseCode(raw);
    return [
      for (var i = 0; i < n.length; i += 4)
        n.substring(i, (i + 4).clamp(0, n.length)),
    ].join('-');
  }

  static String _randomId(int bytes) {
    final r = Random.secure();
    return List.generate(
      bytes,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}
