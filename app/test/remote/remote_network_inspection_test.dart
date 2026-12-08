import 'package:dsh_app/remote/link_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('network diagnostic reasons never export arbitrary exception text', () {
    expect(const RemoteNetworkStatus(fallbackReason: 'token=private candidate address').safeFallbackReason, 'unknown');
    expect(const RemoteNetworkStatus(fallbackReason: 'directTimeout').safeFallbackReason, 'directTimeout');
    expect(const RemoteNetworkStatus().safeFallbackReason, isNull);
  });
}
