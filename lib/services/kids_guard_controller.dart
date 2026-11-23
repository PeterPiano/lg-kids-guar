import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'lg_tv_scanner.dart';
import 'lg_webos_service.dart';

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
  static const String defaultLockMessage =
      'Bạn đã xem hết giờ, vui lòng tắt tivi nghỉ ngơi.';

  final LgWebOsService tvService = LgWebOsService();

  String tvIp = '';
  int tvPort = 3001;
  bool useSecureWss = true;
  bool autoReconnect = true;
  bool resetTimerOnDisconnect = true;
  bool _hasPairedOnce = false;
  bool _userDisconnectedManually = false;
  bool _isConnecting = false;
  int _consecutiveFailures = 0;
  bool isInitialized = false;

  String connectionStatus = 'Chưa kết nối Tivi LG';
  String currentForegroundApp = '';

  bool isScanning = false;
  String scanMessage = '';
  List<DiscoveredLgTv> discoveredTvs = [];

  int limitMinutes = 60;
  int remainingSeconds = 0;
  bool isLocked = false;
  String _parentPin = '1234';
  String customLockMessage = defaultLockMessage;

  bool warnAt5Min = true;
  bool warnAt1Min = true;
  bool _sent5MinToast = false;
  bool _sent1MinToast = false;
  DateTime _lastKickTime = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastAlertTime = DateTime.fromMillisecondsSinceEpoch(0);

  final List<String> logs = [];

  final List<GuardedApp> apps = [
    GuardedApp(id: 'youtube.leanback.v4', name: 'YouTube', guarded: true),
    GuardedApp(id: 'youtube.kids.leanback', name: 'YouTube Kids', guarded: false),
    GuardedApp(id: 'netflix', name: 'Netflix', guarded: false),
    GuardedApp(id: 'com.fptplay.app', name: 'FPT Play', guarded: false),
  ];

  Timer? _tickTimer;
  Timer? _reconnectTimer;
  Timer? _lockEnforceTimer;
  StreamSubscription<String>? _fgSub;
  StreamSubscription<String>? _statusSub;
  StreamSubscription<String>? _logSub;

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
        prefs.getBool('reset_timer_on_disconnect') ?? true;
    _hasPairedOnce = (prefs.getBool('has_paired_once') ?? false) ||
        await tvService.hasSavedClientKey();
    limitMinutes = prefs.getInt('limit_minutes') ?? 60;
    isLocked = prefs.getBool('is_locked') ?? false;
    remainingSeconds = resetTimerOnDisconnect
        ? 0
        : (prefs.getInt('remaining_seconds') ?? (limitMinutes * 60));
    if (resetTimerOnDisconnect) {
      isLocked = false;
    }
    _parentPin = prefs.getString('parent_pin') ?? '1234';
    final savedMsg = prefs.getString('custom_lock_message')?.trim() ?? '';
    customLockMessage = savedMsg.isNotEmpty ? savedMsg : defaultLockMessage;
    isInitialized = true;

    _statusSub = tvService.statusStream.listen((status) async {
      connectionStatus = status;
      if (tvService.isConnected) {
        _consecutiveFailures = 0;
        if (!_hasPairedOnce) {
          _hasPairedOnce = true;
          final p = await SharedPreferences.getInstance();
          await p.setBool('has_paired_once', true);
        }
      } else if (resetTimerOnDisconnect &&
          status.contains('Đã ngắt kết nối')) {
        await resetTimerToZero();
      }
      notifyListeners();
    });

    _logSub = tvService.logStream.listen((entry) {
      logs.insert(0, entry);
      if (logs.length > 60) logs.removeLast();
      notifyListeners();
    });

    _fgSub = tvService.foregroundAppStream.listen(_onForegroundAppChanged);
    _startTicker();
    _startAutoReconnectLoop();
    _startLockEnforceLoop();
    notifyListeners();

    if (autoReconnect && _hasPairedOnce) {
      _autoConnectOrRediscover();
    }
  }

  bool get isConnected => tvService.isConnected;

  Future<void> setResetTimerOnDisconnect(bool value) async {
    resetTimerOnDisconnect = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('reset_timer_on_disconnect', value);
    if (value && !isConnected) {
      await resetTimerToZero();
    }
    notifyListeners();
  }

  Future<void> resetTimerToZero() async {
    remainingSeconds = 0;
    isLocked = false;
    _sent5MinToast = false;
    _sent1MinToast = false;
    currentForegroundApp = isConnected ? currentForegroundApp : '';
    await _persistState();
    notifyListeners();
  }

  bool isAppGuarded(String appId) {
    final lower = appId.toLowerCase();
    if (lower.isEmpty) return false;
    for (final a in apps) {
      if (!a.guarded) continue;
      if (a.id.toLowerCase() == lower) return true;
      if (a.id == 'youtube.leanback.v4' &&
          lower.contains('youtube') &&
          !lower.contains('kids')) {
        return true;
      }
      if (a.id == 'youtube.kids.leanback' &&
          lower.contains('youtube') &&
          lower.contains('kids')) {
        return true;
      }
    }
    return false;
  }

  void _startLockEnforceLoop() {
    _lockEnforceTimer?.cancel();
    _lockEnforceTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!isConnected || !isLocked) return;
      tvService.pollForegroundApp();
    });
  }

  void _startAutoReconnectLoop() {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!autoReconnect ||
          !_hasPairedOnce ||
          _userDisconnectedManually ||
          isConnected ||
          _isConnecting ||
          isScanning) {
        return;
      }
      _autoConnectOrRediscover();
    });
  }

  Future<void> _autoConnectOrRediscover() async {
    if (_isConnecting || isConnected || isScanning) return;
    _isConnecting = true;
    try {
      if (tvIp.trim().isNotEmpty) {
        await WakelockPlus.enable();
        try {
          await tvService.connect(
            ip: tvIp.trim(),
            port: useSecureWss ? 3001 : 3000,
            useSecureWss: useSecureWss,
            timeoutSeconds: 3,
          );
          return;
        } catch (_) {
          _consecutiveFailures++;
        }
      }

      if (_consecutiveFailures == 1 || _consecutiveFailures % 3 == 0) {
        connectionStatus =
            'IP cũ không phản hồi, đang tự tìm IP mới của Tivi LG...';
        notifyListeners();
        final found = await LgTvScanner.scan();
        if (found.isNotEmpty) {
          discoveredTvs = found;
          final tv = found.first;
          tvIp = tv.ip;
          tvPort = tv.port;
          useSecureWss = tv.useSecureWss;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('tv_ip', tvIp);
          await prefs.setInt('tv_port', tvPort);
          await prefs.setBool('tv_wss', useSecureWss);
          notifyListeners();

          await tvService.connect(
            ip: tvIp,
            port: tvPort,
            useSecureWss: useSecureWss,
            timeoutSeconds: 5,
          );
        }
      }
    } catch (_) {
    } finally {
      _isConnecting = false;
      notifyListeners();
    }
  }

  Future<void> setAutoReconnect(bool value) async {
    autoReconnect = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('auto_reconnect', value);
    notifyListeners();
  }

  Future<bool> updateCustomLockMessage(String message) async {
    final cleaned = message.trim();
    if (cleaned.isEmpty) return false;
    customLockMessage = cleaned;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('custom_lock_message', customLockMessage);
    notifyListeners();
    return true;
  }

  Future<void> resetCustomLockMessage() async {
    customLockMessage = defaultLockMessage;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('custom_lock_message', customLockMessage);
    notifyListeners();
  }

  void testCustomMessageOnTv() {
    if (!isConnected) return;
    tvService.showAlert(message: customLockMessage, buttonLabel: 'Đóng');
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
    _userDisconnectedManually = false;
    _isConnecting = true;
    _consecutiveFailures = 0;
    tvIp = ip.trim();
    tvPort = port;
    useSecureWss = secureWss;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('tv_ip', tvIp);
    await prefs.setInt('tv_port', tvPort);
    await prefs.setBool('tv_wss', useSecureWss);
    await WakelockPlus.enable();
    try {
      await tvService.connect(
        ip: tvIp,
        port: tvPort,
        useSecureWss: useSecureWss,
      );
    } finally {
      _isConnecting = false;
      notifyListeners();
    }
  }

  Future<void> disconnectTv() async {
    _userDisconnectedManually = true;
    await tvService.disconnect();
    await WakelockPlus.disable();
    if (resetTimerOnDisconnect) {
      await resetTimerToZero();
    }
    notifyListeners();
  }

  void _onForegroundAppChanged(String appId) {
    currentForegroundApp = appId;
    if (isLocked && isAppGuarded(appId)) {
      _enforceLockOnTv(appId, isRetry: true);
    }
    notifyListeners();
  }

  void _startTicker() {
    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!isConnected || isLocked) return;
      if (!isAppGuarded(currentForegroundApp)) return;

      if (remainingSeconds > 0) {
        remainingSeconds--;
        if (warnAt5Min && remainingSeconds == 300 && !_sent5MinToast) {
          _sent5MinToast = true;
          tvService.showToast('Còn 5 phút nữa sẽ hết giờ xem YouTube nhé!');
        }
        if (warnAt1Min && remainingSeconds == 60 && !_sent1MinToast) {
          _sent1MinToast = true;
          tvService.showToast('Còn 1 phút nữa sẽ hết giờ xem YouTube!');
        }
        if (remainingSeconds == 0) {
          _lockNow();
        }
        if (remainingSeconds % 10 == 0) {
          _persistState();
        }
        notifyListeners();
      }
    });
  }

  void _lockNow() {
    isLocked = true;
    _persistState();
    _enforceLockOnTv(currentForegroundApp, isRetry: false);
    notifyListeners();
  }

  void _enforceLockOnTv(String appId, {required bool isRetry}) {
    final now = DateTime.now();
    if (isRetry && now.difference(_lastKickTime).inMilliseconds < 4000) {
      return;
    }
    _lastKickTime = now;

    final targetId = appId.isNotEmpty ? appId : 'youtube.leanback.v4';
    tvService.forceKickOutOfApp(targetId);
    currentForegroundApp = 'com.webos.app.home';

    final msg = customLockMessage.trim().isNotEmpty
        ? customLockMessage.trim()
        : defaultLockMessage;

    // Chi hien dung 1 hop thoai gon gang giua man hinh (khong hien kem toast goc tren, khong chong lop)
    if (!isRetry || now.difference(_lastAlertTime).inSeconds >= 8) {
      _lastAlertTime = now;
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        if (isConnected) {
          tvService.showAlert(message: msg, buttonLabel: 'Đóng');
        }
      });
    }
  }

  bool verifyPin(String inputPin) => inputPin.trim() == _parentPin;

  Future<bool> unlockWithPin(String pin, {int addMinutes = 0}) async {
    if (!verifyPin(pin)) return false;
    isLocked = false;
    if (addMinutes > 0) {
      remainingSeconds = addMinutes * 60;
      _sent5MinToast = false;
      _sent1MinToast = false;
    } else if (remainingSeconds <= 0) {
      remainingSeconds = limitMinutes * 60;
      _sent5MinToast = false;
      _sent1MinToast = false;
    }
    await _persistState();
    tvService.closeActiveAlert();
    tvService.showToast('Bố mẹ đã mở khóa YouTube.');
    notifyListeners();
    return true;
  }

  Future<bool> lockManuallyWithPin(String pin) async {
    if (!verifyPin(pin)) return false;
    _lockNow();
    return true;
  }

  Future<bool> updateLimitMinutes(String pin, int minutes) async {
    if (!verifyPin(pin) || minutes < 1 || minutes > 600) return false;
    limitMinutes = minutes;
    remainingSeconds = minutes * 60;
    isLocked = false;
    _sent5MinToast = false;
    _sent1MinToast = false;
    await _persistState();
    tvService.closeActiveAlert();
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
    notifyListeners();
  }

  Future<void> _persistState() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('limit_minutes', limitMinutes);
    await prefs.setInt('remaining_seconds', remainingSeconds);
    await prefs.setBool('is_locked', isLocked);
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _reconnectTimer?.cancel();
    _lockEnforceTimer?.cancel();
    _fgSub?.cancel();
    _statusSub?.cancel();
    _logSub?.cancel();
    tvService.dispose();
    super.dispose();
  }
}
