final RegExp _usernamePattern = RegExp(r'^[a-z0-9]+(?:[._][a-z0-9]+)*$');

String normalizeUsername(String value) => value.trim().toLowerCase();

String? usernameValidationError(String value) {
  final username = normalizeUsername(value);
  if (username.length < 3 || username.length > 24) {
    return 'Usernames must be 3 to 24 characters long.';
  }
  if (!_usernamePattern.hasMatch(username)) {
    return 'Use lowercase letters, numbers, periods, or underscores. '
        'Periods and underscores must be between letters or numbers.';
  }
  return null;
}
