import 'package:campy/services/user_facing_errors.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('network failures use a clear offline message', () {
    expect(
      userFacingError(
        Exception(
          'ClientException with SocketException: Failed host lookup: '
          'example.supabase.co',
        ),
        fallback: 'Could not load data.',
      ),
      noInternetMessage,
    );
  });

  test('wallet errors explain the action the user can take', () {
    expect(
      userFacingError(
        const PostgrestException(message: 'Your wallet balance is too low'),
        fallback: 'Could not advertise the listing.',
      ),
      'Your wallet balance is too low. Add money to your wallet or choose mobile money.',
    );
  });

  test('support configuration errors do not expose database details', () {
    expect(
      userFacingError(
        const PostgrestException(
          message:
              'Campy Support is not configured; set up its system profile first.',
        ),
        fallback: 'Could not send the message.',
      ),
      'Campy Support is not set up yet. A Campy administrator needs to configure its system profile.',
    );
  });

  test('official channel bucket errors ask the user to update the app', () {
    expect(
      userFacingError(
        const PostgrestException(
          message:
              'new row violates check constraint campy_official_messages_image_bucket_check',
        ),
        fallback: 'Could not send the message.',
      ),
      'Could not send this message image. Please update Campy and try again.',
    );
  });

  test('gig notification constraint errors are user-friendly', () {
    expect(
      userFacingError(
        const PostgrestException(
          message:
              'new row for relation "notifications" violates check constraint '
              '"notifications_kind_check"',
        ),
        fallback: 'Could not apply for this gig.',
      ),
      'Gig applications are temporarily unavailable. Please try again later.',
    );
  });

  test(
    'edge function errors show the server message without exception noise',
    () {
      expect(
        userFacingError(
          const FunctionException(
            status: 400,
            details: {'error': 'There are already 4 active popup ads'},
          ),
          fallback: 'Could not advertise the listing.',
        ),
        'There are already 4 active popup ads',
      );
    },
  );
}
