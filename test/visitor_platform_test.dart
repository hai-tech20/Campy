import 'package:flutter_test/flutter_test.dart';

import 'package:campy/web/visitor_platform.dart';

void main() {
  test('detects mobile and desktop download targets', () {
    expect(visitorPlatformFor('Mozilla Android 15'), 'android');
    expect(visitorPlatformFor('Mozilla iPhone'), 'ios');
    expect(visitorPlatformFor('Mozilla Windows NT 10.0'), 'windows');
    expect(visitorPlatformFor('Mozilla Macintosh; Intel Mac OS X'), 'macos');
  });

  test('detects iPadOS desktop-mode Safari as iOS', () {
    expect(
      visitorPlatformFor(
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15) Safari',
        maxTouchPoints: 5,
      ),
      'ios',
    );
  });

  test('returns other for an unrecognized platform', () {
    expect(visitorPlatformFor('Example browser'), 'other');
  });
}
