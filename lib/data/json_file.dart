import 'dart:convert';
import 'dart:io';

/// Reads and atomically writes a small JSON document. A null [file] keeps
/// everything in memory (used by tests).
class JsonFile {
  JsonFile(this.file);
  final File? file;

  Future<Map<String, dynamic>> read() async {
    final f = file;
    if (f == null || !await f.exists()) return {};
    try {
      final v = jsonDecode(await f.readAsString());
      return v is Map<String, dynamic> ? v : {};
    } catch (_) {
      // A corrupt file must not stop the app from starting; keep it for inspection.
      try {
        await f.rename('${f.path}.corrupt');
      } catch (_) {}
      return {};
    }
  }

  Future<void> write(Map<String, dynamic> data) async {
    final f = file;
    if (f == null) return;
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(f.path);
  }
}
