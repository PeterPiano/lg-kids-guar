import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/kids_guard_controller.dart';

class HomeScreen extends StatefulWidget {
  final KidsGuardController controller;
  const HomeScreen({super.key, required this.controller});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const List<String> _lockMessagePresets = [
    'Bạn đã xem hết giờ, vui lòng tắt tivi nghỉ ngơi.',
    'Hết giờ xem YouTube rồi bé ơi! Tắt tivi cho mắt nghỉ ngơi nhé.',
    'Thời gian xem tivi hôm nay đã kết thúc. Bé hãy đi chơi hoặc đọc sách nhé!',
    'Tivi cần đi ngủ một lát rồi! Bé tắt tivi và vận động nhẹ cho khỏe mắt nhé.',
    'Đã hết giờ quy định của bố mẹ. Hẹn gặp lại bé vào lần xem tiếp theo nhé!',
  ];

  static const List<String> _periodicReminderPresets = [
    'Bé đã xem được một lúc rồi, nhớ chớp mắt và ngồi cách xa tivi nhé!',
    'Nhắc nhẹ: Bé hãy ngồi thẳng lưng, giữ khoảng cách an toàn với màn hình tivi nhé.',
    'Đừng quên chớp mắt vài lần và nhìn ra xa 20 giây để bảo vệ đôi mắt sáng khỏe!',
    'Bé nhớ uống một ngụm nước và ngồi xa màn hình tivi một chút nhé!',
    'Xem tivi vui nhưng nhớ giữ khoảng cách tốt để mắt luôn khỏe nhé bé!',
  ];

  int _lockPresetIdx = 0;
  int _reminderPresetIdx = 0;

  int _tabIndex = 0;
  late TextEditingController _ipCtrl;
  late TextEditingController _customMinCtrl;
  late TextEditingController _customMsgCtrl;
  late TextEditingController _reminderMinCtrl;
  late TextEditingController _reminderMsgCtrl;
  late TextEditingController _remoteCodeCtrl;
  late TextEditingController _autoResetOffMinCtrl;

  final FocusNode _ipFocus = FocusNode();
  final FocusNode _msgFocus = FocusNode();
  final FocusNode _reminderMinFocus = FocusNode();
  final FocusNode _reminderMsgFocus = FocusNode();
  final FocusNode _remoteCodeFocus = FocusNode();
  final FocusNode _autoResetOffMinFocus = FocusNode();

