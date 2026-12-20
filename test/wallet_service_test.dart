import 'package:campy/services/wallet_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('wallet fee calculation', () {
    test('rounds 3.5 percent to whole UGX consistently', () {
      expect(WalletService.feeUgx(1000), 35);
      expect(WalletService.feeUgx(100), 4);
      expect(WalletService.feeUgx(14), 0);
      expect(WalletService.feeUgx(15), 1);
      expect(WalletService.feeUgx(10), 0);
      expect(WalletService.feeUgx(7000000), 245000);
    });
  });
}
