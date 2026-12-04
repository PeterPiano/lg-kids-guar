import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Dich vu dong bo dam may qua Firebase Realtime Database REST API + SSE Streaming
/// Ho tro redirect SSE va fallback polling nhanh (~1 - 1.5 giay) on dinh tren moi mang 4G/Wi-Fi
class CloudRelayService {
  static const String defaultFirebaseDbUrl =
      'https://remote-tv-gl-default-rtdb.asia-southeast1.firebasedatabase.app';

  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static String generatePairingCode() {
    final rnd = Random.secure();
    final chars = List<String>.generate(
      6,
      (_) => _alphabet[rnd.nextInt(_alphabet.length)],
    );
    return '${chars.sublist(0, 3).join()}-${chars.sublist(3, 6).join()}';
  }

  static String formatPairingCode(String raw) {
    final clean = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (clean.length == 6) {
      return '${clean.substring(0, 3)}-${clean.substring(3, 6)}';
    }
    return clean;
  }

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

/// Lang nghe luong du lieu thoi gian thuc (Server-Sent Events) tu Firebase Realtime Database
/// Tu xu ly redirect 302/307 giu nguyen header Accept: text/event-stream
class FirebaseSseListener {
  final String roomPath;
  final String nodeName; // 'command' hoac 'state'
  final void Function(Map<String, dynamic> data) onData;

  bool _disposed = false;
  HttpClient? _client;
  StreamSubscription<String>? _sub;

  FirebaseSseListener({
    required this.roomPath,
    required this.nodeName,
    required this.onData,
  }) {
    _connectLoop();
  }

  Future<HttpClientResponse?> _openSseWithRedirects(
    HttpClient client,
    Uri initialUri,
  ) async {
    var currentUri = initialUri;
    for (var hops = 0; hops < 4; hops++) {
      final req = await client.getUrl(currentUri);
      req.followRedirects = false;
      req.headers.set('Accept', 'text/event-stream');
      req.headers.set('Cache-Control', 'no-cache');
      final res = await req.close().timeout(const Duration(seconds: 8));

      if (res.statusCode == 301 ||
          res.statusCode == 302 ||
          res.statusCode == 303 ||
          res.statusCode == 307 ||
          res.statusCode == 308) {
        final loc = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>();
        if (loc == null || loc.isEmpty) return null;
        currentUri = currentUri.resolve(loc);
        continue;
      }
      return res;
    }
    return null;
  }

  Future<void> _connectLoop() async {
    while (!_disposed) {
      if (roomPath.isEmpty) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      final uri = Uri.parse(
        '${CloudRelayService.defaultFirebaseDbUrl}/lg_kids_guard/$roomPath/$nodeName.json',
      );
      _client?.close(force: true);
      _client = HttpClient()..connectionTimeout = const Duration(seconds: 8);

      try {
        final res = await _openSseWithRedirects(_client!, uri);
        if (res != null && res.statusCode >= 200 && res.statusCode < 300) {
          final done = Completer<void>();
          String currentEvent = '';

          _sub = res
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .listen(
            (line) {
              if (_disposed) return;
              if (line.startsWith('event:')) {
                currentEvent = line.substring(6).trim();
              } else if (line.startsWith('data:')) {
                if (currentEvent == 'put' || currentEvent == 'patch') {
                  final rawJson = line.substring(5).trim();
                  if (rawJson.isNotEmpty && rawJson != 'null') {
                    try {
                      final outer = jsonDecode(rawJson);
                      if (outer is Map<String, dynamic>) {
                        final inner = outer['data'];
                        if (inner is Map<String, dynamic>) {
                          onData(inner);
                        }
                      }
                    } catch (_) {}
                  }
                }
              }
            },
            onError: (_) {
              if (!done.isCompleted) done.complete();
            },
            onDone: () {
              if (!done.isCompleted) done.complete();
            },
            cancelOnError: true,
          );

          await done.future;
          await _sub?.cancel();
          _sub = null;
        } else if (res != null) {
          await res.drain<void>();
        }
      } catch (_) {
      } finally {
        _client?.close(force: true);
        _client = null;
      }

      if (!_disposed) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
  }

  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _sub = null;
    _client?.close(force: true);
    _client = null;
  }
}
