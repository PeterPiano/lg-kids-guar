import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Dich vu dong bo dam may qua Firebase Realtime Database REST API
/// Link server duoc gan san an ben trong app; nguoi dung chi can Ma ghep doi 6 ky tu
class CloudRelayService {
  static const String defaultFirebaseDbUrl =
      'https://remote-tv-gl-default-rtdb.asia-southeast1.firebasedatabase.app';

  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  /// Tao ma ghep doi 6 ky tu de doc, vi du: K8M-492
  static String generatePairingCode() {
    final rnd = Random.secure();
    final chars = List<String>.generate(
      6,
      (_) => _alphabet[rnd.nextInt(_alphabet.length)],
    );
    return '${chars.sublist(0, 3).join()}-${chars.sublist(3, 6).join()}';
  }

  /// Chuan hoa ma ghep doi nguoi dung nhap (khong phan biet chu hoa/thuong hay dau gach)
  static String formatPairingCode(String raw) {
    final clean = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (clean.length == 6) {
      return '${clean.substring(0, 3)}-${clean.substring(3, 6)}';
    }
    return clean;
  }

  /// Tao duong dan phong an toan tu Ma ghep doi 6 ky tu
  static String buildRoomPath(String pairingCode) {
    final clean = pairingCode.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (clean.length < 4) return '';
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode('lg_kids_guard_v1:$clean')) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return 'r_${clean.toLowerCase()}_${hash.toRadixString(16)}';
  }

  static Future<bool> pushHubState({
    required String roomPath,
    required Map<String, dynamic> state,
  }) async {
    if (roomPath.isEmpty) return false;
    final uri =
        Uri.parse('$defaultFirebaseDbUrl/lg_kids_guard/$roomPath/state.json');
    return _putJson(uri, {
      ...state,
      'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
    });
  }

  static Future<Map<String, dynamic>?> fetchHubState({
    required String roomPath,
  }) async {
    if (roomPath.isEmpty) return null;
    final uri =
        Uri.parse('$defaultFirebaseDbUrl/lg_kids_guard/$roomPath/state.json');
    return _getJson(uri);
  }

  static Future<bool> sendRemoteCommand({
    required String roomPath,
    required String action,
    Map<String, dynamic>? payload,
  }) async {
    if (roomPath.isEmpty) return false;
    final uri =
        Uri.parse('$defaultFirebaseDbUrl/lg_kids_guard/$roomPath/command.json');
    final cmdId = DateTime.now().microsecondsSinceEpoch.toString();
    return _putJson(uri, {
      'cmdId': cmdId,
      'action': action,
      'payload': payload ?? <String, dynamic>{},
      'sentAtMs': DateTime.now().millisecondsSinceEpoch,
    });
  }

  static Future<Map<String, dynamic>?> fetchRemoteCommand({
    required String roomPath,
  }) async {
    if (roomPath.isEmpty) return null;
    final uri =
        Uri.parse('$defaultFirebaseDbUrl/lg_kids_guard/$roomPath/command.json');
    return _getJson(uri);
  }

  static Future<void> clearRemoteCommand({
    required String roomPath,
  }) async {
    if (roomPath.isEmpty) return;
    final uri =
        Uri.parse('$defaultFirebaseDbUrl/lg_kids_guard/$roomPath/command.json');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.deleteUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 5));
      await res.drain<void>();
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> _putJson(Uri uri, Map<String, dynamic> body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.putUrl(uri);
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
      final res = await req.close().timeout(const Duration(seconds: 5));
      await res.drain<void>();
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  static Future<Map<String, dynamic>?> _getJson(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 5));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        await res.drain<void>();
        return null;
      }
      final text = await res.transform(utf8.decoder).join();
      if (text.trim().isEmpty || text.trim() == 'null') return null;
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) return decoded;
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
