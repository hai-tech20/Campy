import 'package:flutter_test/flutter_test.dart';

import 'package:campy/services/username_rules.dart';

void main() {
  group('usernameValidationError', () {
    test('accepts lowercase letters, digits, periods, and underscores', () {
      expect(usernameValidationError('campy.user_7'), isNull);
    });

    test('normalizes uppercase input before checking it', () {
      expect(normalizeUsername('  Campy_User  '), 'campy_user');
      expect(usernameValidationError('Campy_User'), isNull);
    });

    test('rejects invalid length and unsupported punctuation', () {
      expect(usernameValidationError('ab'), isNotNull);
      expect(usernameValidationError('a' * 25), isNotNull);
      expect(usernameValidationError('campy-user'), isNotNull);
      expect(usernameValidationError('.campy'), isNotNull);
      expect(usernameValidationError('campy__user'), isNotNull);
    });
  });
}
