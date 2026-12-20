import 'package:supabase_flutter/supabase_flutter.dart';

const noInternetMessage =
    'No internet connection. Check your connection and try again.';

bool isNetworkError(Object error) {
  final message = error.toString().toLowerCase();
  return const [
    'socketexception',
    'failed host lookup',
    'no address associated with hostname',
    'network is unreachable',
    'connection refused',
    'connection reset',
    'connection timed out',
    'timed out',
    'handshakeexception',
  ].any(message.contains);
}

String userFacingError(Object error, {required String fallback}) {
  if (isNetworkError(error)) return noInternetMessage;

  if (error is FunctionException) {
    final details = error.details;
    if (details is Map && details['error'] is String) {
      final message = (details['error'] as String).trim();
      if (message.isNotEmpty) return message;
    }
  }

  if (error is PostgrestException) {
    final message = error.message.trim();
    final normalized = message.toLowerCase();
    if (normalized.contains('wallet balance is too low')) {
      return 'Your wallet balance is too low. Add money to your wallet or choose mobile money.';
    }
    if (normalized.contains('campy support is not configured')) {
      return 'Campy Support is not set up yet. A Campy administrator needs to configure its system profile.';
    }
    if (normalized.contains('campy_official_messages_image_bucket_check')) {
      return 'Could not send this message image. Please update Campy and try again.';
    }
    if (normalized.contains('notifications_kind_check')) {
      return 'Gig applications are temporarily unavailable. Please try again later.';
    }
    if (message.isNotEmpty) return message;
  }

  return fallback;
}
