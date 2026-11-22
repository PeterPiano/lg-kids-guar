import 'package:flutter/material.dart';
import '../services/kids_guard_controller.dart';

class HomeScreen extends StatefulWidget {
  final KidsGuardController controller;
  const HomeScreen({super.key, required this.controller});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tabIndex = 0;
  late TextEditingController _ipCtrl;
  late TextEditingController _customMinCtrl;
  late TextEditingController _customMsgCtrl;
  final FocusNode _ipFocus = FocusNode();
  final FocusNode _msgFocus = FocusNode();
  String _lastSyncedIp = '';
  bool _syncedInitialSettings = false;

  @override
  void initState() {
    super.initState();
    _ipCtrl = TextEditingController(text: widget.controller.tvIp);
    _customMinCtrl =
        TextEditingController(text: widget.controller.limitMinutes.toString());
    _customMsgCtrl =
        TextEditingController(text: widget.controller.customLockMessage);
    _lastSyncedIp = widget.controller.tvIp;
  }

  @override
  void dispose() {
    _ipCtrl.dispose();
    _customMinCtrl.dispose();
    _customMsgCtrl.dispose();
    _ipFocus.dispose();
    _msgFocus.dispose();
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
          _customMinCtrl.text = c.limitMinutes.toString();
          if (!_msgFocus.hasFocus) {
            _customMsgCtrl.text = c.customLockMessage;
          }
        }
        if (c.isInitialized && !_ipFocus.hasFocus && c.tvIp != _lastSyncedIp) {
          _lastSyncedIp = c.tvIp;
          _ipCtrl.text = c.tvIp;
        }
        return Scaffold(
          appBar: AppBar(
            title: const Text('LG Kids Guard'),
            centerTitle: false,
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Chip(
                  avatar: Icon(
                    c.isConnected ? Icons.tv : Icons.tv_off,
                    size: 16,
                    color: c.isConnected ? Colors.green : Colors.grey,
                  ),
                  label: Text(c.isConnected ? 'Đã kết nối' : 'Chưa kết nối'),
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
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('Kết nối Tivi LG webOS',
                          style: Theme.of(context).textTheme.titleMedium),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: c.isScanning ? null : () => c.scanForTvs(),
                      icon: c.isScanning
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi_find, size: 18),
                      label: Text(c.isScanning ? 'Đang quét...' : 'Quét Tivi LG'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(c.connectionStatus,
                    style: Theme.of(context).textTheme.bodySmall),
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
                  title: const Text('Dùng cổng bảo mật WSS 3001 (Tivi LG 2023+)'),
                  value: c.useSecureWss,
                  onChanged: (v) => setState(() => c.useSecureWss = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Tự động kết nối lại khi mở app / bật Tivi'),
                  value: c.autoReconnect,
                  onChanged: (v) => c.setAutoReconnect(v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Tự reset về 00:00 khi mất kết nối / tắt Tivi'),
                  value: c.resetTimerOnDisconnect,
                  onChanged: (v) => c.setResetTimerOnDisconnect(v),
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
                          if (!c.isConnected) {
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
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Tùy chỉnh câu thông báo trên Tivi',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Text(
                  'Câu này sẽ hiển thị trên màn hình Tivi LG khi hết giờ hoặc khi bấm Khóa ngay.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _customMsgCtrl,
                  focusNode: _msgFocus,
                  maxLines: 3,
                  maxLength: 160,
                  decoration: const InputDecoration(
                    labelText: 'Nội dung thông báo trên Tivi',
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
                                ? 'Đã lưu câu thông báo mới!'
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
                    TextButton(
                      onPressed: () async {
                        await c.resetCustomLockMessage();
                        _customMsgCtrl.text = c.customLockMessage;
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Đã khôi phục câu thông báo mặc định.'),
                          ),
                        );
                      },
                      child: const Text('Mặc định'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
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
        const Text('Nhật ký lệnh SSAP',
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
