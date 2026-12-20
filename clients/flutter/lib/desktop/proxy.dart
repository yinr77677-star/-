import 'dart:io';

import 'package:win32_registry/win32_registry.dart';

typedef ProxyPacket = Map<String, dynamic>;

const _manual = FormatException('无法识别系统代理，请手动设置 HTTP 或 SOCKS5 端口。');

/// Returns a packet for bridge.py. Never supplies credentials or a PAC URL.
Future<ProxyPacket?> detectSystemProxy() async {
  try {
    if (Platform.isMacOS) {
      return parseMacProxy(await _readSetting('/usr/sbin/scutil', ['--proxy']));
    }
    if (Platform.isWindows) {
      final key = CURRENT_USER.open(
        r'Software\Microsoft\Windows\CurrentVersion\Internet Settings',
      );
      try {
        return parseWindowsProxy(
          enabled: key.getInt('ProxyEnable') == 1,
          servers: key.getString('ProxyServer'),
          usePac: key.getString('AutoConfigURL')?.trim().isNotEmpty ?? false,
        );
      } finally {
        key.close();
      }
    }
    if (Platform.isLinux) {
      final route = parseEnvironmentProxy(Platform.environment);
      if (route != null) return route;
      return await _linuxSettings();
    }
    throw _manual;
  } catch (_) {
    // The failing native API, URI parser, or D-Bus call can include private data.
    throw _manual;
  }
}

ProxyPacket _endpoint(String kind, String address, String portText) {
  final host = address.trim();
  final port = int.tryParse(portText, radix: 10);
  if (!RegExp(r'^[A-Za-z0-9._:-]+$').hasMatch(host) ||
      port == null ||
      port < 1 ||
      port > 65535) {
    throw _manual;
  }
  return {'proxy_type': kind, 'addr': host, 'port': port};
}

ProxyPacket _fromUrl(String endpoint, {String fallback = 'http'}) {
  final value = endpoint.trim();
  if (RegExp(r'[\s@\\%?#]').hasMatch(value)) throw _manual;
  final uri = Uri.tryParse(
    value.contains('://') ? value : '$fallback://$value',
  );
  if (uri == null ||
      uri.userInfo.isNotEmpty ||
      uri.host.isEmpty ||
      uri.path.isNotEmpty && uri.path != '/') {
    throw _manual;
  }
  final kind = switch (uri.scheme) {
    'socks' || 'socks5' || 'socks5h' => 'socks5',
    'http' => 'http',
    _ => throw _manual,
  };
  return _endpoint(kind, uri.host, uri.port.toString());
}

/// Parses only the network route keys, ignoring exceptions and all credentials.
ProxyPacket? parseMacProxy(String output) {
  final fields = <String, String>{};
  var nesting = 0;
  for (final line in output.split('\n')) {
    if (line.endsWith('{')) {
      nesting++;
      continue;
    }
    if (line.trim() == '}') {
      nesting--;
      continue;
    }
    if (nesting > 1) continue;
    final split = line.indexOf(' : ');
    if (split < 0) continue;
    fields[line.substring(0, split).trim()] = line.substring(split + 3).trim();
  }
  for (final name in ['SOCKS', 'HTTPS', 'HTTP']) {
    if (fields['${name}Enable'] == '1') {
      return _endpoint(
        name == 'SOCKS' ? 'socks5' : 'http',
        fields['${name}Proxy'] ?? '',
        fields['${name}Port'] ?? '',
      );
    }
  }
  if (fields['ProxyAutoConfigEnable'] == '1' ||
      fields['ProxyAutoDiscoveryEnable'] == '1') {
    throw _manual;
  }
  return null;
}

ProxyPacket? parseWindowsProxy({
  required bool enabled,
  required String? servers,
  required bool usePac,
}) {
  if (!enabled) {
    if (usePac) throw _manual;
    return null;
  }
  if (servers == null || servers.isEmpty) throw _manual;
  if (!servers.contains('=')) return _fromUrl(servers);
  final choices = <String, String>{};
  for (final pair in servers.split(';')) {
    final parts = pair.split('=');
    if (parts.length == 2) {
      choices[parts.first.trim().toLowerCase()] = parts.last.trim();
    }
  }
  for (final name in ['socks5', 'socks', 'https', 'http']) {
    final value = choices[name];
    if (value != null && value.isNotEmpty) {
      return _fromUrl(
        value,
        fallback: name.startsWith('socks') ? 'socks5' : 'http',
      );
    }
  }
  throw _manual;
}

ProxyPacket? parseEnvironmentProxy(Map<String, String> env) {
  for (final key in ['all_proxy', 'https_proxy', 'http_proxy']) {
    final value = (env[key] ?? env[key.toUpperCase()] ?? '').trim();
    if (value.isNotEmpty) return _fromUrl(value);
  }
  return null;
}

Future<String> _readSetting(String tool, List<String> args) async {
  final result = await Process.run(
    tool,
    args,
  ).timeout(const Duration(seconds: 3));
  if (result.exitCode != 0) throw _manual;
  return (result.stdout as String).trim();
}

Future<ProxyPacket?> _linuxSettings() async {
  const tool = '/usr/bin/gsettings';
  const proxy = 'org.gnome.system.proxy';
  if (!await File(tool).exists()) return null;
  final mode = await _readSetting(tool, ['get', proxy, 'mode']);
  if (mode == "'none'") return null;
  if (mode != "'manual'") throw _manual;
  for (final scheme in ['socks', 'https', 'http']) {
    final schema = '$proxy.$scheme';
    Future<String> get(String name) =>
        _readSetting(tool, ['get', schema, name]);
    final host = await get('host');
    if (host == "''") continue;
    if (!host.startsWith("'") || !host.endsWith("'") || host.length < 2) {
      throw _manual;
    }
    if (scheme == 'http' && await get('use-authentication') == 'true') {
      throw _manual;
    }
    return _endpoint(
      scheme == 'socks' ? 'socks5' : 'http',
      host.substring(1, host.length - 1),
      await get('port'),
    );
  }
  throw _manual;
}
