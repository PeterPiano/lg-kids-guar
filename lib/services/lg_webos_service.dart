import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// Client ket noi truc tiep LG webOS TV qua giao thuc SSAP WebSocket
/// Ho tro wss://<ip>:3001 (webOS 2022+) va ws://<ip>:3000
/// Ho tro Pointer Input Socket (phim HOME / EXIT) va createAlert / closeAlert gon gang
class LgWebOsService {
  WebSocket? _socket;
  WebSocket? _pointerSocket;
  int _msgId = 1;
  bool _isRegistered = false;
  String? _clientKey;
  String? _activeAlertId;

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
    await prefs.reload();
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
    await prefs.reload();
    _clientKey =
        prefs.getString('$_keyPrefix$ip') ?? prefs.getString(_lastKeyPref);

    final scheme = useSecureWss ? 'wss' : 'ws';
    final uri = '$scheme://$ip:$port';
    _emitStatus('Đang kết nối $ip...');
    _emitLog(
        'CONNECT -> $uri (hasKey=${_clientKey != null && _clientKey!.isNotEmpty})');

    try {
      if (useSecureWss) {
        final httpClient = HttpClient()
          ..badCertificateCallback =
              (X509Certificate cert, String host, int p) => true;
        _socket = await WebSocket.connect(uri, customClient: httpClient)
            .timeout(Duration(seconds: timeoutSeconds));
      } else {
        _socket = await WebSocket.connect(uri)
            .timeout(Duration(seconds: timeoutSeconds));
      }

      // Ping dinh ky 15s de phat hien ket noi bi treo (zombie socket) khi tat man hinh / dong app
      _socket!.pingInterval = const Duration(seconds: 15);

      _socket!.listen(
        (raw) => _handleMessage(raw, ip),
        onError: (err) {
          _emitStatus('Lỗi kết nối: $err');
          _emitLog('ERROR <- $err');
          disconnect();
        },
        onDone: () {
          _isRegistered = false;
          _socket = null;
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
          'CONTROL_INPUT_MEDIA_PLAYBACK',
          'CONTROL_INPUT_TV',
          'CONTROL_MOUSE_AND_KEYBOARD',
          'READ_INSTALLED_APPS',
          'READ_RUNNING_APPS',
          'WRITE_NOTIFICATION_TOAST',
          'WRITE_NOTIFICATION_ALERT',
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
        _requestPointerSocket();
      } else if (type == 'response') {
        if (payload['pairingType'] == 'PROMPT') {
          _emitStatus('Đang chờ bấm Chấp nhận trên màn hình Tivi LG...');
        }
        if (payload.containsKey('alertId')) {
          final id = payload['alertId'] as String?;
          if (id != null && id.isNotEmpty) {
            _activeAlertId = id;
          }
        }
        if (payload.containsKey('appId')) {
          final appId = payload['appId'] as String? ?? '';
          _foregroundAppController.add(appId);
          _emitLog('RECV <- foregroundApp: $appId');
        }
        if (payload.containsKey('socketPath')) {
          final socketPath = payload['socketPath'] as String? ?? '';
          if (socketPath.isNotEmpty) {
            _connectPointerSocket(socketPath);
          }
        }
      } else if (type == 'error') {
        _emitLog('ERROR <- ${data['error']}');
      }
    } catch (e) {
      _emitLog('PARSE_ERR <- $e');
    }
  }

  void _requestPointerSocket() {
    if (!isConnected) return;
    _sendRaw({
      'type': 'request',
      'id': 'ptr_${_msgId++}',
      'uri': 'ssap://com.webos.service.networkinput/getPointerInputSocket',
    });
    _emitLog('REQ -> getPointerInputSocket');
  }

  Future<void> _connectPointerSocket(String socketPath) async {
    try {
      await _pointerSocket?.close();
      if (socketPath.startsWith('wss://')) {
        final httpClient = HttpClient()
          ..badCertificateCallback =
              (X509Certificate cert, String host, int p) => true;
        _pointerSocket =
            await WebSocket.connect(socketPath, customClient: httpClient)
                .timeout(const Duration(seconds: 5));
      } else {
        _pointerSocket = await WebSocket.connect(socketPath)
            .timeout(const Duration(seconds: 5));
      }
      _pointerSocket!.pingInterval = const Duration(seconds: 20);
      _pointerSocket!.listen(
        (_) {},
        onError: (_) => _pointerSocket = null,
        onDone: () => _pointerSocket = null,
      );
      _emitLog('PTR -> Đã kết nối kênh phím điều khiển Remote');
    } catch (e) {
      _emitLog('PTR_ERR -> $e');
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

  void pollForegroundApp() {
    if (!isConnected) return;
    _sendRaw({
      'type': 'request',
      'id': 'poll_fg_${_msgId++}',
      'uri': 'ssap://com.webos.applicationManager/getForegroundAppInfo',
    });
  }

  void sendRemoteButton(String buttonName) {
    if (_pointerSocket == null) {
      _requestPointerSocket();
      return;
    }
    try {
      _pointerSocket!.add('type:button\nname:$buttonName\n\n');
      _emitLog('BTN -> $buttonName');
    } catch (_) {
      _pointerSocket = null;
      _requestPointerSocket();
    }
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

  void closeActiveAlert() {
    if (!isConnected || _activeAlertId == null) return;
    final idToClose = _activeAlertId;
    _activeAlertId = null;
    _sendRaw({
      'type': 'request',
      'id': 'close_alert_${_msgId++}',
      'uri': 'ssap://system.notifications/closeAlert',
      'payload': {'alertId': idToClose},
    });
  }

  /// Hien dung 1 hop thoai thong bao gon gang giua man hinh Tivi (tu dong dong hop thoai cu neu co)
  void showAlert({required String message, String buttonLabel = 'Đóng'}) {
    if (!isConnected) return;
    closeActiveAlert();
    _sendRaw({
      'type': 'request',
      'id': 'alert_${_msgId++}',
      'uri': 'ssap://system.notifications/createAlert',
      'payload': {
        'message': message,
        'modal': true,
        'type': 'confirm',
        'buttons': [
          {'label': buttonLabel, 'focus': true},
        ],
      },
    });
    _emitLog('SEND -> createAlert("$message")');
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

  void pauseAndStopMedia() {
    if (!isConnected) return;
    _sendRaw({
      'type': 'request',
      'id': 'pause_${_msgId++}',
      'uri': 'ssap://media.controls/pause',
    });
    _sendRaw({
      'type': 'request',
      'id': 'stop_${_msgId++}',
      'uri': 'ssap://media.controls/stop',
    });
  }

  /// Thoat ung dung YouTube ve man hinh chinh (KHONG tat Tivi)
  void forceKickOutOfApp(String appId) {
    if (!isConnected) return;
    pauseAndStopMedia();
    sendRemoteButton('HOME');
    closeApp(appId);
    launchApp('com.webos.app.home');
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      if (isConnected) {
        sendRemoteButton('EXIT');
      }
    });
    _emitLog('KICK -> Thoát $appId về Home (STOP + HOME + EXIT)');
  }

  void _sendRaw(Map<String, dynamic> msg) {
    try {
      _socket?.add(jsonEncode(msg));
    } catch (e) {
      _emitLog('SEND_ERR -> $e');
      _isRegistered = false;
      _emitStatus('Đã ngắt kết nối Tivi');
      disconnect();
    }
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
    _activeAlertId = null;
    try {
      await _pointerSocket?.close();
    } catch (_) {}
    _pointerSocket = null;
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;
  }

  void dispose() {
    disconnect();
    _foregroundAppController.close();
    _statusController.close();
    _logController.close();
  }
}