  String _lastSyncedIp = '';
  bool _syncedInitialSettings = false;
  String _selectedCloudMode = 'local';

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    _ipCtrl = TextEditingController(text: c.tvIp);
    _customMinCtrl = TextEditingController(text: c.limitMinutes.toString());
    _customMsgCtrl = TextEditingController(text: c.customLockMessage);
    _reminderMinCtrl =
        TextEditingController(text: c.periodicReminderMinutes.toString());
    _reminderMsgCtrl = TextEditingController(text: c.periodicReminderMessage);
    _remoteCodeCtrl = TextEditingController(text: c.remotePairingCode);
    _autoResetOffMinCtrl =
        TextEditingController(text: c.autoResetOffMinutes.toString());
    _selectedCloudMode = c.appMode;
    _lastSyncedIp = c.tvIp;
  }

  @override
  void dispose() {
    _ipCtrl.dispose();
    _customMinCtrl.dispose();
    _customMsgCtrl.dispose();
    _reminderMinCtrl.dispose();
    _reminderMsgCtrl.dispose();
    _remoteCodeCtrl.dispose();
    _autoResetOffMinCtrl.dispose();
    _ipFocus.dispose();
    _msgFocus.dispose();
    _reminderMinFocus.dispose();
    _reminderMsgFocus.dispose();
    _remoteCodeFocus.dispose();
    _autoResetOffMinFocus.dispose();
    super.dispose();
  }

  String _formatTime(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _showPinDialog({
    required String title,
    required Future<bool> Function(String pin) onSubmit,
  }) async {
    final pinCtrl = TextEditingController();
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pinCtrl,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: InputDecoration(
                  labelText: 'Nhập mật khẩu phụ huynh',
                  hintText: 'Mặc định: 1234',
                  errorText: errorText,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () async {
                final ok = await onSubmit(pinCtrl.text);
                if (ok && ctx.mounted) {
                  Navigator.pop(ctx);
                } else {
                  setModalState(() => errorText = 'Sai mật khẩu!');
                }
              },
              child: const Text('Xác nhận'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        if (c.isInitialized && !_syncedInitialSettings) {
          _syncedInitialSettings = true;
          _selectedCloudMode = c.appMode;
          _customMinCtrl.text = c.limitMinutes.toString();
          if (!_msgFocus.hasFocus) {
            _customMsgCtrl.text = c.customLockMessage;
            final idx = _lockMessagePresets.indexOf(c.customLockMessage);
            if (idx >= 0) _lockPresetIdx = idx;
          }
          if (!_reminderMinFocus.hasFocus) {
            _reminderMinCtrl.text = c.periodicReminderMinutes.toString();
          }
          if (!_reminderMsgFocus.hasFocus) {
            _reminderMsgCtrl.text = c.periodicReminderMessage;
            final rIdx =
                _periodicReminderPresets.indexOf(c.periodicReminderMessage);
            if (rIdx >= 0) _reminderPresetIdx = rIdx;
          }
          if (!_autoResetOffMinFocus.hasFocus) {
            _autoResetOffMinCtrl.text = c.autoResetOffMinutes.toString();
          }
          if (!_remoteCodeFocus.hasFocus) {
            _remoteCodeCtrl.text = c.remotePairingCode;
          }
        }
        if (c.isInitialized && !_ipFocus.hasFocus && c.tvIp != _lastSyncedIp) {
          _lastSyncedIp = c.tvIp;
          _ipCtrl.text = c.tvIp;
        }

        final statusLabel = c.isRemoteMode
            ? (c.isConnected ? 'Từ xa • Online' : 'Từ xa • Chờ trạm')
            : (c.isConnected ? 'Đã kết nối' : 'Chưa kết nối');

        return Scaffold(
          appBar: AppBar(
            title: const Text('LG Kids Guard'),
            centerTitle: false,
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Chip(
                  avatar: Icon(
                    c.isRemoteMode
                        ? (c.isConnected ? Icons.cloud_done : Icons.cloud_off)
                        : (c.isConnected ? Icons.tv : Icons.tv_off),
                    size: 16,
                    color: c.isConnected ? Colors.green : Colors.grey,
                  ),
                  label: Text(statusLabel),
                ),
              ),
            ],
          ),
          body: IndexedStack(
            index: _tabIndex,
            children: [
              _buildMonitorTab(c),
              _buildAppsTab(c),
              _buildSettingsTab(c),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tabIndex,
            onDestinationSelected: (i) => setState(() => _tabIndex = i),
            destinations: const [
              NavigationDestination(
                  icon: Icon(Icons.timer_outlined), label: 'Giám sát'),
              NavigationDestination(
                  icon: Icon(Icons.apps_outlined), label: 'Ứng dụng'),
              NavigationDestination(
                  icon: Icon(Icons.settings_outlined), label: 'Cài đặt'),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMonitorTab(KidsGuardController c) {
    final progress = c.limitMinutes > 0
        ? (c.remainingSeconds / (c.limitMinutes * 60)).clamp(0.0, 1.0)
        : 0.0;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (c.isRemoteMode)
          Card(
            color: c.isConnected ? Colors.blue.shade50 : Colors.orange.shade50,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.cloud_sync, color: Color(0xFFA50034)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Chế độ Điều khiển từ xa (4G/5G)',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Làm mới',
                        onPressed: () => c.refreshRemoteStateNow(),
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(c.cloudSyncStatus,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(c.connectionStatus,
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          )
        else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.isHubMode
                              ? 'Trạm tại nhà (Wi-Fi + Từ xa)'
                              : 'Kết nối Tivi LG webOS',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: c.isScanning ? null : () => c.scanForTvs(),
                        icon: c.isScanning
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.wifi_find, size: 18),
                        label:
                            Text(c.isScanning ? 'Đang quét...' : 'Quét Tivi LG'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(c.connectionStatus,
                      style: Theme.of(context).textTheme.bodySmall),
                  if (c.isHubMode) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.blue.shade200),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.cloud_done,
                              size: 16, color: Colors.blue.shade700),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              c.cloudSyncStatus,
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.blue.shade900,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (c.scanMessage.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      c.scanMessage,
                      style: TextStyle(
                        fontSize: 12,
                        color: c.discoveredTvs.isNotEmpty
                            ? Colors.green.shade700
                            : Colors.orange.shade800,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                  if (c.discoveredTvs.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (final tv in c.discoveredTvs)
                      Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        decoration: BoxDecoration(
                          color: Colors.green.shade50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.green.shade200),
                        ),
                        child: ListTile(
                          dense: true,
                          leading: const Icon(Icons.tv, color: Colors.green),
                          title: Text(tv.label,
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600)),
                          trailing: const Text('Chọn',
                              style: TextStyle(
                                  color: Color(0xFFA50034),
                                  fontWeight: FontWeight.bold)),
                          onTap: () async {
                            _ipCtrl.text = tv.ip;
                            _lastSyncedIp = tv.ip;
                            setState(() => c.useSecureWss = tv.useSecureWss);
                            try {
                              await c.connectToTv(
                                ip: tv.ip,
                                port: tv.port,
                                secureWss: tv.useSecureWss,
                              );
                            } catch (_) {}
                          },
                        ),
                      ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _ipCtrl,
                          focusNode: _ipFocus,
                          decoration: const InputDecoration(
                            labelText: 'Địa chỉ IP Tivi LG',
                            hintText: 'Ví dụ: 192.168.1.100',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          if (c.isConnected) {
                            await c.disconnectTv();
                          } else {
                            try {
                              await c.connectToTv(
                                ip: _ipCtrl.text,
                                port: c.useSecureWss ? 3001 : 3000,
                                secureWss: c.useSecureWss,
                              );
                            } catch (_) {}
                          }
                        },
                        child: Text(c.isConnected ? 'Ngắt' : 'Kết nối'),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                        'Dùng cổng bảo mật WSS 3001 (Tivi LG 2023+)'),
                    value: c.useSecureWss,
                    onChanged: (v) => setState(() => c.useSecureWss = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title:
                        const Text('Tự động kết nối lại khi mở app / bật Tivi'),
                    value: c.autoReconnect,
                    onChanged: (v) => c.setAutoReconnect(v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Tắt Tivi ${c.autoResetOffMinutes} phút → tự mở khóa & nạp lại ${c.limitMinutes} phút',
                    ),
                    subtitle: const Text(
                      'Đổi số phút nghỉ trong tab Cài đặt',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: c.autoResetAfterOffEnabled,
                    onChanged: (v) => c.setAutoResetAfterOffEnabled(v),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 16),
        Card(
          color: c.isLocked ? Colors.red.shade50 : null,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Text(
                  c.isLocked ? 'ĐÃ KHÓA YOUTUBE' : 'THỜI GIAN CÒN LẠI',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: c.isLocked ? Colors.red.shade700 : Colors.grey.shade700,
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: 170,
                  height: 170,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CircularProgressIndicator(
                        value: c.isLocked ? 0 : progress,
                        strokeWidth: 12,
                        backgroundColor: Colors.grey.shade200,
                        color: c.isLocked
                            ? Colors.red
                            : (c.remainingSeconds <= 300
                                ? Colors.orange
                                : const Color(0xFFA50034)),
                      ),
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _formatTime(c.remainingSeconds),
                              style: const TextStyle(
                                fontSize: 34,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              c.currentForegroundApp.isEmpty
                                  ? 'Chờ tín hiệu Tivi'
                                  : c.currentForegroundApp,
                              style: const TextStyle(fontSize: 11),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final mins in [30, 45, 60, 90])
                      ChoiceChip(
                        label: Text('$mins phút'),
                        selected: c.limitMinutes == mins,
                        onSelected: (_) => _showPinDialog(
                          title: 'Đặt giới hạn $mins phút',
                          onSubmit: (pin) async {
                            final ok = await c.updateLimitMinutes(pin, mins);
                            if (ok) _customMinCtrl.text = mins.toString();
                            return ok;
                          },
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customMinCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Hẹn giờ tùy chỉnh (phút)',
                          hintText: 'Ví dụ: 20, 45, 120',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: () {
                        final parsed = int.tryParse(_customMinCtrl.text.trim());
                        if (parsed == null || parsed < 1 || parsed > 600) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                  'Vui lòng nhập số phút hợp lệ (từ 1 đến 600).'),
                            ),
                          );
                          return;
                        }
                        _showPinDialog(
                          title: 'Đặt hẹn giờ $parsed phút',
                          onSubmit: (pin) => c.updateLimitMinutes(pin, parsed),
                        );
                      },
                      child: const Text('Đặt giờ'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => _showPinDialog(
                          title: c.isLocked
                              ? 'Mở khóa & đặt lại ${c.limitMinutes} phút'
                              : 'Khóa YouTube ngay',
                          onSubmit: (pin) => c.isLocked
                              ? c.unlockWithPin(pin)
                              : c.lockManuallyWithPin(pin),
                        ),
                        icon: Icon(c.isLocked ? Icons.lock_open : Icons.lock),
                        label: Text(c.isLocked ? 'Mở khóa (PIN)' : 'Khóa ngay'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (c.isLocked)
                      OutlinedButton(
                        onPressed: () => _showPinDialog(
                          title: 'Gia hạn thêm 15 phút',
                          onSubmit: (pin) =>
                              c.unlockWithPin(pin, addMinutes: 15),
                        ),
                        child: const Text('+15 phút'),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: () async {
                          if (!c.isConnected && !c.isRemoteMode) {
                            await c.resetTimerToZero();
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Đã đưa đồng hồ về 00:00.'),
                              ),
                            );
                          } else {
                            _showPinDialog(
                              title: 'Reset đồng hồ về 00:00',
                              onSubmit: (pin) async {
                                if (!c.verifyPin(pin)) return false;
                                await c.resetTimerToZero();
                                return true;
                              },
                            );
                          }
                        },
                        icon: const Icon(Icons.restart_alt, size: 18),
                        label: const Text('Reset 00:00'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAppsTab(KidsGuardController c) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Chọn ứng dụng bị tính giờ và tự động đóng khi hết giờ:',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        for (final app in c.apps)
          Card(
            child: SwitchListTile(
              title: Text(app.name),
              subtitle: Text('App ID: ${app.id}'),
              value: app.guarded,
              onChanged: (v) => c.toggleAppGuard(app.id, v),
            ),
          ),
      ],
    );
  }

  Widget _buildSettingsTab(KidsGuardController c) {
    final oldPinCtrl = TextEditingController();
    final newPinCtrl = TextEditingController();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // CARD 0: AUTO UNLOCK & RESTORE AFTER TV OFF (30 MIN DEFAULT)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Tự mở khóa & nạp lại giờ sau khi tắt Tivi',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    c.autoResetAfterOffEnabled
                        ? 'Sau khi tắt Tivi liên tục ${c.autoResetOffMinutes} phút, mở lại Tivi sẽ tự kết nối và khôi phục về ${c.limitMinutes} phút.'
                        : 'Đang tắt — cần mở khóa thủ công bằng PIN.',
                  ),
                  value: c.autoResetAfterOffEnabled,
                  onChanged: (v) => c.setAutoResetAfterOffEnabled(v),
                ),
                if (c.autoResetAfterOffEnabled) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final mins in [15, 30, 45, 60])
                        ChoiceChip(
                          label: Text('$mins phút'),
                          selected: c.autoResetOffMinutes == mins,
                          onSelected: (_) async {
                            _autoResetOffMinCtrl.text = mins.toString();
                            await c.setAutoResetOffMinutes(mins);
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _autoResetOffMinCtrl,
                          focusNode: _autoResetOffMinFocus,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Thời gian tắt Tivi nghỉ (phút)',
                            hintText: 'Mặc định: 30 (1–240 phút)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: () async {
                          final mins =
                              int.tryParse(_autoResetOffMinCtrl.text.trim());
                          if (mins == null || mins < 1 || mins > 240) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'Vui lòng nhập từ 1 đến 240 phút.'),
                              ),
                            );
                            return;
                          }
                          await c.setAutoResetOffMinutes(mins);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                  'Đã lưu: tắt Tivi $mins phút sẽ tự mở khóa & đặt lại ${c.limitMinutes} phút.'),
                            ),
                          );
                        },
                        child: const Text('Lưu'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // CARD 1: 1-TAP REMOTE CONTROL
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.cloud_outlined, color: Color(0xFFA50034)),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Điều khiển từ xa qua Internet (4G/5G)',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Chọn "Trạm tại nhà" trên máy đặt cạnh Wi-Fi nhà, rồi nhập Mã ghép đôi 6 ký tự sang máy bạn mang đi làm ở chế độ "Từ xa (4G/5G)".',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Chỉ Wi-Fi nhà'),
                      selected: _selectedCloudMode == 'local',
                      onSelected: (_) =>
                          setState(() => _selectedCloudMode = 'local'),
                    ),
                    ChoiceChip(
                      label: const Text('Trạm tại nhà'),
                      selected: _selectedCloudMode == 'hub',
                      onSelected: (_) =>
                          setState(() => _selectedCloudMode = 'hub'),
                    ),
                    ChoiceChip(
                      label: const Text('Từ xa (4G/5G)'),
                      selected: _selectedCloudMode == 'remote',
                      onSelected: (_) {
                        setState(() => _selectedCloudMode = 'remote');
                        if (_remoteCodeCtrl.text.trim().isEmpty &&
                            c.remotePairingCode.isNotEmpty) {
                          _remoteCodeCtrl.text = c.remotePairingCode;
                        }
                      },
                    ),
                  ],
                ),
                if (_selectedCloudMode == 'hub') ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: Column(
                      children: [
                        const Text(
                          'MÃ GHÉP ĐÔI GIA ĐÌNH',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Colors.black54),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          c.pairingCode,
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 3,
                            color: Color(0xFFA50034),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () {
                                Clipboard.setData(
                                    ClipboardData(text: c.pairingCode));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                        'Đã sao chép mã ${c.pairingCode}'),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.copy, size: 16),
                              label: const Text('Sao chép mã'),
                            ),
                            TextButton.icon(
                              onPressed: () async {
                                final newCode = await c.generateNewCode();
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content:
                                        Text('Đã đổi sang mã mới: $newCode'),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.refresh, size: 16),
                              label: const Text('Đổi mã mới'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                if (_selectedCloudMode == 'remote') ...[
                  const SizedBox(height: 14),
                  TextField(
                    controller: _remoteCodeCtrl,
                    focusNode: _remoteCodeFocus,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Mã ghép đôi 6 ký tự từ máy ở nhà (tự lưu)',
                      hintText: 'Ví dụ: K8M-492',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () async {
                    final ok = await c.saveCloudMode(
                      mode: _selectedCloudMode,
                      customCode: _remoteCodeCtrl.text,
                    );
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(ok
                            ? 'Đã áp dụng chế độ thành công!'
                            : 'Vui lòng nhập đủ Mã ghép đôi 6 ký tự (ví dụ: K8M-492).'),
                      ),
                    );
                  },
                  icon: const Icon(Icons.check_circle_outline, size: 18),
                  label: Text(_selectedCloudMode == 'remote'
                      ? 'Kết nối từ xa ngay'
                      : 'Áp dụng chế độ'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // CARD 2: END-OF-TIME MESSAGE (5 PRESETS + REFRESH BUTTON + FREE EDIT)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('Tùy chỉnh câu thông báo khi hết giờ',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        setState(() {
                          _lockPresetIdx =
                              (_lockPresetIdx + 1) % _lockMessagePresets.length;
                          _customMsgCtrl.text =
                              _lockMessagePresets[_lockPresetIdx];
                        });
                        await c.updateCustomLockMessage(_customMsgCtrl.text);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                                'Đã chuyển sang mẫu ${_lockPresetIdx + 1}/5 (bạn có thể sửa thêm nếu muốn).'),
                          ),
                        );
                      },
                      icon: const Icon(Icons.autorenew, size: 18),
                      label: Text('Đổi mẫu (${_lockPresetIdx + 1}/5)'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Câu này hiển thị giữa màn hình Tivi LG khi hết giờ hoặc khi bấm Khóa ngay.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _customMsgCtrl,
                  focusNode: _msgFocus,
                  maxLines: 3,
                  maxLength: 160,
                  decoration: const InputDecoration(
                    labelText: 'Nội dung thông báo kết thúc',
                    hintText: KidsGuardController.defaultLockMessage,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: () async {
                        final ok = await c
                            .updateCustomLockMessage(_customMsgCtrl.text);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(ok
                                ? 'Đã lưu câu thông báo kết thúc!'
                                : 'Nội dung thông báo không được để trống.'),
                          ),
                        );
                      },
                      child: const Text('Lưu thông báo'),
                    ),
                    OutlinedButton(
                      onPressed: () async {
                        await c.updateCustomLockMessage(_customMsgCtrl.text);
                        if (!c.isConnected) {
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content:
                                  Text('Hãy kết nối Tivi LG trước khi gửi thử.'),
                            ),
                          );
                          return;
                        }
                        c.testCustomMessageOnTv();
                      },
                      child: const Text('Gửi thử lên Tivi'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // CARD 3: PERIODIC REMINDER (5 PRESETS + REFRESH BUTTON + FREE EDIT)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Tự động nhắc định kỳ khi đang xem',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    c.periodicReminderEnabled
                        ? 'Hiện thông báo nhẹ trên Tivi sau mỗi ${c.periodicReminderMinutes} phút xem.'
                        : 'Đang tắt nhắc nhở định kỳ.',
                  ),
                  value: c.periodicReminderEnabled,
                  onChanged: (v) => c.setPeriodicReminderEnabled(v),
                ),
                if (c.periodicReminderEnabled) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final mins in [10, 15, 20, 30])
                        ChoiceChip(
                          label: Text('$mins phút'),
                          selected: c.periodicReminderMinutes == mins,
                          onSelected: (_) async {
                            _reminderMinCtrl.text = mins.toString();
                            await c.updatePeriodicReminder(
                              minutes: mins,
                              message: _reminderMsgCtrl.text.trim().isNotEmpty
                                  ? _reminderMsgCtrl.text
                                  : c.periodicReminderMessage,
                            );
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _reminderMinCtrl,
                    focusNode: _reminderMinFocus,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Chu kỳ nhắc tùy chỉnh (phút)',
                      hintText: 'Mặc định: 15 (từ 1 đến 180 phút)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Câu nhắc định kỳ (khác câu kết thúc)',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () async {
                          setState(() {
                            _reminderPresetIdx = (_reminderPresetIdx + 1) %
                                _periodicReminderPresets.length;
                            _reminderMsgCtrl.text =
                                _periodicReminderPresets[_reminderPresetIdx];
                          });
                          final mins =
                              int.tryParse(_reminderMinCtrl.text.trim()) ??
                                  c.periodicReminderMinutes;
                          await c.updatePeriodicReminder(
                            minutes: mins.clamp(1, 180),
                            message: _reminderMsgCtrl.text,
                          );
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                  'Đã chuyển sang mẫu nhắc ${_reminderPresetIdx + 1}/5 (có thể chỉnh sửa thêm).'),
                            ),
                          );
                        },
                        icon: const Icon(Icons.autorenew, size: 18),
                        label: Text('Đổi mẫu (${_reminderPresetIdx + 1}/5)'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _reminderMsgCtrl,
                    focusNode: _reminderMsgFocus,
                    maxLines: 3,
                    maxLength: 160,
                    decoration: const InputDecoration(
                      labelText: 'Nội dung câu nhắc định kỳ',
                      hintText:
                          KidsGuardController.defaultPeriodicReminderMessage,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: () async {
                          final mins =
                              int.tryParse(_reminderMinCtrl.text.trim());
                          if (mins == null || mins < 1 || mins > 180) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'Chu kỳ nhắc cần từ 1 đến 180 phút.'),
                              ),
                            );
                            return;
                          }
                          final ok = await c.updatePeriodicReminder(
                            minutes: mins,
                            message: _reminderMsgCtrl.text,
                          );
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(ok
                                  ? 'Đã lưu nhắc định kỳ mỗi $mins phút!'
                                  : 'Nội dung câu nhắc không được để trống.'),
                            ),
                          );
                        },
                        child: const Text('Lưu nhắc định kỳ'),
                      ),
                      OutlinedButton(
                        onPressed: () async {
                          final mins =
                              int.tryParse(_reminderMinCtrl.text.trim()) ??
                                  c.periodicReminderMinutes;
                          await c.updatePeriodicReminder(
                            minutes: mins.clamp(1, 180),
                            message: _reminderMsgCtrl.text,
                          );
                          if (!c.isConnected) {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'Hãy kết nối Tivi LG trước khi gửi thử.'),
                              ),
                            );
                            return;
                          }
                          c.testPeriodicReminderOnTv();
                        },
                        child: const Text('Gửi thử lên Tivi'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // CARD 4: CHANGE PIN
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Đổi mật khẩu phụ huynh (mặc định: 1234)',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                TextField(
                  controller: oldPinCtrl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Mật khẩu hiện tại',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: newPinCtrl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Mật khẩu mới (4-6 số)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () async {
                    final ok =
                        await c.changePin(oldPinCtrl.text, newPinCtrl.text);
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(ok
                            ? 'Đã đổi mật khẩu thành công!'
                            : 'Mật khẩu cũ sai hoặc mật khẩu mới dưới 4 số.'),
                      ),
                    );
                  },
                  child: const Text('Lưu mật khẩu mới'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text('Nhật ký lệnh SSAP / Cloud',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Container(
          height: 220,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.grey.shade900,
            borderRadius: BorderRadius.circular(12),
          ),
          child: ListView.builder(
            itemCount: c.logs.length,
            itemBuilder: (_, idx) => Text(
              c.logs[idx],
              style: const TextStyle(
                color: Colors.greenAccent,
                fontFamily: 'monospace',
                fontSize: 11,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
