import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Dich vu dong bo dam may qua Firebase Realtime Database REST API (khong can native SDK)
/// Ho tro 2 che do:
/// - Tram tai nha (hub): day trang thai Tivi len cloud & nhan lenh tu xa
/// - Dieu khien tu xa (remote): doc trang thai Tivi tu 4G/5G & gui lenh ve Tram tai nha
class CloudRelayService {
  static String normalizeDbUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return '';
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'https://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  /// Tao ma duong dan an toan tu Ma phong + Ma bi mat
  static String buildRoomPath(String roomCode, String roomSecret) {
    final cleanRoom =
        roomCode.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '');
    final cleanSecret = roomSecret.trim();
    if (cleanRoom.isEmpty) return '';
    if (cleanSecret.isEmpty) return cleanRoom;
    // Bam don gian FNV-1a 32-bit de tranh lo truc tiep ma bi mat trong duong dan
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode('$cleanRoom:$cleanSecret')) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return '${cleanRoom}_${hash.toRadixString(16)}';
  }

  static Future<bool> pushHubState({
    required String dbUrl,
    required String roomPath,
    required Map<String, dynamic> state,
  }) async {
    final base = normalizeDbUrl(dbUrl);
    if (base.isEmpty || roomPath.isEmpty) return false;
    final uri = Uri.parse('$base/lg_kids_guard/$roomPath/state.json');
    return _putJson(uri, {
      ...state,
      'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
    });
  }

  static Future<Map<String, dynamic>?> fetchHubState({
    required String dbUrl,
    required String roomPath,
  }) async {
    final base = normalizeDbUrl(dbUrl);
    if (base.isEmpty || roomPath.isEmpty) return null;
    final uri = Uri.parse('$base/lg_kids_guard/$roomPath/state.json');
    return _getJson(uri);
  }

  static Future<bool> sendRemoteCommand({
    required String dbUrl,
    required String roomPath,
    required String action,
    Map<String, dynamic>? payload,
  }) async {
    final base = normalizeDbUrl(dbUrl);
    if (base.isEmpty || roomPath.isEmpty) return false;
    final uri = Uri.parse('$base/lg_kids_guard/$roomPath/command.json');
    final cmdId = DateTime.now().microsecondsSinceEpoch.toString();
    return _putJson(uri, {
      'cmdId': cmdId,
      'action': action,
      'payload': payload ?? <String, dynamic>{},
      'sentAtMs': DateTime.now().millisecondsSinceEpoch,
    });
  }

  static Future<Map<String, dynamic>?> fetchRemoteCommand({
    required String dbUrl,
    required String roomPath,
  }) async {
    final base = normalizeDbUrl(dbUrl);
    if (base.isEmpty || roomPath.isEmpty) return null;
    final uri = Uri.parse('$base/lg_kids_guard/$roomPath/command.json');
    return _getJson(uri);
  }

  static Future<void> clearRemoteCommand({
    required String dbUrl,
    required String roomPath,
  }) async {
    final base = normalizeDbUrl(dbUrl);
    if (base.isEmpty || roomPath.isEmpty) return;
    final uri = Uri.parse('$base/lg_kids_guard/$roomPath/command.json');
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
