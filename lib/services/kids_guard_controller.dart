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
  final LgWebOsService tvService = LgWebOsService();

  String tvIp = '192.168.1.105';
  int tvPort = 3000;
  bool useSecureWss = false;
  String connectionStatus = 'Chưa kết nối Tivi LG';
  String currentForegroundApp = '';

  bool isScanning = false;
  String scanMessage = '';
  List<DiscoveredLgTv> discoveredTvs = [];

  int limitMinutes = 60;
  int remainingSeconds = 60 * 60;
  bool isLocked = false;
  String _parentPin = '1234';

  bool warnAt5Min = true;
  bool warnAt1Min = true;
  bool _sent5MinToast = false;
  bool _sent1MinToast = false;

  final List<String> logs = [];

  final List<GuardedApp> apps = [
    GuardedApp(id: 'youtube.leanback.v4', name: 'YouTube', guarded: true),
    GuardedApp(id: 'youtube.kids.leanback', name: 'YouTube Kids', guarded: false),
    GuardedApp(id: 'netflix', name: 'Netflix', guarded: false),
    GuardedApp(id: 'com.fptplay.app', name: 'FPT Play', guarded: false),
  ];

  Timer? _tickTimer;
  StreamSubscription<String>? _fgSub;
  StreamSubscription<String>? _statusSub;
  StreamSubscription<String>? _logSub;

  KidsGuardController() {
    _init();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    tvIp = prefs.getString('tv_ip') ?? tvIp;
    tvPort = prefs.getInt('tv_port') ?? tvPort;
    useSecureWss = prefs.getBool('tv_wss') ?? false;
    limitMinutes = prefs.getInt('limit_minutes') ?? 60;
    remainingSeconds = prefs.getInt('remaining_seconds') ?? (limitMinutes * 60);
    isLocked = prefs.getBool('is_locked') ?? false;
    _parentPin = prefs.getString('parent_pin') ?? '1234';

    _statusSub = tvService.statusStream.listen((status) {
      connectionStatus = status;
      notifyListeners();
    });

    _logSub = tvService.logStream.listen((entry) {
      logs.insert(0, entry);
      if (logs.length > 60) logs.removeLast();
      notifyListeners();
    });

    _fgSub = tvService.foregroundAppStream.listen(_onForegroundAppChanged);
    _startTicker();
    notifyListeners();
  }

  bool get isConnected => tvService.isConnected;

  bool isAppGuarded(String appId) {
    return apps.any((a) => a.guarded && a.id == appId);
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
        scanMessage = 'Tìm thấy ${results.length} Tivi LG — chạm vào Tivi bên dưới để kết nối.';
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('tv_ip', tvIp);
    await prefs.setInt('tv_port', tvPort);
    await prefs.setBool('tv_wss', useSecureWss);
    await WakelockPlus.enable();
    await tvService.connect(ip: tvIp, port: tvPort, useSecureWss: useSecureWss);
    notifyListeners();
  }

  Future<void> disconnectTv() async {
    await tvService.disconnect();
    await WakelockPlus.disable();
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
          tvService.showToast('Còn 5 phút nữa sẽ khóa YouTube nhé!');
        }
        if (warnAt1Min && remainingSeconds == 60 && !_sent1MinToast) {
          _sent1MinToast = true;
          tvService.showToast('Còn 1 phút nữa sẽ khóa YouTube!');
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
    final targetId = appId.isNotEmpty ? appId : 'youtube.leanback.v4';
    tvService.showToast(
      isRetry
          ? 'Ứng dụng đang bị khóa! Hãy nhờ bố mẹ nhập mật khẩu.'
          : 'Đã hết giờ xem! Ứng dụng đã bị khóa.',
    );
    tvService.closeApp(targetId);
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
    tvService.showToast('Bố mẹ đã mở khóa ứng dụng.');
    notifyListeners();
    return true;
  }

  Future<bool> lockManuallyWithPin(String pin) async {
    if (!verifyPin(pin)) return false;
    _lockNow();
    return true;
  }

  Future<bool> updateLimitMinutes(String pin, int minutes) async {
    if (!verifyPin(pin) || minutes < 1) return false;
    limitMinutes = minutes;
    remainingSeconds = minutes * 60;
    isLocked = false;
    _sent5MinToast = false;
    _sent1MinToast = false;
    await _persistState();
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
    _fgSub?.cancel();
    _statusSub?.cancel();
    _logSub?.cancel();
    tvService.dispose();
    super.dispose();
  }
}
