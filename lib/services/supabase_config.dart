import 'package:supabase_flutter/supabase_flutter.dart';

const supabaseProjectUrl = 'https://kjgkvhvbabzgdladsqci.supabase.co';
const supabasePublishableKey = String.fromEnvironment(
  'SUPABASE_PUBLISHABLE_KEY',
);

Future<SupabaseClient?> initializeCampySupabase() async {
  if (supabasePublishableKey.isEmpty) return null;

  await Supabase.initialize(
    url: supabaseProjectUrl,
    publishableKey: supabasePublishableKey,
  );
  return Supabase.instance.client;
}