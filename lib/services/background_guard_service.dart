import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lg_tv_scanner.dart';
import 'lg_webos_service.dart';

const String kDefaultLockMessage =
    'Bạn đã xem hết giờ, vui lòng tắt tivi nghỉ ngơi.';

Future<void> initializeGuardBackgroundService() async {
  final service = FlutterBackgroundService();
  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: onGuardServiceStart,
      autoStart: true,
      isForegroundMode: true,
      autoStartOnBoot: false,
      initialNotificationTitle: 'LG Kids Guard',
      initialNotificationContent: 'Đang chạy ngầm giám sát Tivi LG',
      foregroundServiceTypes: [AndroidForegroundType.dataSync],
    ),
    iosConfiguration: IosConfiguration(
      autoStart: true,
      onForeground: onGuardServiceStart,
      onBackground: onGuardIosBackground,
    ),
  );
  if (!await service.isRunning()) {
    await service.startService();
  }
}

@pragma('vm:entry-point')
Future<bool> onGuardIosBackground(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  return true;
}

@pragma('vm:entry-point')
void onGuardServiceStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();

  final tvService = LgWebOsService();
  final prefs = await SharedPreferences.getInstance();

  String tvIp = prefs.getString('tv_ip') ?? '';
  int tvPort = prefs.getInt('tv_port') ?? 3001;
  bool useSecureWss = prefs.getBool('tv_wss') ?? true;
  bool autoReconnect = prefs.getBool('auto_reconnect') ?? true;
  bool resetTimerOnDisconnect =
      prefs.getBool('reset_timer_on_disconnect') ?? false;
  bool hasPairedOnce = (prefs.getBool('has_paired_once') ?? false) ||
      await tvService.hasSavedClientKey();

  int limitMinutes = prefs.getInt('limit_minutes') ?? 60;
  int remainingSeconds =
      prefs.getInt('remaining_seconds') ?? (limitMinutes * 60);
  bool isLocked = prefs.getBool('is_locked') ?? false;
  String customLockMessage =
      (prefs.getString('custom_lock_message')?.trim() ?? '').isNotEmpty
          ? prefs.getString('custom_lock_message')!.trim()
          : kDefaultLockMessage;

  List<String> guardedIds =
      prefs.getStringList('guarded_app_ids') ?? ['youtube.leanback.v4'];

  String connectionStatus = 'Chưa kết nối Tivi LG';
  String currentForegroundApp = '';
  bool userDisconnectedManually = false;
  bool isConnecting = false;
  int consecutiveFailures = 0;
  DateTime? disconnectedSince;
  bool sent5MinToast = remainingSeconds <= 300;
  bool sent1MinToast = remainingSeconds <= 60;
  DateTime lastKickTime = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime lastAlertTime = DateTime.fromMillisecondsSinceEpoch(0);
  final List<String> logs = [];

  String formatClock(int totalSec) {
    final safe = totalSec < 0 ? 0 : totalSec;
    final m = (safe ~/ 60).toString().padLeft(2, '0');
    final s = (safe % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  bool isAppGuarded(String appId) {
    final lower = appId.toLowerCase();
    if (lower.isEmpty) return false;
    for (final gid in guardedIds) {
      if (gid.toLowerCase() == lower) return true;
      if (gid == 'youtube.leanback.v4' &&
          lower.contains('youtube') &&
          !lower.contains('kids')) {
        return true;
      }
      if (gid == 'youtube.kids.leanback' &&
          lower.contains('youtube') &&
          lower.contains('kids')) {
        return true;
      }
    }
    return false;
  }

  Future<void> persistState() async {
    await prefs.setString('tv_ip', tvIp);
    await prefs.setInt('tv_port', tvPort);
    await prefs.setBool('tv_wss', useSecureWss);
    await prefs.setBool('auto_reconnect', autoReconnect);
    await prefs.setBool('reset_timer_on_disconnect', resetTimerOnDisconnect);
    await prefs.setInt('limit_minutes', limitMinutes);
    await prefs.setInt('remaining_seconds', remainingSeconds);
    await prefs.setBool('is_locked', isLocked);
    await prefs.setString('custom_lock_message', customLockMessage);
    await prefs.setStringList('guarded_app_ids', guardedIds);
  }

  void updateNotification() {
    if (service is AndroidServiceInstance) {
      String title = 'LG Kids Guard';
      String content;
      if (isLocked) {
        title = 'LG Kids Guard • ĐÃ KHÓA YOUTUBE';
        content = tvService.isConnected
            ? 'Đang giữ khóa trên Tivi ($tvIp)'
            : 'Đã khóa • Đang chờ kết nối Tivi';
      } else if (!tvService.isConnected) {
        content = 'Chưa kết nối Tivi • Còn ${formatClock(remainingSeconds)}';
      } else if (isAppGuarded(currentForegroundApp)) {
        title = 'LG Kids Guard • Còn ${formatClock(remainingSeconds)}';
        content = 'Đang đếm ngược khi bé xem YouTube ($tvIp)';
      } else {
        content = 'Đã kết nối Tivi ($tvIp) • Còn ${formatClock(remainingSeconds)}';
      }
      service.setForegroundNotificationInfo(title: title, content: content);
    }
  }

  void emitState() {
    service.invoke('state', {
      'tvIp': tvIp,
      'tvPort': tvPort,
      'useSecureWss': useSecureWss,
      'autoReconnect': autoReconnect,
      'resetTimerOnDisconnect': resetTimerOnDisconnect,
      'isConnected': tvService.isConnected,
      'connectionStatus': connectionStatus,
      'currentForegroundApp': currentForegroundApp,
      'limitMinutes': limitMinutes,
      'remainingSeconds': remainingSeconds,
      'isLocked': isLocked,
      'customLockMessage': customLockMessage,
      'guardedIds': guardedIds,
      'logs': logs.take(40).toList(),
    });
  }

  void enforceLockOnTv(String appId, {required bool isRetry}) {
    final now = DateTime.now();
    if (isRetry && now.difference(lastKickTime).inMilliseconds < 4000) {
      return;
    }
    lastKickTime = now;

    final targetId = appId.isNotEmpty ? appId : 'youtube.leanback.v4';
    tvService.forceKickOutOfApp(targetId);
    currentForegroundApp = 'com.webos.app.home';

    final msg = customLockMessage.trim().isNotEmpty
        ? customLockMessage.trim()
        : kDefaultLockMessage;

    if (!isRetry || now.difference(lastAlertTime).inSeconds >= 8) {
      lastAlertTime = now;
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        if (tvService.isConnected) {
          tvService.showAlert(message: msg, buttonLabel: 'Đóng');
        }
      });
    }
  }

  Future<void> lockNow() async {
    isLocked = true;
    await persistState();
    if (tvService.isConnected) {
      enforceLockOnTv(currentForegroundApp, isRetry: false);
    }
    updateNotification();
    emitState();
  }

  Future<void> autoConnectOrRediscover() async {
    if (isConnecting || tvService.isConnected) return;
    isConnecting = true;
    try {
      if (tvIp.trim().isNotEmpty) {
        try {
          await tvService.connect(
            ip: tvIp.trim(),
            port: useSecureWss ? 3001 : 3000,
            useSecureWss: useSecureWss,
            timeoutSeconds: 3,
          );
          return;
        } catch (_) {
          consecutiveFailures++;
        }
      }

      if (consecutiveFailures == 1 || consecutiveFailures % 3 == 0) {
        connectionStatus = 'Đang tự tìm IP mới của Tivi LG...';
        emitState();
        final found = await LgTvScanner.scan();
        if (found.isNotEmpty) {
          final tv = found.first;
          tvIp = tv.ip;
          tvPort = tv.port;
          useSecureWss = tv.useSecureWss;
          await persistState();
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
      isConnecting = false;
      updateNotification();
      emitState();
    }
  }

  tvService.statusStream.listen((status) async {
    connectionStatus = status;
    if (tvService.isConnected) {
      consecutiveFailures = 0;
      disconnectedSince = null;
      if (!hasPairedOnce) {
        hasPairedOnce = true;
        await prefs.setBool('has_paired_once', true);
      }
    } else if (status.contains('Đã ngắt kết nối')) {
      disconnectedSince ??= DateTime.now();
    }
    updateNotification();
    emitState();
  });

  tvService.logStream.listen((entry) {
    logs.insert(0, entry);
    if (logs.length > 60) logs.removeLast();
    emitState();
  });

  tvService.foregroundAppStream.listen((appId) {
    currentForegroundApp = appId;
    if (isLocked && isAppGuarded(appId)) {
      enforceLockOnTv(appId, isRetry: true);
    }
    updateNotification();
    emitState();
  });

  // 1-second background ticker: runs even when screen is off or app UI is closed
  Timer.periodic(const Duration(seconds: 1), (_) async {
    if (tvService.isConnected && !isLocked && isAppGuarded(currentForegroundApp)) {
      if (remainingSeconds > 0) {
        remainingSeconds--;
        if (remainingSeconds == 300 && !sent5MinToast) {
          sent5MinToast = true;
          tvService.showToast('Còn 5 phút nữa sẽ hết giờ xem YouTube nhé!');
        }
        if (remainingSeconds == 60 && !sent1MinToast) {
          sent1MinToast = true;
          tvService.showToast('Còn 1 phút nữa sẽ hết giờ xem YouTube!');
        }
        if (remainingSeconds == 0) {
          await lockNow();
          return;
        }
        if (remainingSeconds % 5 == 0) {
          await persistState();
        }
        updateNotification();
        emitState();
      }
    } else if (!tvService.isConnected &&
        resetTimerOnDisconnect &&
        disconnectedSince != null &&
        DateTime.now().difference(disconnectedSince!).inSeconds >= 45 &&
        (remainingSeconds > 0 || isLocked)) {
      // Chi tu reset khi Tivi tat han lien tuc > 45 giay (tranh reset nham khi tat man hinh dien thoai)
      remainingSeconds = 0;
      isLocked = false;
      sent5MinToast = false;
      sent1MinToast = false;
      currentForegroundApp = '';
      await persistState();
      updateNotification();
      emitState();
    }
  });

  // Poll foreground app every 4s while locked to prevent child bypassing lock
  Timer.periodic(const Duration(seconds: 4), (_) {
    if (tvService.isConnected && isLocked) {
      tvService.pollForegroundApp();
    }
  });

  // Auto-reconnect loop every 8s
  Timer.periodic(const Duration(seconds: 8), (_) {
    if (!autoReconnect ||
        !hasPairedOnce ||
        userDisconnectedManually ||
        tvService.isConnected ||
        isConnecting) {
      return;
    }
    autoConnectOrRediscover();
  });

  // Commands from UI isolate
  service.on('requestState').listen((_) {
    emitState();
  });

  service.on('connect').listen((data) async {
    if (data == null) return;
    userDisconnectedManually = false;
    consecutiveFailures = 0;
    disconnectedSince = null;
    tvIp = (data['ip'] as String? ?? tvIp).trim();
    tvPort = data['port'] as int? ?? tvPort;
    useSecureWss = data['secureWss'] as bool? ?? useSecureWss;
    await persistState();
    isConnecting = true;
    try {
      await tvService.connect(
        ip: tvIp,
        port: tvPort,
        useSecureWss: useSecureWss,
      );
    } catch (_) {
    } finally {
      isConnecting = false;
      updateNotification();
      emitState();
    }
  });

  service.on('disconnect').listen((_) async {
    userDisconnectedManually = true;
    await tvService.disconnect();
    currentForegroundApp = '';
    if (resetTimerOnDisconnect) {
      remainingSeconds = 0;
      isLocked = false;
      sent5MinToast = false;
      sent1MinToast = false;
      await persistState();
    }
    updateNotification();
    emitState();
  });

  service.on('setLimit').listen((data) async {
    final mins = data?['minutes'] as int?;
    if (mins == null || mins < 1 || mins > 600) return;
    limitMinutes = mins;
    remainingSeconds = mins * 60;
    isLocked = false;
    sent5MinToast = false;
    sent1MinToast = false;
    await persistState();
    tvService.closeActiveAlert();
    updateNotification();
    emitState();
  });

  service.on('lockNow').listen((_) async {
    await lockNow();
  });

  service.on('unlock').listen((data) async {
    final addMins = data?['addMinutes'] as int? ?? 0;
    isLocked = false;
    if (addMins > 0) {
      remainingSeconds = addMins * 60;
      sent5MinToast = false;
      sent1MinToast = false;
    } else if (remainingSeconds <= 0) {
      remainingSeconds = limitMinutes * 60;
      sent5MinToast = false;
      sent1MinToast = false;
    }
    await persistState();
    tvService.closeActiveAlert();
    tvService.showToast('Bố mẹ đã mở khóa YouTube.');
    updateNotification();
    emitState();
  });

  service.on('resetToZero').listen((_) async {
    remainingSeconds = 0;
    isLocked = false;
    sent5MinToast = false;
    sent1MinToast = false;
    await persistState();
    tvService.closeActiveAlert();
    updateNotification();
    emitState();
  });

  service.on('setAutoReconnect').listen((data) async {
    autoReconnect = data?['value'] as bool? ?? autoReconnect;
    await persistState();
    emitState();
  });

  service.on('setResetOnDisconnect').listen((data) async {
    resetTimerOnDisconnect = data?['value'] as bool? ?? resetTimerOnDisconnect;
    await persistState();
    emitState();
  });

  service.on('setGuardedIds').listen((data) async {
    final raw = data?['ids'] as List<dynamic>?;
    if (raw != null) {
      guardedIds = raw.map((e) => e.toString()).toList();
      await persistState();
      emitState();
    }
  });

  service.on('setCustomMessage').listen((data) async {
    final msg = (data?['message'] as String? ?? '').trim();
    if (msg.isNotEmpty) {
      customLockMessage = msg;
      await persistState();
      emitState();
    }
  });

  service.on('testMessage').listen((_) {
    if (tvService.isConnected) {
      tvService.showAlert(message: customLockMessage, buttonLabel: 'Đóng');
    }
  });

  updateNotification();
  emitState();

  if (autoReconnect && hasPairedOnce && tvIp.isNotEmpty) {
    autoConnectOrRediscover();
  }
}
