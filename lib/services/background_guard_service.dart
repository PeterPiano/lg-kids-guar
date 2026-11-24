import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_relay_service.dart';
import 'lg_tv_scanner.dart';
import 'lg_webos_service.dart';

const String kDefaultLockMessage =
    'Bạn đã xem hết giờ, vui lòng tắt tivi nghỉ ngơi.';
const String kDefaultPeriodicReminderMessage =
    'Bé đã xem được một lúc rồi, nhớ chớp mắt và ngồi cách xa tivi nhé!';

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

  // appMode: 'local' (chi Wi-Fi), 'hub' (Tram tai nha), 'remote' (Dieu khien tu xa 4G/5G)
  String appMode = prefs.getString('app_mode') ?? 'local';
  String firebaseUrl = prefs.getString('firebase_url') ?? '';
  String roomCode = prefs.getString('room_code') ?? '';
  String roomSecret = prefs.getString('room_secret') ?? '';
  String cloudSyncStatus = 'Chưa bật đồng bộ từ xa';
  String lastHandledCmdId = '';
  bool isCloudSyncing = false;
  DateTime lastCloudPushTime = DateTime.fromMillisecondsSinceEpoch(0);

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

  bool periodicReminderEnabled =
      prefs.getBool('periodic_reminder_enabled') ?? true;
  int periodicReminderMinutes =
      prefs.getInt('periodic_reminder_minutes') ?? 15;
  String periodicReminderMessage =
      (prefs.getString('periodic_reminder_message')?.trim() ?? '').isNotEmpty
          ? prefs.getString('periodic_reminder_message')!.trim()
          : kDefaultPeriodicReminderMessage;
  int watchedSinceLastReminder = 0;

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
    await prefs.setString('app_mode', appMode);
    await prefs.setString('firebase_url', firebaseUrl);
    await prefs.setString('room_code', roomCode);
    await prefs.setString('room_secret', roomSecret);
    await prefs.setString('tv_ip', tvIp);
    await prefs.setInt('tv_port', tvPort);
    await prefs.setBool('tv_wss', useSecureWss);
    await prefs.setBool('auto_reconnect', autoReconnect);
    await prefs.setBool('reset_timer_on_disconnect', resetTimerOnDisconnect);
    await prefs.setInt('limit_minutes', limitMinutes);
    await prefs.setInt('remaining_seconds', remainingSeconds);
    await prefs.setBool('is_locked', isLocked);
    await prefs.setString('custom_lock_message', customLockMessage);
    await prefs.setBool('periodic_reminder_enabled', periodicReminderEnabled);
    await prefs.setInt('periodic_reminder_minutes', periodicReminderMinutes);
    await prefs.setString('periodic_reminder_message', periodicReminderMessage);
    await prefs.setStringList('guarded_app_ids', guardedIds);
  }

  Map<String, dynamic> buildStateSnapshot() {
    return {
      'appMode': appMode,
      'firebaseUrl': firebaseUrl,
      'roomCode': roomCode,
      'roomSecret': roomSecret,
      'cloudSyncStatus': cloudSyncStatus,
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
      'periodicReminderEnabled': periodicReminderEnabled,
      'periodicReminderMinutes': periodicReminderMinutes,
      'periodicReminderMessage': periodicReminderMessage,
      'guardedIds': guardedIds,
      'logs': logs.take(40).toList(),
    };
  }

  void updateNotification() {
    if (service is AndroidServiceInstance) {
      if (appMode == 'remote') {
        service.setForegroundNotificationInfo(
          title: 'LG Kids Guard • Điều khiển từ xa',
          content: 'Chế độ Remote (4G/5G) đang sẵn sàng',
        );
        return;
      }
      final hubTag = appMode == 'hub' ? ' [Trạm nhà]' : '';
      String title = 'LG Kids Guard$hubTag';
      String content;
      if (isLocked) {
        title = 'LG Kids Guard$hubTag • ĐÃ KHÓA YOUTUBE';
        content = tvService.isConnected
            ? 'Đang giữ khóa trên Tivi ($tvIp)'
            : 'Đã khóa • Đang chờ kết nối Tivi';
      } else if (!tvService.isConnected) {
        content = 'Chưa kết nối Tivi • Còn ${formatClock(remainingSeconds)}';
      } else if (isAppGuarded(currentForegroundApp)) {
        title = 'LG Kids Guard$hubTag • Còn ${formatClock(remainingSeconds)}';
        content = 'Đang đếm ngược khi bé xem YouTube ($tvIp)';
      } else {
        content =
            'Đã kết nối Tivi ($tvIp) • Còn ${formatClock(remainingSeconds)}';
      }
      service.setForegroundNotificationInfo(title: title, content: content);
    }
  }

  void emitState() {
    service.invoke('state', buildStateSnapshot());
  }

  Future<void> pushCloudStateIfHub({bool force = false}) async {
    if (appMode != 'hub') return;
    final roomPath = CloudRelayService.buildRoomPath(roomCode, roomSecret);
    if (firebaseUrl.trim().isEmpty || roomPath.isEmpty) return;
    final now = DateTime.now();
    if (!force && now.difference(lastCloudPushTime).inSeconds < 3) return;
    lastCloudPushTime = now;

    final ok = await CloudRelayService.pushHubState(
      dbUrl: firebaseUrl,
      roomPath: roomPath,
      state: {
        'tvIp': tvIp,
        'isConnected': tvService.isConnected,
        'connectionStatus': connectionStatus,
        'currentForegroundApp': currentForegroundApp,
        'limitMinutes': limitMinutes,
        'remainingSeconds': remainingSeconds,
        'isLocked': isLocked,
        'customLockMessage': customLockMessage,
        'periodicReminderEnabled': periodicReminderEnabled,
        'periodicReminderMinutes': periodicReminderMinutes,
        'periodicReminderMessage': periodicReminderMessage,
        'guardedIds': guardedIds,
      },
    );
    cloudSyncStatus = ok
        ? 'Trạm tại nhà đang đồng bộ Cloud (Phòng: $roomCode)'
        : 'Lỗi đồng bộ Cloud — kiểm tra lại Link Firebase';
    emitState();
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
    watchedSinceLastReminder = 0;
    await persistState();
    if (tvService.isConnected) {
      enforceLockOnTv(currentForegroundApp, isRetry: false);
    }
    updateNotification();
    emitState();
    await pushCloudStateIfHub(force: true);
  }

  Future<void> applyCommand(String action, Map<String, dynamic> data) async {
    switch (action) {
      case 'setLimit':
        final mins = data['minutes'] as int?;
        if (mins == null || mins < 1 || mins > 600) return;
        limitMinutes = mins;
        remainingSeconds = mins * 60;
        isLocked = false;
        watchedSinceLastReminder = 0;
        sent5MinToast = false;
        sent1MinToast = false;
        await persistState();
        tvService.closeActiveAlert();
        break;
      case 'lockNow':
        await lockNow();
        return;
      case 'unlock':
        final addMins = data['addMinutes'] as int? ?? 0;
        isLocked = false;
        watchedSinceLastReminder = 0;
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
        break;
      case 'resetToZero':
        remainingSeconds = 0;
        isLocked = false;
        watchedSinceLastReminder = 0;
        sent5MinToast = false;
        sent1MinToast = false;
        await persistState();
        tvService.closeActiveAlert();
        break;
      case 'setCustomMessage':
        final msg = (data['message'] as String? ?? '').trim();
        if (msg.isNotEmpty) {
          customLockMessage = msg;
          await persistState();
        }
        break;
      case 'testMessage':
        if (tvService.isConnected) {
          tvService.showAlert(message: customLockMessage, buttonLabel: 'Đóng');
        }
        break;
      case 'setPeriodicReminder':
        if (data.containsKey('enabled')) {
          periodicReminderEnabled =
              data['enabled'] as bool? ?? periodicReminderEnabled;
        }
        if (data.containsKey('minutes')) {
          final mins = data['minutes'] as int?;
          if (mins != null && mins >= 1 && mins <= 180) {
            periodicReminderMinutes = mins;
          }
        }
        if (data.containsKey('message')) {
          final msg = (data['message'] as String? ?? '').trim();
          if (msg.isNotEmpty) {
            periodicReminderMessage = msg;
          }
        }
        watchedSinceLastReminder = 0;
        await persistState();
        break;
      case 'testPeriodicReminder':
        if (tvService.isConnected) {
          tvService.showToast(periodicReminderMessage);
        }
        break;
      case 'setGuardedIds':
        final raw = data['ids'] as List<dynamic>?;
        if (raw != null) {
          guardedIds = raw.map((e) => e.toString()).toList();
          await persistState();
        }
        break;
    }
    updateNotification();
    emitState();
    await pushCloudStateIfHub(force: true);
  }

  Future<void> autoConnectOrRediscover() async {
    if (appMode == 'remote' || isConnecting || tvService.isConnected) return;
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
      await pushCloudStateIfHub(force: true);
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
    await pushCloudStateIfHub(force: true);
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
    pushCloudStateIfHub(force: true);
  });

  // 1-second background ticker
  Timer.periodic(const Duration(seconds: 1), (_) async {
    if (appMode == 'remote') return;

    if (tvService.isConnected && !isLocked && isAppGuarded(currentForegroundApp)) {
      if (remainingSeconds > 0) {
        remainingSeconds--;
        watchedSinceLastReminder++;

        if (remainingSeconds == 0) {
          await lockNow();
          return;
        }

        if (periodicReminderEnabled &&
            periodicReminderMinutes > 0 &&
            watchedSinceLastReminder >= periodicReminderMinutes * 60) {
          watchedSinceLastReminder = 0;
          final reminderText = periodicReminderMessage.trim().isNotEmpty
              ? periodicReminderMessage.trim()
              : kDefaultPeriodicReminderMessage;
          tvService.showToast(reminderText);
        }

        if (remainingSeconds == 300 && !sent5MinToast) {
          sent5MinToast = true;
          tvService.showToast('Còn 5 phút nữa sẽ hết giờ xem YouTube nhé!');
        }
        if (remainingSeconds == 60 && !sent1MinToast) {
          sent1MinToast = true;
          tvService.showToast('Còn 1 phút nữa sẽ hết giờ xem YouTube!');
        }
        if (remainingSeconds % 5 == 0) {
          await persistState();
        }
        updateNotification();
        emitState();
        if (remainingSeconds % 3 == 0) {
          await pushCloudStateIfHub();
        }
      }
    } else if (!tvService.isConnected &&
        resetTimerOnDisconnect &&
        disconnectedSince != null &&
        DateTime.now().difference(disconnectedSince!).inSeconds >= 45 &&
        (remainingSeconds > 0 || isLocked)) {
      remainingSeconds = 0;
      isLocked = false;
      watchedSinceLastReminder = 0;
      sent5MinToast = false;
      sent1MinToast = false;
      currentForegroundApp = '';
      await persistState();
      updateNotification();
      emitState();
      await pushCloudStateIfHub(force: true);
    }
  });

  // Cloud Hub poll loop every 2.5 seconds: receive remote commands & heartbeat state
  Timer.periodic(const Duration(milliseconds: 2500), (_) async {
    if (appMode != 'hub' || isCloudSyncing) return;
    final roomPath = CloudRelayService.buildRoomPath(roomCode, roomSecret);
    if (firebaseUrl.trim().isEmpty || roomPath.isEmpty) return;

    isCloudSyncing = true;
    try {
      final cmd = await CloudRelayService.fetchRemoteCommand(
        dbUrl: firebaseUrl,
        roomPath: roomPath,
      );
      if (cmd != null) {
        final cmdId = cmd['cmdId']?.toString() ?? '';
        final action = cmd['action']?.toString() ?? '';
        final payload =
            (cmd['payload'] as Map<String, dynamic>?) ?? <String, dynamic>{};
        if (cmdId.isNotEmpty && cmdId != lastHandledCmdId && action.isNotEmpty) {
          lastHandledCmdId = cmdId;
          logs.insert(0, '[CLOUD] Nhận lệnh từ xa: $action');
          if (logs.length > 60) logs.removeLast();
          await CloudRelayService.clearRemoteCommand(
            dbUrl: firebaseUrl,
            roomPath: roomPath,
          );
          await applyCommand(action, payload);
        }
      }
      await pushCloudStateIfHub();
    } catch (_) {
    } finally {
      isCloudSyncing = false;
    }
  });

  Timer.periodic(const Duration(seconds: 4), (_) {
    if (appMode != 'remote' && tvService.isConnected && isLocked) {
      tvService.pollForegroundApp();
    }
  });

  Timer.periodic(const Duration(seconds: 8), (_) {
    if (appMode == 'remote' ||
        !autoReconnect ||
        !hasPairedOnce ||
        userDisconnectedManually ||
        tvService.isConnected ||
        isConnecting) {
      return;
    }
    autoConnectOrRediscover();
  });

  service.on('requestState').listen((_) {
    emitState();
  });

  service.on('setCloudConfig').listen((data) async {
    if (data == null) return;
    appMode = data['appMode'] as String? ?? appMode;
    firebaseUrl = (data['firebaseUrl'] as String? ?? firebaseUrl).trim();
    roomCode = (data['roomCode'] as String? ?? roomCode).trim();
    roomSecret = (data['roomSecret'] as String? ?? roomSecret).trim();

    if (appMode == 'remote') {
      await tvService.disconnect();
      cloudSyncStatus = 'Đang ở chế độ Điều khiển từ xa (4G/5G)';
    } else if (appMode == 'hub') {
      cloudSyncStatus = 'Đang kích hoạt Trạm tại nhà...';
    } else {
      cloudSyncStatus = 'Chế độ Wi-Fi nội bộ (không dùng Cloud)';
    }

    await persistState();
    updateNotification();
    emitState();
    if (appMode == 'hub') {
      await pushCloudStateIfHub(force: true);
    }
  });

  service.on('connect').listen((data) async {
    if (data == null || appMode == 'remote') return;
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
      await pushCloudStateIfHub(force: true);
    }
  });

  service.on('disconnect').listen((_) async {
    userDisconnectedManually = true;
    await tvService.disconnect();
    currentForegroundApp = '';
    if (resetTimerOnDisconnect) {
      remainingSeconds = 0;
      isLocked = false;
      watchedSinceLastReminder = 0;
      sent5MinToast = false;
      sent1MinToast = false;
      await persistState();
    }
    updateNotification();
    emitState();
    await pushCloudStateIfHub(force: true);
  });

  service.on('setLimit').listen((data) => applyCommand('setLimit', data ?? {}));
  service.on('lockNow').listen((_) => applyCommand('lockNow', {}));
  service.on('unlock').listen((data) => applyCommand('unlock', data ?? {}));
  service.on('resetToZero').listen((_) => applyCommand('resetToZero', {}));
  service
      .on('setCustomMessage')
      .listen((data) => applyCommand('setCustomMessage', data ?? {}));
  service.on('testMessage').listen((_) => applyCommand('testMessage', {}));
  service
      .on('setPeriodicReminder')
      .listen((data) => applyCommand('setPeriodicReminder', data ?? {}));
  service
      .on('testPeriodicReminder')
      .listen((_) => applyCommand('testPeriodicReminder', {}));
  service
      .on('setGuardedIds')
      .listen((data) => applyCommand('setGuardedIds', data ?? {}));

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

  updateNotification();
  emitState();

  if (appMode != 'remote' && autoReconnect && hasPairedOnce && tvIp.isNotEmpty) {
    autoConnectOrRediscover();
  }
}
