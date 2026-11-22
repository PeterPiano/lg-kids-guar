import 'dart:async';
import 'dart:convert';
import 'dart:io';

class DiscoveredLgTv {
  final String ip;
  final int port;
  final bool useSecureWss;
  final String label;

  const DiscoveredLgTv({
    required this.ip,
    required this.port,
    required this.useSecureWss,
    required this.label,
  });
}

/// Tu dong tim Tivi LG webOS trong mang Wi-Fi noi bo:
/// 1) Gui goi tin SSDP (urn:lge-com:service:webos-second-screen:1)
/// 2) Quet nhanh dai mang LAN /24, uu tien cong bao mat WSS 3001 truoc WS 3000
class LgTvScanner {
  static Future<List<DiscoveredLgTv>> scan({
    void Function(String status)? onProgress,
  }) async {
    final found = <String, DiscoveredLgTv>{};

    onProgress?.call('Đang gửi tín hiệu tìm Tivi LG qua Wi-Fi...');
    final ssdpIps = await _discoverViaSsdp();
    for (final ip in ssdpIps) {
      final tv = await _probeLgTvHost(ip, timeoutMs: 700);
      if (tv != null) {
        found[ip] = tv;
      }
    }

    final prefixes = await _getLocalSubnetPrefixes();
    if (prefixes.isNotEmpty) {
      onProgress?.call('Đang quét mạng nội bộ (${prefixes.first}x)...');
      for (final prefix in prefixes.take(2)) {
        final hosts = List<String>.generate(254, (i) => '$prefix${i + 1}')
            .where((ip) => !found.containsKey(ip))
            .toList();

        const batchSize = 42;
        for (var i = 0; i < hosts.length; i += batchSize) {
          final batch = hosts.sublist(
            i,
            (i + batchSize > hosts.length) ? hosts.length : i + batchSize,
          );
          final results = await Future.wait(
            batch.map((ip) => _probeLgTvHost(ip, timeoutMs: 420)),
          );
          for (final tv in results) {
            if (tv != null) {
              found[tv.ip] = tv;
            }
          }
        }
      }
    }

    return found.values.toList()..sort((a, b) => a.ip.compareTo(b.ip));
  }

  static Future<Set<String>> _discoverViaSsdp() async {
    final ips = <String>{};
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;

      const request = 'M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 2\r\n'
          'ST: urn:lge-com:service:webos-second-screen:1\r\n\r\n';

      final data = utf8.encode(request);
      final multicast = InternetAddress('239.255.255.250');

      final sub = socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = socket?.receive();
          if (dg != null) {
            final msg = utf8.decode(dg.data, allowMalformed: true).toLowerCase();
            if (msg.contains('lge') ||
                msg.contains('webos') ||
                msg.contains('lg')) {
              ips.add(dg.address.address);
            }
          }
        }
      });

      socket.send(data, multicast, 1900);
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      await sub.cancel();
    } catch (_) {
      // Mot so router chan UDP multicast; se chuyen sang quet TCP LAN
    } finally {
      socket?.close();
    }
    return ips;
  }

  static Future<List<String>> _getLocalSubnetPrefixes() async {
    final prefixes = <String>{};
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (_isPrivateIpv4(ip)) {
            final parts = ip.split('.');
            if (parts.length == 4) {
              prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}.');
            }
          }
        }
      }
    } catch (_) {}
    return prefixes.toList();
  }

  static bool _isPrivateIpv4(String ip) {
    return ip.startsWith('192.168.') ||
        ip.startsWith('10.') ||
        RegExp(r'^172\.(1[6-9]|2\d|3[0-1])\.').hasMatch(ip);
  }

  static Future<DiscoveredLgTv?> _probeLgTvHost(
    String ip, {
    required int timeoutMs,
  }) async {
    // Uu tien WSS 3001 truoc cho cac doi Tivi LG webOS moi (2022+)
    if (await _isPortOpen(ip, 3001, timeoutMs)) {
      return DiscoveredLgTv(
        ip: ip,
        port: 3001,
        useSecureWss: true,
        label: 'Tivi LG webOS ($ip • WSS 3001)',
      );
    }
    if (await _isPortOpen(ip, 3000, timeoutMs)) {
      return DiscoveredLgTv(
        ip: ip,
        port: 3000,
        useSecureWss: false,
        label: 'Tivi LG webOS ($ip • Cổng 3000)',
      );
    }
    return null;
  }

  static Future<bool> _isPortOpen(String ip, int port, int timeoutMs) async {
    try {
      final s = await Socket.connect(
        ip,
        port,
        timeout: Duration(milliseconds: timeoutMs),
      );
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }
}
