import 'package:flutter_test/flutter_test.dart';
import 'package:message_bridge/data/runtime.dart';

void main() {
  test('app key selection uses only the compiled values', () {
    // Defaults to a credential-free preview. Packaging tests can pass
    // --dart-define=MB_EXPECT_CONFIGURED=true with a synthetic define file.
    const configured = bool.fromEnvironment('MB_EXPECT_CONFIGURED');
    final keys = AppKeys.compiled;
    expect(keys != null, configured);
    if (keys != null) {
      // Assert on booleans only. No identifiers or secrets in test failures.
      expect(keys.id == const int.fromEnvironment('api_id'), isTrue);
      expect(keys.hash == const String.fromEnvironment('api_hash'), isTrue);
    }
  });

  test('invalid application pairs cannot activate login', () {
    for (final id in [0, -1, 1 << 31]) {
      expect(AppKeys.parse({'api_id': id, 'api_hash': '0' * 32}), isNull);
    }
    for (final hash in ['', '0' * 31, '0' * 33, 'g' * 32]) {
      expect(AppKeys.parse({'api_id': 1, 'api_hash': hash}), isNull);
    }
  });
}
