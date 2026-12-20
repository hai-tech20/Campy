String visitorPlatformFor(String userAgent, {int maxTouchPoints = 0}) {
  final normalized = userAgent.toLowerCase();
  if (normalized.contains('iphone') ||
      normalized.contains('ipad') ||
      normalized.contains('ipod') ||
      ((normalized.contains('macintosh') || normalized.contains('mac os x')) &&
          maxTouchPoints > 1)) {
    return 'ios';
  }
  if (normalized.contains('android')) return 'android';
  if (normalized.contains('windows')) return 'windows';
  if (normalized.contains('macintosh') || normalized.contains('mac os x')) {
    return 'macos';
  }
  return 'other';
}
