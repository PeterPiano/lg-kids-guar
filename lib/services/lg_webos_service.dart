import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// Client ket noi truc tiep LG webOS TV qua giao thuc SSAP WebSocket
/// Ho tro ca wss://<ip>:3001 (firmware 2022+ tu ky chung chi) va ws://<ip>:3000
class LgWebOsService {
  WebSocket? _socket;
  int _msgId = 1;
  bool _isRegistered = false;
  String? _clientKey;

  final _foregroundAppController = StreamController<String>.broadcast();
  final _statusController = StreamController<String>.broadcast();
  final _logController = StreamController<String>.broadcast();

  Stream<String> get foregroundAppStream => _foregroundAppController.stream;
  Stream<String> get statusStream => _statusController.stream;
  Stream<String> get logStream => _logController.stream;

  bool get isConnected => _socket != null && _isRegistered;

  static const _keyPrefix = 'lg_tv_client_key_';
  static const _lastKeyPref = 'lg_tv_last_client_key';

  Future<bool> hasSavedClientKey() async {
    final prefs = await SharedPreferences.getInstance();
    final lastKey = prefs.getString(_lastKeyPref);
    return lastKey != null && lastKey.isNotEmpty;
  }

  Future<void> connect({
    required String ip,
    int port = 3001,
    bool useSecureWss = true,
    int timeoutSeconds = 5,
  }) async {
    await disconnect();

    final prefs = await SharedPreferences.getInstance();
    // Dung key theo IP neu co, neu DHCP doi IP thi dung lai key gan nhat
    _clientKey = prefs.getString('$_keyPrefix$ip') ?? prefs.getString(_lastKeyPref);

    final scheme = useSecureWss ? 'wss' : 'ws';
    final uri = '$scheme://$ip:$port';
    _emitStatus('Đang kết nối $ip...');
    _emitLog('CONNECT -> $uri (hasKey=${_clientKey != null && _clientKey!.isNotEmpty})');

    try {
      if (useSecureWss) {
        final httpClient = HttpClient()
          ..badCertificateCallback =
              (X509Certificate cert, String host, int p) => host == ip;
        _socket = await WebSocket.connect(uri, customClient: httpClient)
            .timeout(Duration(seconds: timeoutSeconds));
      } else {
        _socket = await WebSocket.connect(uri)
            .timeout(Duration(seconds: timeoutSeconds));
      }

      _socket!.listen(
        (raw) => _handleMessage(raw, ip),
        onError: (err) {
          _emitStatus('Lỗi kết nối: $err');
          _emitLog('ERROR <- $err');
          disconnect();
        },
        onDone: () {
          _isRegistered = false;
          _emitStatus('Đã ngắt kết nối Tivi');
          _emitLog('DISCONNECTED');
        },
      );

      _sendRegisterHandshake();
    } catch (e) {
      _emitStatus('Không thể kết nối $ip');
      _emitLog('FAIL -> $e');
      rethrow;
    }
  }

  void _sendRegisterHandshake() {
    final hasKey = _clientKey != null && _clientKey!.isNotEmpty;
    final payload = <String, dynamic>{
      'forcePairing': false,
      'pairingType': 'PROMPT',
      'manifest': {
        'manifestVersion': 1,
        'appVersion': '1.0.0',
        'permissions': [
          'LAUNCH',
          'LAUNCH_WEBAPP',
          'APP_TO_APP',
          'CLOSE',
          'CONTROL_POWER',
          'READ_INSTALLED_APPS',
          'READ_RUNNING_APPS',
          'WRITE_NOTIFICATION_TOAST',
          'CONTROL_INPUT_TV',
        ],
      },
    };
    if (hasKey) {
      payload['client-key'] = _clientKey;
    }

    _sendRaw({
      'type': 'register',
      'id': 'register_0',
      'payload': payload,
    });
    _emitStatus(
      hasKey
          ? 'Đang tự động xác thực với Tivi LG...'
          : 'Đang chờ bấm Chấp nhận trên màn hình Tivi LG...',
    );
    _emitLog('SEND -> register (hasKey=$hasKey)');
  }

  Future<void> _handleMessage(dynamic raw, String ip) async {
    try {
      final data = jsonDecode(raw as String) as Map<String, dynamic>;
      final type = data['type'] as String? ?? '';
      final payload = data['payload'] as Map<String, dynamic>? ?? {};

      if (type == 'registered') {
        _isRegistered = true;
        final newKey = payload['client-key'] as String?;
        if (newKey != null && newKey.isNotEmpty) {
          _clientKey = newKey;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('$_keyPrefix$ip', newKey);
          await prefs.setString(_lastKeyPref, newKey);
        }
        _emitStatus('Đã kết nối Tivi LG ($ip)');
        _emitLog('RECV <- registered (đã lưu client-key dùng chung)');
        subscribeForegroundApp();
      } else if (type == 'response') {
        if (payload['pairingType'] == 'PROMPT') {
          _emitStatus('Đang chờ bấm Chấp nhận trên màn hình Tivi LG...');
        }
        if (payload.containsKey('appId')) {
          final appId = payload['appId'] as String? ?? '';
          _foregroundAppController.add(appId);
          _emitLog('RECV <- foregroundApp: $appId');
        }
      } else if (type == 'error') {
        _emitLog('ERROR <- ${data['error']}');
      }
    } catch (e) {
      _emitLog('PARSE_ERR <- $e');
    }
  }

  void subscribeForegroundApp() {
    _sendRaw({
      'type': 'subscribe',
      'id': 'sub_fg_${_msgId++}',
      'uri': 'ssap://com.webos.applicationManager/getForegroundAppInfo',
    });
    _emitLog('SUB -> ssap://com.webos.applicationManager/getForegroundAppInfo');
  }

  void showToast(String message) {
    if (!isConnected) return;
    _sendRaw({
      'type': 'request',
      'id': 'toast_${_msgId++}',
      'uri': 'ssap://system.notifications/createToast',
      'payload': {'message': message},
    });
    _emitLog('SEND -> createToast("$message")');
  }

  void closeApp(String appId) {
    if (!isConnected) return;
    _sendRaw({
      'type': 'request',
      'id': 'close_${_msgId++}',
      'uri': 'ssap://system.launcher/close',
      'payload': {'id': appId},
    });
    _emitLog('SEND -> system.launcher/close($appId)');
  }

  void launchApp(String appId) {
    if (!isConnected) return;
    _sendRaw({
      'type': 'request',
      'id': 'launch_${_msgId++}',
      'uri': 'ssap://system.launcher/launch',
      'payload': {'id': appId},
    });
    _emitLog('SEND -> system.launcher/launch($appId)');
  }

  void _sendRaw(Map<String, dynamic> msg) {
    _socket?.add(jsonEncode(msg));
  }

  void _emitStatus(String status) {
    if (!_statusController.isClosed) _statusController.add(status);
  }

  void _emitLog(String entry) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    if (!_logController.isClosed) _logController.add('[$ts] $entry');
  }

  Future<void> disconnect() async {
    _isRegistered = false;
    await _socket?.close();
    _socket = null;
  }

  void dispose() {
    disconnect();
    _foregroundAppController.close();
    _statusController.close();
    _logController.close();
  }
}
