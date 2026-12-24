import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const supabaseProjectUrl = 'https://kjgkvhvbabzgdladsqci.supabase.co';

/// The Supabase publishable (anon) key.
///
/// This key is designed to be public: it is embedded in every web build and
/// only grants whatever the Row Level Security policies allow. The build can
/// override it with `--dart-define=SUPABASE_PUBLISHABLE_KEY=...`, but the
/// hardcoded default keeps the app working even when a build forgets to pass
/// the define.
const _buildTimeKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

const _defaultKey =
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.'
    'eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImtqZ2t2aHZiYWJ6Z2RsYWRzcWNpIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTcxODYxNTUsImV4cCI6MjExMjc2MjE1NX0.'
    'eQ0605_W0RUHWpfZ69_ozrIlzDEUmdgFm8Ggi7j-5Es';

const supabasePublishableKey = _buildTimeKey != ''
    ? _buildTimeKey
    : _defaultKey;

Future<SupabaseClient?> initializeCampySupabase() async {
  if (supabasePublishableKey.isEmpty) return null;

  try {
    await Supabase.initialize(
      url: supabaseProjectUrl,
      publishableKey: supabasePublishableKey,
    ).timeout(const Duration(seconds: 6));
    return Supabase.instance.client;
  } catch (error) {
    // Offline launches can stall during initial session refresh. Never trap
    // the user on the splash screen — reuse the client if it registered, or
    // boot in offline cache-only mode.
    debugPrint('Supabase initialization fell back to offline mode: $error');
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }
}
