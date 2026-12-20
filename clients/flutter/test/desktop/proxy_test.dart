import 'package:flutter_test/flutter_test.dart';
import 'package:message_bridge/desktop/proxy.dart';

void main() {
  const socks = {'proxy_type': 'socks5', 'addr': '127.0.0.1', 'port': 7890};
  const http = {'proxy_type': 'http', 'addr': 'localhost', 'port': 3128};

  test(
    'macOS prefers global SOCKS and ignores interface-specific overrides',
    () {
      expect(
        parseMacProxy('''
<dictionary> {
  HTTPEnable : 1
  HTTPProxy : localhost
  HTTPPort : 3128
  SOCKSEnable : 1
  SOCKSProxy : 127.0.0.1
  SOCKSPort : 7890
  __SCOPED__ : <dictionary> {
    en1 : <dictionary> {
      SOCKSPort : 1234
    }
  }
}
'''),
        socks,
      );
      expect(
        parseMacProxy('HTTPEnable : 1\nHTTPProxy : localhost\nHTTPPort : 3128'),
        http,
      );
      expect(parseMacProxy('HTTPEnable : 0'), isNull);
    },
  );

  test('Windows reads shared and protocol-specific proxy formats', () {
    ProxyPacket? parse(String servers) =>
        parseWindowsProxy(enabled: true, servers: servers, usePac: false);
    expect(parse('localhost:3128'), http);
    expect(parse('HTTPS=localhost:3128;http=other:6789'), http);
    expect(parse('http=localhost:3128;socks=127.0.0.1:7890'), socks);
    expect(
      parseWindowsProxy(
        enabled: false,
        servers: 'localhost:3128',
        usePac: false,
      ),
      isNull,
    );
    expect(() => parse('ftp=localhost:21'), throwsFormatException);
  });

  test('Linux accepts common case variants and IPv6 literals', () {
    expect(
      parseEnvironmentProxy({
        'ALL_PROXY': 'socks5h://127.0.0.1:7890',
        'https_proxy': 'http://localhost:3128',
      }),
      socks,
    );
    expect(
      parseEnvironmentProxy({'http_proxy': 'http://localhost:3128/'}),
      http,
    );
    expect(parseEnvironmentProxy({'https_proxy': 'http://[::1]:7890'}), {
      'proxy_type': 'http',
      'addr': '::1',
      'port': 7890,
    });
    expect(parseEnvironmentProxy({}), isNull);
  });

  test('unsupported PAC and malformed values never silently select direct', () {
    expect(
      () => parseMacProxy('ProxyAutoDiscoveryEnable : 1'),
      throwsFormatException,
    );
    expect(
      () => parseMacProxy('ProxyAutoConfigEnable : 1'),
      throwsFormatException,
    );
    expect(
      () => parseWindowsProxy(enabled: false, servers: null, usePac: true),
      throwsFormatException,
    );
    for (final endpoint in [
      'http://'
          'abc:private-value@localhost:3128',
      'http://localhost:65536',
      'http://localhost:0',
      'socks4://localhost:1234',
      'http://localhost:3128/path',
      'http://localhost:3128/?config=private-value',
    ]) {
      expect(
        () => parseEnvironmentProxy({'ALL_PROXY': endpoint}),
        throwsA(
          isA<FormatException>().having(
            (e) => e.toString(),
            'redaction',
            isNot(contains('private-value')),
          ),
        ),
      );
    }
  });
}
