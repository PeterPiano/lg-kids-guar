import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'background_guard_service.dart';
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

  final FlutterBackgroundService _bgService = FlutterBackgroundService();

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

  List<String> logs = [];

  final List<GuardedApp> apps = [
    GuardedApp(id: 'youtube.leanback.v4', name: 'YouTube', guarded: true),
    GuardedApp(id: 'youtube.kids.leanback', name: 'YouTube Kids', guarded: false),
    GuardedApp(id: 'netflix', name: 'Netflix', guarded: false),
    GuardedApp(id: 'com.fptplay.app', name: 'FPT Play', guarded: false),
  ];

  StreamSubscription<Map<String, dynamic>?>? _stateSub;

  KidsGuardController() {
    _init();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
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
      notifyListeners();
    });

    _bgService.invoke('requestState');
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      _bgService.invoke('requestState');
    });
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
    _bgService.invoke('resetToZero');
    notifyListeners();
  }

  Future<bool> updateCustomLockMessage(String message) async {
    final cleaned = message.trim();
    if (cleaned.isEmpty) return false;
    customLockMessage = cleaned;
    _bgService.invoke('setCustomMessage', {'message': cleaned});
    notifyListeners();
    return true;
  }

  Future<void> resetCustomLockMessage() async {
    customLockMessage = defaultLockMessage;
    _bgService.invoke('setCustomMessage', {'message': defaultLockMessage});
    notifyListeners();
  }

  void testCustomMessageOnTv() {
    if (!isConnected) return;
    _bgService.invoke('testMessage');
  }

  Future<void> scanForTvs() async {
    if (isScanning) return;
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
    _bgService.invoke('unlock', {'addMinutes': addMinutes});
    return true;
  }

  Future<bool> lockManuallyWithPin(String pin) async {
    if (!verifyPin(pin)) return false;
    _bgService.invoke('lockNow');
    return true;
  }

  Future<bool> updateLimitMinutes(String pin, int minutes) async {
    if (!verifyPin(pin) || minutes < 1 || minutes > 600) return false;
    limitMinutes = minutes;
    remainingSeconds = minutes * 60;
    isLocked = false;
    _bgService.invoke('setLimit', {'minutes': minutes});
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
    _bgService.invoke('setGuardedIds', {'ids': ids});
    notifyListeners();
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    super.dispose();
  }
}
