import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'background_guard_service.dart';
import 'cloud_relay_service.dart';
import 'lg_tv_scanner.dart';

class GuardedApp {
  final String id;
  final String name;
  bool guarded;

  GuardedApp({
    required this.id,
    required this.name,
    this.guarded = false,
  });
}

class KidsGuardController extends ChangeNotifier {
  static const String defaultLockMessage = kDefaultLockMessage;
  static const String defaultPeriodicReminderMessage =
      kDefaultPeriodicReminderMessage;

  final FlutterBackgroundService _bgService = FlutterBackgroundService();

  // 'local' (Wi-Fi noi bo), 'hub' (Tram tai nha), 'remote' (Dieu khien tu xa 4G/5G)
  String appMode = 'local';
  String firebaseUrl = '';
  String roomCode = '';
  String roomSecret = '';
  String cloudSyncStatus = 'Chưa bật đồng bộ từ xa';
  int? remoteHubLastSeenMs;

  String tvIp = '';
  int tvPort = 3001;
  bool useSecureWss = true;
  bool autoReconnect = true;
  bool resetTimerOnDisconnect = false;
  bool isInitialized = false;

  bool isConnected = false;
  String connectionStatus = 'Chưa kết nối Tivi LG';
  String currentForegroundApp = '';

  bool isScanning = false;
  String scanMessage = '';
  List<DiscoveredLgTv> discoveredTvs = [];

  int limitMinutes = 60;
  int remainingSeconds = 60 * 60;
  bool isLocked = false;
  String _parentPin = '1234';
  String customLockMessage = defaultLockMessage;

  bool periodicReminderEnabled = true;
  int periodicReminderMinutes = 15;
  String periodicReminderMessage = defaultPeriodicReminderMessage;

  List<String> logs = [];

  final List<GuardedApp> apps = [
    GuardedApp(id: 'youtube.leanback.v4', name: 'YouTube', guarded: true),
    GuardedApp(id: 'youtube.kids.leanback', name: 'YouTube Kids', guarded: false),
    GuardedApp(id: 'netflix', name: 'Netflix', guarded: false),
    GuardedApp(id: 'com.fptplay.app', name: 'FPT Play', guarded: false),
  ];

  StreamSubscription<Map<String, dynamic>?>? _stateSub;
  Timer? _remotePollTimer;
  bool _isPollingRemote = false;

  KidsGuardController() {
    _init();
  }

  bool get isRemoteMode => appMode == 'remote';
  bool get isHubMode => appMode == 'hub';

  bool get isRemoteHubOnline {
    if (remoteHubLastSeenMs == null) return false;
    final diffSec =
        (DateTime.now().millisecondsSinceEpoch - remoteHubLastSeenMs!) ~/ 1000;
    return diffSec <= 20;
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    appMode = prefs.getString('app_mode') ?? 'local';
    firebaseUrl = prefs.getString('firebase_url') ?? '';
    roomCode = prefs.getString('room_code') ?? '';
    roomSecret = prefs.getString('room_secret') ?? '';

    tvIp = prefs.getString('tv_ip') ?? '';
    tvPort = prefs.getInt('tv_port') ?? 3001;
    useSecureWss = prefs.getBool('tv_wss') ?? true;
    autoReconnect = prefs.getBool('auto_reconnect') ?? true;
    resetTimerOnDisconnect =
        prefs.getBool('reset_timer_on_disconnect') ?? false;
    limitMinutes = prefs.getInt('limit_minutes') ?? 60;
    remainingSeconds =
        prefs.getInt('remaining_seconds') ?? (limitMinutes * 60);
    isLocked = prefs.getBool('is_locked') ?? false;
    _parentPin = prefs.getString('parent_pin') ?? '1234';
    final savedMsg = prefs.getString('custom_lock_message')?.trim() ?? '';
    customLockMessage = savedMsg.isNotEmpty ? savedMsg : defaultLockMessage;

    periodicReminderEnabled =
        prefs.getBool('periodic_reminder_enabled') ?? true;
    periodicReminderMinutes = prefs.getInt('periodic_reminder_minutes') ?? 15;
    final savedReminderMsg =
        prefs.getString('periodic_reminder_message')?.trim() ?? '';
    periodicReminderMessage = savedReminderMsg.isNotEmpty
        ? savedReminderMsg
        : defaultPeriodicReminderMessage;

    final savedGuarded = prefs.getStringList('guarded_app_ids');
    if (savedGuarded != null) {
      for (final app in apps) {
        app.guarded = savedGuarded.contains(app.id);
      }
    }

    isInitialized = true;
    notifyListeners();

    if (!await _bgService.isRunning()) {
      await _bgService.startService();
    }

    _stateSub = _bgService.on('state').listen((data) {
      if (data == null) return;
      appMode = data['appMode'] as String? ?? appMode;
      firebaseUrl = data['firebaseUrl'] as String? ?? firebaseUrl;
      roomCode = data['roomCode'] as String? ?? roomCode;
      roomSecret = data['roomSecret'] as String? ?? roomSecret;

      if (appMode != 'remote') {
        cloudSyncStatus =
            data['cloudSyncStatus'] as String? ?? cloudSyncStatus;
        tvIp = data['tvIp'] as String? ?? tvIp;
        tvPort = data['tvPort'] as int? ?? tvPort;
        useSecureWss = data['useSecureWss'] as bool? ?? useSecureWss;
        autoReconnect = data['autoReconnect'] as bool? ?? autoReconnect;
        resetTimerOnDisconnect =
            data['resetTimerOnDisconnect'] as bool? ?? resetTimerOnDisconnect;
        isConnected = data['isConnected'] as bool? ?? isConnected;
        connectionStatus =
            data['connectionStatus'] as String? ?? connectionStatus;
        currentForegroundApp =
            data['currentForegroundApp'] as String? ?? currentForegroundApp;
        limitMinutes = data['limitMinutes'] as int? ?? limitMinutes;
        remainingSeconds = data['remainingSeconds'] as int? ?? remainingSeconds;
        isLocked = data['isLocked'] as bool? ?? isLocked;
        customLockMessage =
            data['customLockMessage'] as String? ?? customLockMessage;
        periodicReminderEnabled =
            data['periodicReminderEnabled'] as bool? ?? periodicReminderEnabled;
        periodicReminderMinutes =
            data['periodicReminderMinutes'] as int? ?? periodicReminderMinutes;
        periodicReminderMessage =
            data['periodicReminderMessage'] as String? ??
                periodicReminderMessage;

        final gIds = (data['guardedIds'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList();
        if (gIds != null) {
          for (final app in apps) {
            app.guarded = gIds.contains(app.id);
          }
        }

        final rawLogs = (data['logs'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList();
        if (rawLogs != null) {
          logs = rawLogs;
        }
      }
      notifyListeners();
    });

    _startRemotePollLoop();

    _bgService.invoke('requestState');
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      _bgService.invoke('requestState');
    });
  }

  void _startRemotePollLoop() {
    _remotePollTimer?.cancel();
    _remotePollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!isRemoteMode || _isPollingRemote) return;
      await refreshRemoteStateNow();
    });
  }

  Future<void> refreshRemoteStateNow() async {
    if (!isRemoteMode || _isPollingRemote) return;
    final roomPath = CloudRelayService.buildRoomPath(roomCode, roomSecret);
    if (firebaseUrl.trim().isEmpty || roomPath.isEmpty) {
      cloudSyncStatus = 'Hãy nhập Link Firebase và Mã phòng gia đình.';
      notifyListeners();
      return;
    }

    _isPollingRemote = true;
    try {
      final data = await CloudRelayService.fetchHubState(
        dbUrl: firebaseUrl,
        roomPath: roomPath,
      );
      if (data == null) {
        isConnected = false;
        cloudSyncStatus = 'Chưa nhận thấy Trạm tại nhà trên phòng "$roomCode"';
        connectionStatus = 'Chờ máy Trạm tại nhà bật đồng bộ';
      } else {
        remoteHubLastSeenMs = data['updatedAtMs'] as int?;
        final hubOnline = isRemoteHubOnline;
        tvIp = data['tvIp'] as String? ?? tvIp;
        isConnected = hubOnline && (data['isConnected'] as bool? ?? false);
        connectionStatus = hubOnline
            ? (data['connectionStatus'] as String? ?? 'Đã kết nối qua Cloud')
            : 'Trạm tại nhà đang ngoại tuyến';
        currentForegroundApp = data['currentForegroundApp'] as String? ?? '';
        limitMinutes = data['limitMinutes'] as int? ?? limitMinutes;
        remainingSeconds = data['remainingSeconds'] as int? ?? remainingSeconds;
        isLocked = data['isLocked'] as bool? ?? isLocked;
        customLockMessage =
            data['customLockMessage'] as String? ?? customLockMessage;
        periodicReminderEnabled =
            data['periodicReminderEnabled'] as bool? ?? periodicReminderEnabled;
        periodicReminderMinutes =
            data['periodicReminderMinutes'] as int? ?? periodicReminderMinutes;
        periodicReminderMessage =
            data['periodicReminderMessage'] as String? ??
                periodicReminderMessage;

        final gIds = (data['guardedIds'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList();
        if (gIds != null) {
          for (final app in apps) {
            app.guarded = gIds.contains(app.id);
          }
        }

        cloudSyncStatus = hubOnline
            ? 'Đang kết nối từ xa qua Cloud (Phòng: $roomCode)'
            : 'Trạm tại nhà tạm mất mạng';
      }
      notifyListeners();
    } finally {
      _isPollingRemote = false;
    }
  }

  Future<bool> saveCloudConfig({
    required String mode,
    required String url,
    required String room,
    required String secret,
  }) async {
    final normalized = CloudRelayService.normalizeDbUrl(url);
    if (mode != 'local' && (normalized.isEmpty || room.trim().isEmpty)) {
      return false;
    }
    appMode = mode;
    firebaseUrl = normalized;
    roomCode = room.trim();
    roomSecret = secret.trim();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_mode', appMode);
    await prefs.setString('firebase_url', firebaseUrl);
    await prefs.setString('room_code', roomCode);
    await prefs.setString('room_secret', roomSecret);

    _bgService.invoke('setCloudConfig', {
      'appMode': appMode,
      'firebaseUrl': firebaseUrl,
      'roomCode': roomCode,
      'roomSecret': roomSecret,
    });

    if (isRemoteMode) {
      await refreshRemoteStateNow();
    }
    notifyListeners();
    return true;
  }

  Future<void> _dispatchAction(
    String action, [
    Map<String, dynamic>? payload,
  ]) async {
    if (isRemoteMode) {
      final roomPath = CloudRelayService.buildRoomPath(roomCode, roomSecret);
      final ok = await CloudRelayService.sendRemoteCommand(
        dbUrl: firebaseUrl,
        roomPath: roomPath,
        action: action,
        payload: payload,
      );
      logs.insert(
        0,
        ok
            ? '[REMOTE -> CLOUD] Đã gửi lệnh: $action'
            : '[REMOTE ERR] Gửi lệnh $action thất bại',
      );
      if (logs.length > 60) logs.removeLast();
      notifyListeners();
      Future<void>.delayed(const Duration(seconds: 2), refreshRemoteStateNow);
    } else {
      _bgService.invoke(action, payload);
    }
  }

  Future<void> setAutoReconnect(bool value) async {
    autoReconnect = value;
    _bgService.invoke('setAutoReconnect', {'value': value});
    notifyListeners();
  }

  Future<void> setResetTimerOnDisconnect(bool value) async {
    resetTimerOnDisconnect = value;
    _bgService.invoke('setResetOnDisconnect', {'value': value});
    notifyListeners();
  }

  Future<void> resetTimerToZero() async {
    remainingSeconds = 0;
    isLocked = false;
    await _dispatchAction('resetToZero');
    notifyListeners();
  }

  Future<bool> updateCustomLockMessage(String message) async {
    final cleaned = message.trim();
    if (cleaned.isEmpty) return false;
    customLockMessage = cleaned;
    await _dispatchAction('setCustomMessage', {'message': cleaned});
    notifyListeners();
    return true;
  }

  Future<void> resetCustomLockMessage() async {
    customLockMessage = defaultLockMessage;
    await _dispatchAction('setCustomMessage', {'message': defaultLockMessage});
    notifyListeners();
  }

  void testCustomMessageOnTv() {
    if (!isConnected) return;
    _dispatchAction('testMessage');
  }

  Future<void> setPeriodicReminderEnabled(bool value) async {
    periodicReminderEnabled = value;
    await _dispatchAction('setPeriodicReminder', {'enabled': value});
    notifyListeners();
  }

  Future<bool> updatePeriodicReminder({
    required int minutes,
    required String message,
  }) async {
    final cleaned = message.trim();
    if (minutes < 1 || minutes > 180 || cleaned.isEmpty) return false;
    periodicReminderMinutes = minutes;
    periodicReminderMessage = cleaned;
    await _dispatchAction('setPeriodicReminder', {
      'minutes': minutes,
      'message': cleaned,
    });
    notifyListeners();
    return true;
  }

  Future<void> resetPeriodicReminder() async {
    periodicReminderMinutes = 15;
    periodicReminderMessage = defaultPeriodicReminderMessage;
    await _dispatchAction('setPeriodicReminder', {
      'minutes': 15,
      'message': defaultPeriodicReminderMessage,
    });
    notifyListeners();
  }

  void testPeriodicReminderOnTv() {
    if (!isConnected) return;
    _dispatchAction('testPeriodicReminder');
  }

  Future<void> scanForTvs() async {
    if (isScanning || isRemoteMode) return;
    isScanning = true;
    discoveredTvs = [];
    scanMessage = 'Đang quét Tivi LG trong mạng Wi-Fi...';
    notifyListeners();

    try {
      final results = await LgTvScanner.scan(
        onProgress: (msg) {
          scanMessage = msg;
          notifyListeners();
        },
      );
      discoveredTvs = results;
      if (results.isEmpty) {
        scanMessage =
            'Không tìm thấy Tivi LG. Hãy kiểm tra Tivi đã bật nguồn, chung Wi-Fi và đã bật "LG Connect Apps".';
      } else {
        scanMessage =
            'Tìm thấy ${results.length} Tivi LG — chạm vào Tivi bên dưới để kết nối.';
      }
    } catch (e) {
      scanMessage = 'Lỗi khi quét mạng: $e';
    } finally {
      isScanning = false;
      notifyListeners();
    }
  }

  Future<void> connectToTv({
    required String ip,
    required int port,
    required bool secureWss,
  }) async {
    if (isRemoteMode) return;
    tvIp = ip.trim();
    tvPort = port;
    useSecureWss = secureWss;
    if (!await _bgService.isRunning()) {
      await _bgService.startService();
    }
    _bgService.invoke('connect', {
      'ip': tvIp,
      'port': tvPort,
      'secureWss': useSecureWss,
    });
    notifyListeners();
  }

  Future<void> disconnectTv() async {
    _bgService.invoke('disconnect');
    notifyListeners();
  }

  bool verifyPin(String inputPin) => inputPin.trim() == _parentPin;

  Future<bool> unlockWithPin(String pin, {int addMinutes = 0}) async {
    if (!verifyPin(pin)) return false;
    await _dispatchAction('unlock', {'addMinutes': addMinutes});
    return true;
  }

  Future<bool> lockManuallyWithPin(String pin) async {
    if (!verifyPin(pin)) return false;
    await _dispatchAction('lockNow');
    return true;
  }

  Future<bool> updateLimitMinutes(String pin, int minutes) async {
    if (!verifyPin(pin) || minutes < 1 || minutes > 600) return false;
    limitMinutes = minutes;
    remainingSeconds = minutes * 60;
    isLocked = false;
    await _dispatchAction('setLimit', {'minutes': minutes});
    notifyListeners();
    return true;
  }

  Future<bool> changePin(String oldPin, String newPin) async {
    if (!verifyPin(oldPin) || newPin.trim().length < 4) return false;
    _parentPin = newPin.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('parent_pin', _parentPin);
    notifyListeners();
    return true;
  }

  void toggleAppGuard(String appId, bool guarded) {
    for (final app in apps) {
      if (app.id == appId) {
        app.guarded = guarded;
        break;
      }
    }
    final ids = apps.where((a) => a.guarded).map((a) => a.id).toList();
    _dispatchAction('setGuardedIds', {'ids': ids});
    notifyListeners();
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _remotePollTimer?.cancel();
    super.dispose();
  }
}
